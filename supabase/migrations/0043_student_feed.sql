-- 0043 (US-061a): the student's feed. Published lessons, newest first and a page at a time,
-- plus the assignments due soon, for the classes the student is enrolled in.
--
-- student_feed(p_page_size, p_cursor) answers:
--   {
--     "due_soon": [...],   assignments due in the next 14 days or overdue by up to 7 days,
--                          soonest first, at most 100. Only on the first page (no cursor).
--     "lessons":  [...],   published lessons, newest first, one page
--     "paging":   { "page_size": 20, "next_cursor": "..." or null }
--   }
-- The assignments come all at once because the window keeps the list short, and the student must
-- see every one of them on the first screen. Only the lessons, which keep growing, are paged (NF-13).
--
-- Who may call it: an active student of the school in their token. Everything else is refused.
-- What they see: the same courses as the table rules (student_course_ids(), 0008): active
-- enrollments, in the school of the token, in the academic year of the enrollment. Never drafts.
--
-- Safe to re-run. Needs 0008, 0009, 0021 and 0036.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. assert_active_student(): same as assert_active_teacher() (0036), for students.
--    The token is checked first, then the database, because a removed student's token
--    can last up to an hour.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.assert_active_student()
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
  IF v_tenant IS NULL OR v_uid IS NULL OR NOT public.jwt_has_role('student') OR NOT EXISTS (
    SELECT 1 FROM public.memberships m
    JOIN public.profiles p ON p.id = m.profile_id AND p.tenant_id = m.tenant_id
    WHERE m.profile_id = v_uid AND m.tenant_id = v_tenant
      AND m.role::text = 'student' AND m.status::text = 'active' AND p.status::text = 'active'
  ) THEN
    RAISE EXCEPTION 'not_student: only a student of this school can do this'
      USING ERRCODE = 'insufficient_privilege';
  END IF;
  RETURN v_tenant;
END;
$$;

REVOKE ALL ON FUNCTION public.assert_active_student() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.assert_active_student() TO service_role;

-- ---------------------------------------------------------------------------
-- 2. Indexes: published lessons and assignments of a course, in the order the feed reads them
-- ---------------------------------------------------------------------------

CREATE INDEX IF NOT EXISTS lessons_course_published_idx
  ON public.lessons (course_id, published_at DESC, id DESC)
  WHERE status = 'published';

CREATE INDEX IF NOT EXISTS assessments_course_due_idx
  ON public.assessments (course_id, due_date)
  WHERE status = 'published' AND type = 'assignment';

-- ---------------------------------------------------------------------------
-- 3. student_feed()
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.student_feed(
  p_page_size integer DEFAULT NULL,
  p_cursor text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  -- "Due soon": change these two to widen or narrow the window.
  c_due_ahead constant interval := interval '14 days';
  c_overdue_for constant interval := interval '7 days';
  c_max_due_soon constant integer := 100;

  v_tenant uuid := public.assert_active_student();
  v_size integer := public.clamp_page_size(p_page_size);
  v_courses uuid[];
  v_after_at timestamptz;
  v_after_id uuid;
  v_cursor jsonb;
  v_due_soon jsonb := '[]'::jsonb;
  v_lessons jsonb := '[]'::jsonb;
  v_n integer := 0;
  v_more boolean := false;
  v_last_at timestamptz;
  v_last_id uuid;
  r record;
  v_next text;
BEGIN
  -- The cursor is the last lesson of the previous page: {"c": published_at, "i": id, "d": "feed"}.
  IF nullif(p_cursor, '') IS NOT NULL THEN
    BEGIN
      v_cursor := convert_from(
        decode(translate(p_cursor, '-_', '+/') || repeat('=', (4 - length(p_cursor) % 4) % 4), 'base64'),
        'UTF8')::jsonb;
      IF v_cursor ->> 'd' IS DISTINCT FROM 'feed'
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

  -- The student's courses, by the same rule as the table policies.
  v_courses := ARRAY(SELECT public.student_course_ids());

  -- Assignments due soon: first page only.
  IF v_after_id IS NULL THEN
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.due_date, x.id), '[]'::jsonb)
    INTO v_due_soon
    FROM (
      SELECT a.id, a.title, a.due_date, a.published_at,
             c.id AS course_id, cl.name AS class_name, s.name AS subject_name
      FROM public.assessments a
      JOIN public.courses c ON c.id = a.course_id AND c.tenant_id = a.tenant_id
      JOIN public.class_subjects cs ON cs.id = c.class_subject_id AND cs.tenant_id = c.tenant_id
      JOIN public.classes cl ON cl.id = cs.class_id AND cl.tenant_id = cs.tenant_id
      JOIN public.subjects s ON s.id = cs.subject_id AND s.tenant_id = cs.tenant_id
      WHERE a.tenant_id = v_tenant
        AND a.course_id = ANY (v_courses)
        AND a.status = 'published'
        AND a.type = 'assignment'
        AND a.due_date >= now() - c_overdue_for
        AND a.due_date <= now() + c_due_ahead
      ORDER BY a.due_date, a.id
      LIMIT c_max_due_soon
    ) x;
  END IF;

  -- Published lessons, newest first, one page (one extra row tells us if there is a next page).
  FOR r IN
    SELECT l.id, l.title, l.description, l.published_at,
           c.id AS course_id, cl.name AS class_name, s.name AS subject_name
    FROM public.lessons l
    JOIN public.courses c ON c.id = l.course_id AND c.tenant_id = l.tenant_id
    JOIN public.class_subjects cs ON cs.id = c.class_subject_id AND cs.tenant_id = c.tenant_id
    JOIN public.classes cl ON cl.id = cs.class_id AND cl.tenant_id = cs.tenant_id
    JOIN public.subjects s ON s.id = cs.subject_id AND s.tenant_id = cs.tenant_id
    WHERE l.tenant_id = v_tenant
      AND l.course_id = ANY (v_courses)
      AND l.status = 'published'
      AND l.published_at IS NOT NULL
      AND (v_after_id IS NULL OR (l.published_at, l.id) < (v_after_at, v_after_id))
    ORDER BY l.published_at DESC, l.id DESC
    LIMIT v_size + 1
  LOOP
    v_n := v_n + 1;
    IF v_n <= v_size THEN
      v_lessons := v_lessons || to_jsonb(r);
      v_last_at := r.published_at;
      v_last_id := r.id;
    ELSE
      v_more := true;
    END IF;
  END LOOP;

  IF v_more THEN
    v_next := rtrim(translate(replace(encode(convert_to(jsonb_build_object(
      'c', to_char(v_last_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
      'i', v_last_id,
      'd', 'feed')::text, 'UTF8'), 'base64'), E'\n', ''), '+/', '-_'), '=');
  END IF;

  RETURN jsonb_build_object(
    'due_soon', v_due_soon,
    'lessons', v_lessons,
    'paging', jsonb_build_object('page_size', v_size, 'next_cursor', v_next)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.student_feed(integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.student_feed(integer, text) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
