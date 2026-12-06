-- 0033: teacher lessons (US-045)
--   1. lessons_before_write()  unpublishing a lesson (back to draft) clears published_at;
--                              publishing sets it again
--   2. assert_active_teacher() the caller must still be an active teacher of the school in their token
--   3. my_lessons()            a teacher's own lessons, filtered by class, subject, term and status,
--                              newest first, paged with a cursor (NF-13)
--
-- What is NOT in this file, because earlier migrations already do it (US-045.1, .2, .3, .4):
--   - a new lesson is a draft by default (0003), created_by is the signed-in teacher (0006), and a
--     teacher can only create lessons in courses they are assigned to (0008)
--   - a draft is visible only to its author; students see a lesson only while it is published and
--     only in a class they are enrolled in; other assigned teachers see published ones (0008)
--   - only the author, or another teacher assigned to the course, can edit; the other teacher cannot
--     turn a published lesson back into a draft (0008)
--   - users cannot set published_at themselves (0009)
--   tests/rls/0033_teacher_lessons_tests.sql checks all of this from the teacher's side.
--
-- published_at, from now on:
--   status published  -> published_at is set (when it was published; kept if it was already set)
--   status draft      -> published_at is empty, always (so "unpublish" and "never published" look the same)
--   status archived   -> published_at keeps what it was
-- Drafts that still carry an old published_at (unpublished before this migration) are cleaned up here.
--
-- my_lessons(): "my lessons" are the lessons the caller created. Filters are all optional:
--   p_class_id, p_subject_id, p_term_id (through the lesson's course), p_status (draft | published | archived)
--   p_page_size  default 20, never more than 100 (clamp_page_size from 0021)
--   p_cursor     the next_cursor of the previous answer; leave out for the first page
-- It returns one JSON object:
--   { "lessons": [ { id, title, description, status, published_at, created_at, updated_at,
--                    course_id, course_name, class_id, class_name, subject_id, subject_name,
--                    term_id, term_name } ],
--     "paging":  { "page_size": 20, "next_cursor": "<text>" | null } }
-- The cursor has the same shape as the Edge Function paging helper's ({c, i, d}, base64url).
-- Errors (the message starts with a code): not_teacher, invalid_status, invalid_cursor.
-- A filter that names another school's class, subject or term simply finds nothing.
--
-- Needs 0006, 0008, 0009 and 0021 applied first. Safe to re-run.

BEGIN;

DO $$
DECLARE
  missing text[] := '{}';
BEGIN
  IF to_regprocedure('public.teacher_course_ids()') IS NULL THEN missing := missing || '0008 (teacher_course_ids)'::text; END IF;
  IF to_regprocedure('public.clamp_page_size(integer)') IS NULL THEN missing := missing || '0021 (clamp_page_size)'::text; END IF;
  IF to_regprocedure('public.jwt_has_role(text)') IS NULL OR to_regprocedure('public.jwt_tenant_id()') IS NULL THEN
    missing := missing || '0005 (jwt helpers)'::text;
  END IF;
  IF to_regclass('public.lessons') IS NULL OR to_regclass('public.class_subjects') IS NULL THEN
    missing := missing || 'lessons and class_subjects'::text;
  END IF;
  IF array_length(missing, 1) > 0 THEN
    RAISE EXCEPTION '0033 needs these applied first: %', array_to_string(missing, ', ');
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 1. published_at follows the status
--    Same function as 0009 (published_at and created_by are database-controlled for signed-in
--    users), plus one rule: a draft never has a published_at.
--    The user check runs first, on what the user sent, so a user still cannot set published_at.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.lessons_before_write()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  uid uuid := auth.uid();
BEGIN
  IF uid IS NOT NULL THEN
    IF TG_OP = 'INSERT' AND NEW.published_at IS NOT NULL THEN
      RAISE EXCEPTION 'published_at is database-controlled' USING ERRCODE = 'check_violation';
    ELSIF TG_OP = 'UPDATE' AND NEW.published_at IS DISTINCT FROM OLD.published_at THEN
      RAISE EXCEPTION 'published_at is database-controlled' USING ERRCODE = 'check_violation';
    END IF;

    IF TG_OP = 'INSERT' AND NEW.created_by IS DISTINCT FROM uid THEN
      RAISE EXCEPTION 'created_by must be the signed-in user'
        USING ERRCODE = 'check_violation';
    ELSIF TG_OP = 'UPDATE' AND NEW.created_by IS DISTINCT FROM OLD.created_by THEN
      RAISE EXCEPTION 'created_by cannot be changed'
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  IF NEW.status = 'draft' THEN
    NEW.published_at := NULL;
  ELSIF NEW.status = 'published' AND NEW.published_at IS NULL THEN
    NEW.published_at := now();
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.lessons_before_write() FROM PUBLIC;

-- Lessons unpublished before this migration still show when they were published.
UPDATE public.lessons SET published_at = NULL WHERE status = 'draft' AND published_at IS NOT NULL;

-- ---------------------------------------------------------------------------
-- 2. assert_active_teacher(): the school is the one in the caller's token, and the caller must
--    still be an active teacher there in the database (a removed teacher's token lasts up to an hour)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.assert_active_teacher()
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_tenant uuid := public.jwt_tenant_id();
  v_uid uuid := auth.uid();
BEGIN
  IF v_tenant IS NULL OR v_uid IS NULL OR NOT public.jwt_has_role('teacher') OR NOT EXISTS (
    SELECT 1 FROM public.memberships m
    JOIN public.profiles p ON p.id = m.profile_id AND p.tenant_id = m.tenant_id
    WHERE m.profile_id = v_uid AND m.tenant_id = v_tenant
      AND m.role::text = 'teacher' AND m.status::text = 'active' AND p.status::text = 'active'
  ) THEN
    RAISE EXCEPTION 'not_teacher: only a teacher of this school can do this'
      USING ERRCODE = 'insufficient_privilege';
  END IF;
  RETURN v_tenant;
END;
$$;

REVOKE ALL ON FUNCTION public.assert_active_teacher() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.assert_active_teacher() TO service_role;

-- ---------------------------------------------------------------------------
-- 3. my_lessons(): newest first, then by id, so lessons made at the same moment keep a fixed order
--    SECURITY DEFINER so it can call assert_active_teacher(); it returns only rows the caller
--    created in the caller's school, so it shows nothing a teacher could not already read.
-- ---------------------------------------------------------------------------

CREATE INDEX IF NOT EXISTS lessons_author_created_idx
  ON public.lessons (created_by, created_at DESC, id DESC);

CREATE OR REPLACE FUNCTION public.my_lessons(
  p_class_id uuid DEFAULT NULL,
  p_subject_id uuid DEFAULT NULL,
  p_term_id uuid DEFAULT NULL,
  p_status text DEFAULT NULL,
  p_page_size integer DEFAULT NULL,
  p_cursor text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_tenant uuid := public.assert_active_teacher();
  v_uid uuid := auth.uid();
  v_size integer := public.clamp_page_size(p_page_size);
  v_status public.lesson_status;
  v_after_at timestamptz;
  v_after_id uuid;
  v_cursor jsonb;
  v_rows jsonb := '[]'::jsonb;
  v_n integer := 0;
  v_more boolean := false;
  v_last_at timestamptz;
  v_last_id uuid;
  r record;
  v_next text;
BEGIN
  IF nullif(btrim(p_status), '') IS NOT NULL THEN
    IF btrim(p_status) NOT IN ('draft', 'published', 'archived') THEN
      RAISE EXCEPTION 'invalid_status: use draft, published or archived' USING ERRCODE = 'check_violation';
    END IF;
    v_status := btrim(p_status)::public.lesson_status;
  END IF;

  IF nullif(p_cursor, '') IS NOT NULL THEN
    BEGIN
      v_cursor := convert_from(
        decode(translate(p_cursor, '-_', '+/') || repeat('=', (4 - length(p_cursor) % 4) % 4), 'base64'),
        'UTF8')::jsonb;
      IF v_cursor ->> 'd' IS DISTINCT FROM 'newest'
         OR coalesce(v_cursor ->> 'c', '') !~ '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(\.\d{1,6})?(Z|[+-]\d{2}(:?\d{2})?)$'
         OR coalesce(v_cursor ->> 'i', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
        RAISE EXCEPTION 'bad cursor';
      END IF;
      v_after_at := (v_cursor ->> 'c')::timestamptz;
      v_after_id := (v_cursor ->> 'i')::uuid;
    EXCEPTION WHEN OTHERS THEN
      RAISE EXCEPTION 'invalid_cursor: cursor is not valid' USING ERRCODE = 'check_violation';
    END;
  END IF;

  FOR r IN
    SELECT l.id, l.title, l.description, l.status, l.published_at, l.created_at, l.updated_at,
           c.id AS course_id, c.name AS course_name,
           cl.id AS class_id, cl.name AS class_name,
           s.id AS subject_id, s.name AS subject_name,
           t.id AS term_id, t.name AS term_name
    FROM public.lessons l
    JOIN public.courses c ON c.id = l.course_id AND c.tenant_id = l.tenant_id
    JOIN public.class_subjects cs ON cs.id = c.class_subject_id AND cs.tenant_id = c.tenant_id
    JOIN public.classes cl ON cl.id = cs.class_id AND cl.tenant_id = cs.tenant_id
    JOIN public.subjects s ON s.id = cs.subject_id AND s.tenant_id = cs.tenant_id
    JOIN public.terms t ON t.id = c.term_id AND t.tenant_id = c.tenant_id
    WHERE l.tenant_id = v_tenant
      AND l.created_by = v_uid
      AND (p_class_id IS NULL OR cs.class_id = p_class_id)
      AND (p_subject_id IS NULL OR cs.subject_id = p_subject_id)
      AND (p_term_id IS NULL OR c.term_id = p_term_id)
      AND (v_status IS NULL OR l.status = v_status)
      AND (v_after_id IS NULL OR (l.created_at, l.id) < (v_after_at, v_after_id))
    ORDER BY l.created_at DESC, l.id DESC
    LIMIT v_size + 1
  LOOP
    v_n := v_n + 1;
    IF v_n <= v_size THEN
      v_rows := v_rows || to_jsonb(r);
      v_last_at := r.created_at;
      v_last_id := r.id;
    ELSE
      v_more := true;
    END IF;
  END LOOP;

  IF v_more THEN
    v_next := rtrim(translate(replace(encode(convert_to(jsonb_build_object(
      'c', to_char(v_last_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
      'i', v_last_id,
      'd', 'newest')::text, 'UTF8'), 'base64'), E'\n', ''), '+/', '-_'), '=');
  END IF;

  RETURN jsonb_build_object(
    'lessons', v_rows,
    'paging', jsonb_build_object('page_size', v_size, 'next_cursor', v_next)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.my_lessons(uuid, uuid, uuid, text, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_lessons(uuid, uuid, uuid, text, integer, text) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;