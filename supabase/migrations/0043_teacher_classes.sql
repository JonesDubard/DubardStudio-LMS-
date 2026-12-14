-- 0043: a teacher opens a class and drills into its students, subjects and courses (US-044).
--   1. my_classes()          the classes the caller is assigned to, with counts, paged (NF-13)
--   2. my_class()            one of those classes: the subjects the caller teaches in it and their courses
--   3. my_class_students()   the students of one of those classes, paged (NF-13)
--
-- Why functions and not plain table queries: years, terms, classes, subjects, class links and courses
-- are readable by every member of a school (0005), so row-level security alone would show a teacher
-- every class. These functions return only what is tied to the caller's own teacher_assignments, and
-- they check on every call that the caller is still an active teacher of the school in their token.
--
-- What "mine" means
--   class     a class where the caller is assigned to teach at least one subject (teacher_assignments)
--   subjects  only the subjects the caller teaches in that class (where they can publish)
--   courses   only the courses of those subjects
--   students  everyone actively enrolled in the class, whichever subject the caller teaches
--
-- Which academic year
--   Every function takes an optional p_year_id. Without it, the school's current academic year is used.
--   Courses are the ones whose term belongs to that year; students are the active enrolments of that year.
--   A school with no current year (and no p_year_id) shows its classes, with no courses and no students.
--
-- Answers (one JSON object each; ids are uuids, "year" is null when there is no year):
--   my_classes(p_year_id, p_page_size, p_cursor)
--     { "year": {id, name} | null,
--       "classes": [ {id, name, grade_level, created_at, subject_count, course_count, student_count} ],
--       "paging": {page_size, next_cursor} }          newest class first, then by id (NF-13)
--   my_class(p_class_id, p_year_id)
--     { "year": {id, name} | null, "class": {id, name, grade_level}, "student_count": n,
--       "subjects": [ {class_subject_id, subject_id, subject_name, role} ],
--       "courses":  [ {course_id, course_name, status, class_subject_id, subject_name,
--                      term_id, term_name, term_start, term_is_current} ] }
--       subjects and courses are small lists, capped at 100 each
--   my_class_students(p_class_id, p_year_id, p_page_size, p_cursor)
--     { "year": {id, name} | null,
--       "students": [ {id, full_name, email, student_number, enrolled_at} ],
--       "paging": {page_size, next_cursor} }          most recently enrolled first, then by id
-- Page size: default 20, never more than 100 (clamp_page_size from 0021). The cursor has the same shape
-- as the Edge Function paging helper's ({c, i, d}, base64url).
-- Errors (the message starts with a code): not_teacher, class_not_found, year_not_found, invalid_cursor.
-- A class of another school, or one the caller is not assigned to, is "class_not_found" (the same answer).
--
-- Needs 0005, 0008 and 0021 applied first. Safe to re-run.
-- assert_active_teacher() is the same function as in the teacher-lessons migration (US-045): whichever
-- migration is applied first creates it, and the other one replaces it with the same text.

BEGIN;

DO $$
DECLARE
  missing text[] := '{}';
BEGIN
  IF to_regclass('public.teacher_assignments') IS NULL OR to_regclass('public.enrollments') IS NULL THEN
    missing := missing || '0008 (teacher_assignments, enrollments)'::text;
  END IF;
  IF to_regprocedure('public.clamp_page_size(integer)') IS NULL THEN missing := missing || '0021 (clamp_page_size)'::text; END IF;
  IF to_regprocedure('public.jwt_has_role(text)') IS NULL OR to_regprocedure('public.jwt_tenant_id()') IS NULL THEN
    missing := missing || '0005 (jwt helpers)'::text;
  END IF;
  IF array_length(missing, 1) > 0 THEN
    RAISE EXCEPTION '0043 needs these applied first: %', array_to_string(missing, ', ');
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 1. The caller must still be an active teacher of the school in their token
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
-- 2. Helpers (only used by the functions below)
-- ---------------------------------------------------------------------------

