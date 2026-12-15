-- 0051: the parent view. A parent follows each of their children's work and lessons, read-only.
--
--   parent_children_list()
--     { "children": [ { "id", "name" } ] }       linked children who are active students, by name
--
--   parent_child_work(p_child_id, p_list, p_page_size, p_cursor)
--     p_list = 'upcoming'  published assessments due from now on (or with no due date), soonest first,
--                          no due date last
--     p_list = 'overdue'   published assignments past their due date that the child has not handed in
--                          and that have no released grade, most recently missed first
--     { "items": [ { "id", "title", "type", "due_date", "status", "course_id", "class_name",
--                    "subject_name" } ], "paging": { "page_size", "next_cursor" } }
--
--   parent_child_lessons(p_child_id, p_page_size, p_cursor)
--     published lessons of the child's classes, newest first
--     { "items": [ { "id", "title", "description", "published_at", "course_id", "class_name",
--                    "subject_name" } ], "paging": { "page_size", "next_cursor" } }
--
-- Who may call them: an active parent of the school in their token (assert_active_parent()).
-- Which children: only the caller's own linked children in this school who are still active students.
-- Any other child id, from this school or another, gets the same answer: not_found.
-- Which courses: the child's active enrollments, in the academic year of the enrollment
-- (enrolled_course_ids(), 0008), the same rule as the table policies. Never drafts.
-- Paging (NF-13): clamp_page_size() (default 20, at most 100), and a cursor that is tied to its list
-- and its child, so it cannot be reused for another list or another child.
--
-- Parents can't change anything: these functions only read, and the table rules give parents no
-- insert, update or delete (checked in tests/rls/0051_parent_view_tests.sql).
--
-- Safe to re-run. Needs 0008, 0009, 0021, 0043 (indexes) and 0047 (is_active_member()).

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. assert_active_parent(): same as assert_active_student() (0043), for parents.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.assert_active_parent()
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
  IF v_tenant IS NULL OR v_uid IS NULL OR NOT public.jwt_has_role('parent') OR NOT EXISTS (
    SELECT 1 FROM public.memberships m
    JOIN public.profiles p ON p.id = m.profile_id AND p.tenant_id = m.tenant_id
    WHERE m.profile_id = v_uid AND m.tenant_id = v_tenant
      AND m.role::text = 'parent' AND m.status::text = 'active' AND p.status::text = 'active'
  ) THEN
    RAISE EXCEPTION 'not_parent: only a parent of this school can do this'
      USING ERRCODE = 'insufficient_privilege';
  END IF;
  RETURN v_tenant;
END;
$$;

REVOKE ALL ON FUNCTION public.assert_active_parent() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.assert_active_parent() TO service_role;

-- ---------------------------------------------------------------------------
-- 2. parent_child_courses(): the courses of one of the caller's children, or not_found.
--    Internal: called only by the functions below.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.parent_child_courses(p_tenant uuid, p_child_id uuid)
RETURNS uuid[]
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF p_child_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.parent_children pc
    JOIN public.memberships m
      ON m.profile_id = pc.student_id AND m.tenant_id = pc.tenant_id
     AND m.role::text = 'student' AND m.status::text = 'active'
    WHERE pc.parent_id = auth.uid() AND pc.student_id = p_child_id AND pc.tenant_id = p_tenant
  ) THEN
    RAISE EXCEPTION 'not_found: no such child' USING ERRCODE = 'no_data_found';
  END IF;
  RETURN ARRAY(SELECT public.enrolled_course_ids(ARRAY[p_child_id]));
END;
$$;

