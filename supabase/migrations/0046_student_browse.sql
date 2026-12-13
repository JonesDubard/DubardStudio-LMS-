-- 0046 (US-062): a student browses their classes, subjects and courses, and the published lessons
-- of a course, to find older lessons.
--
--   student_courses(p_page_size, p_cursor)
--     { "courses": [ {course_id, course_name, class_id, class_name, subject_id, subject_name,
--                     term_id, term_name, term_start, year_name, lesson_count} ],
--       "paging": {page_size, next_cursor} }
--     Sorted by class, subject, term start, then id, so the page can group them as they come.
--
--   student_course_lessons(p_course_id, p_page_size, p_cursor)
--     { "course": {course_id, course_name, class_name, subject_name, term_name},
--       "lessons": [ {id, title, description, published_at, sort_order} ],
--       "paging": {page_size, next_cursor} }
--     In the teacher's order (sort_order, then id). A course that is not the student's answers
--     not_found, the same as a course that does not exist, so ids of other classes reveal nothing.
--
-- Who may call them: an active student of the school in their token (assert_active_student(), 0043).
-- Which courses: student_course_ids() (0008), the rule the table policies use: active enrollments,
-- in the school of the token, courses whose term is in the enrollment's academic year.
-- Lessons: published only. Lists are paged with clamp_page_size() (0021): default 20, at most 100.
--
-- Migration number: 0044 and 0045 are taken by open PRs (#181, #178). Safe to re-run. Needs 0043.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Index: published lessons of a course in the teacher's order
-- ---------------------------------------------------------------------------

CREATE INDEX IF NOT EXISTS lessons_course_order_published_idx
  ON public.lessons (course_id, sort_order, id)
  WHERE status = 'published';

-- ---------------------------------------------------------------------------
-- 2. student_courses()
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.student_courses(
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
  v_tenant uuid := public.assert_active_student();
  v_size integer := public.clamp_page_size(p_page_size);
  v_courses uuid[];
  v_cursor jsonb;
  v_after_class text;
  v_after_subject text;
  v_after_start date;
  v_after_id uuid;
  v_rows jsonb := '[]'::jsonb;
  v_n integer := 0;
  v_more boolean := false;
  v_last record;
  r record;
  v_next text;
BEGIN
  -- Cursor: the sort key of the last course of the previous page.
  -- {"cl": class name, "su": subject name, "ts": term start, "i": course id, "d": "courses"}
  IF nullif(p_cursor, '') IS NOT NULL THEN
    BEGIN
      v_cursor := convert_from(
        decode(translate(p_cursor, '-_', '+/') || repeat('=', (4 - length(p_cursor) % 4) % 4), 'base64'),
        'UTF8')::jsonb;
      IF v_cursor ->> 'd' IS DISTINCT FROM 'courses'
         OR jsonb_typeof(v_cursor -> 'cl') IS DISTINCT FROM 'string'
         OR jsonb_typeof(v_cursor -> 'su') IS DISTINCT FROM 'string'
         OR coalesce(v_cursor ->> 'ts', '') !~ '^\d{4}-\d{2}-\d{2}$'
         OR coalesce(v_cursor ->> 'i', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
        RAISE EXCEPTION 'bad cursor';
      END IF;
      v_after_class := v_cursor ->> 'cl';
      v_after_subject := v_cursor ->> 'su';
      v_after_start := (v_cursor ->> 'ts')::date;
      v_after_id := (v_cursor ->> 'i')::uuid;
    EXCEPTION WHEN OTHERS THEN
      RAISE EXCEPTION 'invalid_cursor: cursor is not valid' USING ERRCODE = 'check_violation';
    END;
  END IF;

  v_courses := ARRAY(SELECT public.student_course_ids());

  FOR r IN
    SELECT c.id AS course_id, c.name AS course_name,
           cl.id AS class_id, cl.name AS class_name,
           s.id AS subject_id, s.name AS subject_name,
           t.id AS term_id, t.name AS term_name, t.start_date AS term_start,
           y.name AS year_name,
           (SELECT count(*) FROM public.lessons l
            WHERE l.course_id = c.id AND l.tenant_id = c.tenant_id AND l.status = 'published') AS lesson_count
    FROM public.courses c
    JOIN public.class_subjects cs ON cs.id = c.class_subject_id AND cs.tenant_id = c.tenant_id
    JOIN public.classes cl ON cl.id = cs.class_id AND cl.tenant_id = cs.tenant_id
    JOIN public.subjects s ON s.id = cs.subject_id AND s.tenant_id = cs.tenant_id
    JOIN public.terms t ON t.id = c.term_id AND t.tenant_id = c.tenant_id
    JOIN public.academic_years y ON y.id = t.academic_year_id AND y.tenant_id = t.tenant_id
    WHERE c.tenant_id = v_tenant
      AND c.id = ANY (v_courses)
      AND (v_after_id IS NULL
           OR (cl.name, s.name, t.start_date, c.id) > (v_after_class, v_after_subject, v_after_start, v_after_id))
    ORDER BY cl.name, s.name, t.start_date, c.id
    LIMIT v_size + 1
  LOOP
    v_n := v_n + 1;
    IF v_n <= v_size THEN
      v_rows := v_rows || to_jsonb(r);
      v_last := r;
    ELSE
      v_more := true;
    END IF;
  END LOOP;

  IF v_more THEN
    v_next := rtrim(translate(replace(encode(convert_to(jsonb_build_object(
      'cl', v_last.class_name, 'su', v_last.subject_name,
      'ts', to_char(v_last.term_start, 'YYYY-MM-DD'), 'i', v_last.course_id,
      'd', 'courses')::text, 'UTF8'), 'base64'), E'\n', ''), '+/', '-_'), '=');
  END IF;

  RETURN jsonb_build_object(
    'courses', v_rows,
    'paging', jsonb_build_object('page_size', v_size, 'next_cursor', v_next)
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- 3. student_course_lessons()
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.student_course_lessons(
  p_course_id uuid,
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
  v_tenant uuid := public.assert_active_student();
  v_size integer := public.clamp_page_size(p_page_size);
  v_course jsonb;
  v_cursor jsonb;
  v_after_order integer;
  v_after_id uuid;
  v_rows jsonb := '[]'::jsonb;
  v_n integer := 0;
  v_more boolean := false;
  v_last_order integer;
  v_last_id uuid;
  r record;
  v_next text;
BEGIN
  -- Not one of the student's courses, or no such course: the same answer.
  IF p_course_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.student_course_ids() AS mine(id) WHERE mine.id = p_course_id
  ) THEN
    RAISE EXCEPTION 'not_found: no such course' USING ERRCODE = 'no_data_found';
  END IF;

  -- Cursor: {"s": sort_order, "i": lesson id, "co": course id, "d": "course_lessons"}.
  -- It only works for the course it came from.
  IF nullif(p_cursor, '') IS NOT NULL THEN
    BEGIN
      v_cursor := convert_from(
        decode(translate(p_cursor, '-_', '+/') || repeat('=', (4 - length(p_cursor) % 4) % 4), 'base64'),
        'UTF8')::jsonb;
      IF v_cursor ->> 'd' IS DISTINCT FROM 'course_lessons'
         OR v_cursor ->> 'co' IS DISTINCT FROM p_course_id::text
         OR jsonb_typeof(v_cursor -> 's') IS DISTINCT FROM 'number'
         OR coalesce(v_cursor ->> 'i', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
        RAISE EXCEPTION 'bad cursor';
      END IF;
      v_after_order := (v_cursor ->> 's')::integer;
      v_after_id := (v_cursor ->> 'i')::uuid;
    EXCEPTION WHEN OTHERS THEN
      RAISE EXCEPTION 'invalid_cursor: cursor is not valid' USING ERRCODE = 'check_violation';
    END;
  END IF;

  SELECT jsonb_build_object('course_id', c.id, 'course_name', c.name, 'class_name', cl.name,
                            'subject_name', s.name, 'term_name', t.name)
  INTO v_course
  FROM public.courses c
  JOIN public.class_subjects cs ON cs.id = c.class_subject_id AND cs.tenant_id = c.tenant_id
  JOIN public.classes cl ON cl.id = cs.class_id AND cl.tenant_id = cs.tenant_id
  JOIN public.subjects s ON s.id = cs.subject_id AND s.tenant_id = cs.tenant_id
  JOIN public.terms t ON t.id = c.term_id AND t.tenant_id = c.tenant_id
  WHERE c.id = p_course_id AND c.tenant_id = v_tenant;

  FOR r IN
    SELECT l.id, l.title, l.description, l.published_at, l.sort_order
    FROM public.lessons l
    WHERE l.course_id = p_course_id
      AND l.tenant_id = v_tenant
      AND l.status = 'published'
      AND (v_after_id IS NULL OR (l.sort_order, l.id) > (v_after_order, v_after_id))
    ORDER BY l.sort_order, l.id
    LIMIT v_size + 1
  LOOP
    v_n := v_n + 1;
    IF v_n <= v_size THEN
      v_rows := v_rows || to_jsonb(r);
      v_last_order := r.sort_order;
      v_last_id := r.id;
    ELSE
      v_more := true;
    END IF;
  END LOOP;

  IF v_more THEN
    v_next := rtrim(translate(replace(encode(convert_to(jsonb_build_object(
      's', v_last_order, 'i', v_last_id, 'co', p_course_id, 'd', 'course_lessons')::text, 'UTF8'),
      'base64'), E'\n', ''), '+/', '-_'), '=');
  END IF;

  RETURN jsonb_build_object(
    'course', v_course,
    'lessons', v_rows,
    'paging', jsonb_build_object('page_size', v_size, 'next_cursor', v_next)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.student_courses(integer, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.student_course_lessons(uuid, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.student_courses(integer, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.student_course_lessons(uuid, integer, text) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