-- A paging cursor with the same shape as the Edge Function helper's: base64url of {c, i, d}.
CREATE OR REPLACE FUNCTION public.encode_page_cursor(p_at timestamptz, p_id uuid)
RETURNS text
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT rtrim(translate(replace(encode(convert_to(jsonb_build_object(
    'c', to_char(p_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
    'i', p_id,
    'd', 'newest')::text, 'UTF8'), 'base64'), E'\n', ''), '+/', '-_'), '=')
$$;

-- Empty cursor -> two NULLs (first page). A cursor that is not one of ours -> invalid_cursor.
CREATE OR REPLACE FUNCTION public.decode_page_cursor(p_cursor text, OUT cursor_at timestamptz, OUT cursor_id uuid)
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
DECLARE
  v jsonb;
BEGIN
  cursor_at := NULL;
  cursor_id := NULL;
  IF nullif(p_cursor, '') IS NULL THEN RETURN; END IF;
  BEGIN
    v := convert_from(
      decode(translate(p_cursor, '-_', '+/') || repeat('=', (4 - length(p_cursor) % 4) % 4), 'base64'),
      'UTF8')::jsonb;
    IF jsonb_typeof(v) <> 'object'
       OR v ->> 'd' IS DISTINCT FROM 'newest'
       OR coalesce(v ->> 'c', '') !~ '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(\.\d{1,6})?(Z|[+-]\d{2}(:?\d{2})?)$'
       OR coalesce(v ->> 'i', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
      RAISE EXCEPTION 'bad cursor';
    END IF;
    cursor_at := (v ->> 'c')::timestamptz;
    cursor_id := (v ->> 'i')::uuid;
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'invalid_cursor: cursor is not valid' USING ERRCODE = 'check_violation';
  END;
END;
$$;

-- The year asked for (it must belong to the school), or the school's current year, or nothing.
CREATE OR REPLACE FUNCTION public.pick_academic_year(p_tenant uuid, p_year_id uuid, OUT year_id uuid, OUT year_name text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  year_id := NULL;
  year_name := NULL;
  IF p_year_id IS NOT NULL THEN
    SELECT y.id, y.name INTO year_id, year_name
    FROM public.academic_years y WHERE y.id = p_year_id AND y.tenant_id = p_tenant;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'year_not_found: that academic year does not exist in this school'
        USING ERRCODE = 'no_data_found';
    END IF;
  ELSE
    SELECT y.id, y.name INTO year_id, year_name
    FROM public.academic_years y WHERE y.tenant_id = p_tenant AND y.is_current LIMIT 1;
  END IF;
END;
$$;

-- Is the teacher assigned to teach at least one subject in this class (in this school)?
CREATE OR REPLACE FUNCTION public.teacher_teaches_class(p_tenant uuid, p_teacher uuid, p_class uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.teacher_assignments ta
    JOIN public.class_subjects cs ON cs.id = ta.class_subject_id AND cs.tenant_id = ta.tenant_id
    JOIN public.classes cl ON cl.id = cs.class_id AND cl.tenant_id = cs.tenant_id
    WHERE ta.teacher_id = p_teacher AND ta.tenant_id = p_tenant
      AND cs.class_id = p_class AND cl.tenant_id = p_tenant
  )
$$;

REVOKE ALL ON FUNCTION public.encode_page_cursor(timestamptz, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.decode_page_cursor(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.pick_academic_year(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.teacher_teaches_class(uuid, uuid, uuid) FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. my_classes(): the caller's classes, newest first, with counts
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.my_classes(
  p_year_id uuid DEFAULT NULL,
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
  v_year_id uuid;
  v_year_name text;
  v_after_at timestamptz;
  v_after_id uuid;
  v_rows jsonb := '[]'::jsonb;
  v_n integer := 0;
  v_more boolean := false;
  v_last_at timestamptz;
  v_last_id uuid;
  v_next text;
  r record;
BEGIN
  SELECT py.year_id, py.year_name INTO v_year_id, v_year_name
  FROM public.pick_academic_year(v_tenant, p_year_id) py;
  SELECT dc.cursor_at, dc.cursor_id INTO v_after_at, v_after_id
  FROM public.decode_page_cursor(p_cursor) dc;

  FOR r IN
    SELECT cl.id, cl.name, cl.grade_level, cl.created_at,
      (SELECT count(DISTINCT cs.subject_id)
         FROM public.teacher_assignments ta
         JOIN public.class_subjects cs ON cs.id = ta.class_subject_id AND cs.tenant_id = ta.tenant_id
         WHERE ta.teacher_id = v_uid AND ta.tenant_id = v_tenant AND cs.class_id = cl.id) AS subject_count,
      CASE WHEN v_year_id IS NULL THEN 0 ELSE
        (SELECT count(*)
           FROM public.teacher_assignments ta
           JOIN public.class_subjects cs ON cs.id = ta.class_subject_id AND cs.tenant_id = ta.tenant_id
           JOIN public.courses co ON co.class_subject_id = cs.id AND co.tenant_id = cs.tenant_id
           JOIN public.terms te ON te.id = co.term_id AND te.tenant_id = co.tenant_id
           WHERE ta.teacher_id = v_uid AND ta.tenant_id = v_tenant AND cs.class_id = cl.id
             AND te.academic_year_id = v_year_id)
      END AS course_count,
      CASE WHEN v_year_id IS NULL THEN 0 ELSE
        (SELECT count(DISTINCT e.student_id)
           FROM public.enrollments e
           WHERE e.class_id = cl.id AND e.tenant_id = v_tenant
             AND e.academic_year_id = v_year_id AND e.status = 'active')
      END AS student_count
    FROM public.classes cl
    WHERE cl.tenant_id = v_tenant
      AND public.teacher_teaches_class(v_tenant, v_uid, cl.id)
      AND (v_after_id IS NULL OR (cl.created_at, cl.id) < (v_after_at, v_after_id))
    ORDER BY cl.created_at DESC, cl.id DESC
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
    v_next := public.encode_page_cursor(v_last_at, v_last_id);
  END IF;

  RETURN jsonb_build_object(
    'year', CASE WHEN v_year_id IS NULL THEN 'null'::jsonb ELSE jsonb_build_object('id', v_year_id, 'name', v_year_name) END,
    'classes', v_rows,
    'paging', jsonb_build_object('page_size', v_size, 'next_cursor', v_next)
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- 4. my_class(): one class, with the subjects the caller teaches in it and their courses
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.my_class(
  p_class_id uuid,
  p_year_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_tenant uuid := public.assert_active_teacher();
  v_uid uuid := auth.uid();
  v_year_id uuid;
  v_year_name text;
  v_class record;
  v_subjects jsonb;
  v_courses jsonb;
  v_students bigint := 0;
BEGIN
  SELECT cl.id, cl.name, cl.grade_level INTO v_class
  FROM public.classes cl
  WHERE cl.id = p_class_id AND cl.tenant_id = v_tenant
    AND public.teacher_teaches_class(v_tenant, v_uid, cl.id);
  IF NOT FOUND THEN
    RAISE EXCEPTION 'class_not_found: that class does not exist, or you are not assigned to it'
      USING ERRCODE = 'no_data_found';
  END IF;

  SELECT py.year_id, py.year_name INTO v_year_id, v_year_name
  FROM public.pick_academic_year(v_tenant, p_year_id) py;

  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.subject_name, x.class_subject_id), '[]'::jsonb) INTO v_subjects
  FROM (
    SELECT cs.id AS class_subject_id, s.id AS subject_id, s.name AS subject_name, ta.role::text AS role
    FROM public.teacher_assignments ta
    JOIN public.class_subjects cs ON cs.id = ta.class_subject_id AND cs.tenant_id = ta.tenant_id
    JOIN public.subjects s ON s.id = cs.subject_id AND s.tenant_id = cs.tenant_id
    WHERE ta.teacher_id = v_uid AND ta.tenant_id = v_tenant AND cs.class_id = p_class_id
    ORDER BY s.name, cs.id
    LIMIT 100
  ) x;

  IF v_year_id IS NULL THEN
    v_courses := '[]'::jsonb;
  ELSE
    SELECT coalesce(jsonb_agg(to_jsonb(y) ORDER BY y.term_start, y.course_id), '[]'::jsonb) INTO v_courses
    FROM (
      SELECT co.id AS course_id, co.name AS course_name, co.status::text AS status,
             cs.id AS class_subject_id, s.name AS subject_name,
             te.id AS term_id, te.name AS term_name, te.start_date AS term_start, te.is_current AS term_is_current
      FROM public.teacher_assignments ta
      JOIN public.class_subjects cs ON cs.id = ta.class_subject_id AND cs.tenant_id = ta.tenant_id
      JOIN public.subjects s ON s.id = cs.subject_id AND s.tenant_id = cs.tenant_id
      JOIN public.courses co ON co.class_subject_id = cs.id AND co.tenant_id = cs.tenant_id
      JOIN public.terms te ON te.id = co.term_id AND te.tenant_id = co.tenant_id
      WHERE ta.teacher_id = v_uid AND ta.tenant_id = v_tenant AND cs.class_id = p_class_id
        AND te.academic_year_id = v_year_id
      ORDER BY te.start_date, co.id
      LIMIT 100
    ) y;

    SELECT count(DISTINCT e.student_id) INTO v_students
    FROM public.enrollments e
    WHERE e.class_id = p_class_id AND e.tenant_id = v_tenant
      AND e.academic_year_id = v_year_id AND e.status = 'active';
  END IF;

  RETURN jsonb_build_object(
    'year', CASE WHEN v_year_id IS NULL THEN 'null'::jsonb ELSE jsonb_build_object('id', v_year_id, 'name', v_year_name) END,
    'class', jsonb_build_object('id', v_class.id, 'name', v_class.name, 'grade_level', v_class.grade_level),
    'student_count', v_students,
    'subjects', v_subjects,
    'courses', v_courses
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- 5. my_class_students(): who is in one of the caller's classes, paged
--    Only what a teacher already sees of students in their classes (0008): name, email, student number.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.my_class_students(
  p_class_id uuid,
  p_year_id uuid DEFAULT NULL,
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
  v_year_id uuid;
  v_year_name text;
  v_after_at timestamptz;
  v_after_id uuid;
  v_rows jsonb := '[]'::jsonb;
  v_n integer := 0;
  v_more boolean := false;
  v_last_at timestamptz;
  v_last_id uuid;
  v_next text;
  r record;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.classes cl
    WHERE cl.id = p_class_id AND cl.tenant_id = v_tenant
      AND public.teacher_teaches_class(v_tenant, v_uid, cl.id)
  ) THEN
    RAISE EXCEPTION 'class_not_found: that class does not exist, or you are not assigned to it'
      USING ERRCODE = 'no_data_found';
  END IF;

  SELECT py.year_id, py.year_name INTO v_year_id, v_year_name
  FROM public.pick_academic_year(v_tenant, p_year_id) py;
  SELECT dc.cursor_at, dc.cursor_id INTO v_after_at, v_after_id
  FROM public.decode_page_cursor(p_cursor) dc;

  IF v_year_id IS NOT NULL THEN
    FOR r IN
      SELECT e.id AS enrollment_id, e.enrolled_at, p.id AS student_id, p.full_name, p.email, p.student_number
      FROM public.enrollments e
      JOIN public.profiles p ON p.id = e.student_id AND p.tenant_id = e.tenant_id
      WHERE e.class_id = p_class_id AND e.tenant_id = v_tenant
        AND e.academic_year_id = v_year_id AND e.status = 'active'
        AND (v_after_id IS NULL OR (e.enrolled_at, e.id) < (v_after_at, v_after_id))
      ORDER BY e.enrolled_at DESC, e.id DESC
      LIMIT v_size + 1
    LOOP
      v_n := v_n + 1;
      IF v_n <= v_size THEN
        v_rows := v_rows || jsonb_build_object(
          'id', r.student_id, 'full_name', r.full_name, 'email', r.email,
          'student_number', r.student_number, 'enrolled_at', r.enrolled_at);
        v_last_at := r.enrolled_at;
        v_last_id := r.enrollment_id;
      ELSE
        v_more := true;
      END IF;
    END LOOP;
  END IF;

  IF v_more THEN
    v_next := public.encode_page_cursor(v_last_at, v_last_id);
  END IF;

  RETURN jsonb_build_object(
    'year', CASE WHEN v_year_id IS NULL THEN 'null'::jsonb ELSE jsonb_build_object('id', v_year_id, 'name', v_year_name) END,
    'students', v_rows,
    'paging', jsonb_build_object('page_size', v_size, 'next_cursor', v_next)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.my_classes(uuid, integer, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_class(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_class_students(uuid, uuid, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_classes(uuid, integer, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_class(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_class_students(uuid, uuid, integer, text) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;