REVOKE ALL ON FUNCTION public.parent_child_courses(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.parent_child_courses(uuid, uuid) TO service_role;

-- Cursor helpers (internal). A cursor is base64url JSON with a "d" tag naming its list.
CREATE OR REPLACE FUNCTION public.parent_cursor_encode(p_body jsonb)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT rtrim(translate(replace(encode(convert_to(p_body::text, 'UTF8'), 'base64'), E'\n', ''), '+/', '-_'), '=')
$$;

CREATE OR REPLACE FUNCTION public.parent_cursor_decode(p_cursor text, p_tag text, p_child_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
DECLARE
  v jsonb;
BEGIN
  IF nullif(p_cursor, '') IS NULL THEN
    RETURN NULL;
  END IF;
  BEGIN
    v := convert_from(
      decode(translate(p_cursor, '-_', '+/') || repeat('=', (4 - length(p_cursor) % 4) % 4), 'base64'),
      'UTF8')::jsonb;
    IF v ->> 'd' IS DISTINCT FROM p_tag
       OR v ->> 'ch' IS DISTINCT FROM p_child_id::text
       OR coalesce(v ->> 'i', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       OR (v ->> 't' IS NOT NULL AND (v ->> 't') !~ '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(\.\d{1,6})?(Z|[+-]\d{2}(:?\d{2})?)$') THEN
      RAISE EXCEPTION 'bad cursor';
    END IF;
    PERFORM (v ->> 't')::timestamptz, (v ->> 'i')::uuid;
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'invalid_cursor: cursor is not valid' USING ERRCODE = 'check_violation';
  END;
  RETURN v;
END;
$$;

REVOKE ALL ON FUNCTION public.parent_cursor_encode(jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.parent_cursor_decode(text, text, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.parent_cursor_encode(jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.parent_cursor_decode(text, text, uuid) TO service_role;

-- ---------------------------------------------------------------------------
-- 3. parent_children_list()
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.parent_children_list()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  -- A parent has a handful of children; the cap only keeps the answer bounded.
  c_max constant integer := 100;
  v_tenant uuid := public.assert_active_parent();
  v_children jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name) ORDER BY x.name, x.id), '[]'::jsonb)
  INTO v_children
  FROM (
    SELECT p.id, coalesce(nullif(btrim(p.full_name), ''), 'Student') AS name
    FROM public.parent_children pc
    JOIN public.memberships m
      ON m.profile_id = pc.student_id AND m.tenant_id = pc.tenant_id
     AND m.role::text = 'student' AND m.status::text = 'active'
    JOIN public.profiles p ON p.id = pc.student_id AND p.tenant_id = pc.tenant_id
    WHERE pc.parent_id = auth.uid() AND pc.tenant_id = v_tenant
    ORDER BY 2, 1
    LIMIT c_max
  ) x;
  RETURN jsonb_build_object('children', v_children);
END;
$$;

REVOKE ALL ON FUNCTION public.parent_children_list() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.parent_children_list() TO authenticated;

-- ---------------------------------------------------------------------------
-- 4. parent_child_work()
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.parent_child_work(
  p_child_id uuid,
  p_list text DEFAULT 'upcoming',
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
  v_tenant uuid := public.assert_active_parent();
  v_courses uuid[];
  v_size integer := public.clamp_page_size(p_page_size);
  v_tag text;
  v_cur jsonb;
  -- Sort key: the due date, with "no due date" as infinity (upcoming only).
  v_after_t timestamptz;
  v_after_id uuid;
  v_items jsonb := '[]'::jsonb;
  v_n integer := 0;
  v_more boolean := false;
  v_last_t timestamptz;
  v_last_id uuid;
  v_next text;
  v_now timestamptz := now();
  r record;
BEGIN
  IF p_list IS NULL OR p_list NOT IN ('upcoming', 'overdue') THEN
    RAISE EXCEPTION 'invalid_list: list must be upcoming or overdue' USING ERRCODE = 'check_violation';
  END IF;
  v_courses := public.parent_child_courses(v_tenant, p_child_id);
  v_tag := 'parent_' || p_list;
  v_cur := public.parent_cursor_decode(p_cursor, v_tag, p_child_id);
  IF v_cur IS NOT NULL THEN
    v_after_t := coalesce((v_cur ->> 't')::timestamptz, 'infinity'::timestamptz);
    v_after_id := (v_cur ->> 'i')::uuid;
  END IF;

  FOR r IN
    SELECT a.id, a.title, a.type::text AS type, a.due_date,
           coalesce(a.due_date, 'infinity'::timestamptz) AS sort_t,
           c.id AS course_id, cl.name AS class_name, s.name AS subject_name
    FROM public.assessments a
    JOIN public.courses c ON c.id = a.course_id AND c.tenant_id = a.tenant_id
    JOIN public.class_subjects cs ON cs.id = c.class_subject_id AND cs.tenant_id = c.tenant_id
    JOIN public.classes cl ON cl.id = cs.class_id AND cl.tenant_id = cs.tenant_id
    JOIN public.subjects s ON s.id = cs.subject_id AND s.tenant_id = cs.tenant_id
    WHERE a.tenant_id = v_tenant
      AND a.course_id = ANY (v_courses)
      AND a.status = 'published'
      AND (
        (p_list = 'upcoming' AND (a.due_date IS NULL OR a.due_date >= v_now)
          AND (v_after_id IS NULL
               OR (coalesce(a.due_date, 'infinity'::timestamptz), a.id) > (v_after_t, v_after_id)))
        OR
        (p_list = 'overdue' AND a.type = 'assignment' AND a.due_date < v_now
          AND NOT EXISTS (
            SELECT 1 FROM public.submissions sub
            WHERE sub.assessment_id = a.id AND sub.student_id = p_child_id AND sub.tenant_id = v_tenant
              AND sub.status::text IN ('submitted', 'resubmitted'))
          AND NOT EXISTS (
            SELECT 1 FROM public.grades g
            WHERE g.assessment_id = a.id AND g.student_id = p_child_id AND g.tenant_id = v_tenant
              AND g.released_at IS NOT NULL)
          AND (v_after_id IS NULL OR (a.due_date, a.id) < (v_after_t, v_after_id)))
      )
    ORDER BY
      CASE WHEN p_list = 'upcoming' THEN coalesce(a.due_date, 'infinity'::timestamptz) END ASC,
      CASE WHEN p_list = 'upcoming' THEN a.id END ASC,
      CASE WHEN p_list = 'overdue' THEN a.due_date END DESC,
      CASE WHEN p_list = 'overdue' THEN a.id END DESC
    LIMIT v_size + 1
  LOOP
    v_n := v_n + 1;
    IF v_n <= v_size THEN
      v_items := v_items || jsonb_build_object(
        'id', r.id, 'title', r.title, 'type', r.type, 'due_date', r.due_date,
        'status', p_list, 'course_id', r.course_id,
        'class_name', r.class_name, 'subject_name', r.subject_name);
      v_last_t := r.due_date;
      v_last_id := r.id;
    ELSE
      v_more := true;
    END IF;
  END LOOP;

  IF v_more THEN
    v_next := public.parent_cursor_encode(jsonb_build_object(
      't', to_char(v_last_t AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
      'i', v_last_id, 'ch', p_child_id, 'd', v_tag));
  END IF;

  RETURN jsonb_build_object(
    'items', v_items,
    'paging', jsonb_build_object('page_size', v_size, 'next_cursor', v_next));
END;
$$;

REVOKE ALL ON FUNCTION public.parent_child_work(uuid, text, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.parent_child_work(uuid, text, integer, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 5. parent_child_lessons()
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.parent_child_lessons(
  p_child_id uuid,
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
  v_tenant uuid := public.assert_active_parent();
  v_courses uuid[];
  v_size integer := public.clamp_page_size(p_page_size);
  v_cur jsonb;
  v_after_t timestamptz;
  v_after_id uuid;
  v_items jsonb := '[]'::jsonb;
  v_n integer := 0;
  v_more boolean := false;
  v_last_t timestamptz;
  v_last_id uuid;
  v_next text;
  r record;
BEGIN
  v_courses := public.parent_child_courses(v_tenant, p_child_id);
  v_cur := public.parent_cursor_decode(p_cursor, 'parent_lessons', p_child_id);
  IF v_cur IS NOT NULL THEN
    IF v_cur ->> 't' IS NULL THEN
      RAISE EXCEPTION 'invalid_cursor: cursor is not valid' USING ERRCODE = 'check_violation';
    END IF;
    v_after_t := (v_cur ->> 't')::timestamptz;
    v_after_id := (v_cur ->> 'i')::uuid;
  END IF;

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
      AND (v_after_id IS NULL OR (l.published_at, l.id) < (v_after_t, v_after_id))
    ORDER BY l.published_at DESC, l.id DESC
    LIMIT v_size + 1
  LOOP
    v_n := v_n + 1;
    IF v_n <= v_size THEN
      v_items := v_items || to_jsonb(r);
      v_last_t := r.published_at;
      v_last_id := r.id;
    ELSE
      v_more := true;
    END IF;
  END LOOP;

  IF v_more THEN
    v_next := public.parent_cursor_encode(jsonb_build_object(
      't', to_char(v_last_t AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
      'i', v_last_id, 'ch', p_child_id, 'd', 'parent_lessons'));
  END IF;

  RETURN jsonb_build_object(
    'items', v_items,
    'paging', jsonb_build_object('page_size', v_size, 'next_cursor', v_next));
END;
$$;

REVOKE ALL ON FUNCTION public.parent_child_lessons(uuid, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.parent_child_lessons(uuid, integer, text) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
