-- 0052: copy a lesson into another term (US-052)
--   duplicate_lesson(lesson, term | course)   one call: a new draft with the same title and description in the
--                                             target course, its materials copied in the same order, and
--                                             copied_from_lesson_id pointing back at the original
--   a guard                                   copied_from_lesson_id can only be set by that function
--
-- Rules
--   - The caller must be an active teacher of the school (assert_active_teacher(), 0036).
--   - The caller must be able to read the original: its author, or a teacher assigned to its course when it is
--     not a draft (the same rule as the lessons table). Anything else answers lesson_not_found.
--   - The caller must be assigned to the TARGET course (US-052.3). Otherwise not_assigned.
--   - The target is given as a term (the course of the same class and subject in that term) or as a course.
--     Exactly one of the two. A term with no such course answers no_course_in_term.
--   - The copy is always a draft owned by the caller, whoever wrote the original, and is not "reusable" (US-052.1).
--   - Materials are copied as new rows that point at the SAME files and links (US-052.2): no file is copied,
--     so the copy costs no storage. The order of the materials is kept.
--   - The original is not touched (US-052.4). Nothing is copied from assessments, grades or submissions.
--   - All or nothing: if any material cannot be copied, no lesson is created.
--   - If the original is deleted later, the copy stays and copied_from_lesson_id becomes empty (0006).
--
-- Because copies share files, deleting a material only removes its file when no other material still uses it.
-- (The app does this in app/teacher/lessons/actions.ts; the files table refuses to delete a file that a material still uses.)
--
-- Errors (the message starts with a code): invalid_input, lesson_not_found, no_course_in_term, not_assigned, not_teacher.
-- Needs 0006, 0036 (assert_active_teacher), 0044 (lesson materials) applied first. Safe to re-run.

BEGIN;

DO $$
DECLARE
  missing text[] := '{}';
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                 WHERE table_schema = 'public' AND table_name = 'lessons' AND column_name = 'copied_from_lesson_id') THEN
    missing := missing || '0006 (lessons.copied_from_lesson_id)'::text;
  END IF;
  IF to_regprocedure('public.assert_active_teacher()') IS NULL THEN missing := missing || '0036 (assert_active_teacher)'::text; END IF;
  IF to_regprocedure('public.teacher_course_ids()') IS NULL THEN missing := missing || '0008 (teacher_course_ids)'::text; END IF;
  IF to_regprocedure('public.lesson_materials_set_order()') IS NULL THEN missing := missing || '0044 (lesson materials)'::text; END IF;
  IF array_length(missing, 1) > 0 THEN
    RAISE EXCEPTION '0052 needs these applied first: %', array_to_string(missing, ', ');
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- The guard: only duplicate_lesson() may set where a lesson was copied from.
-- Calls from the app come in as the role "authenticated"; the function below runs as its owner.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.lessons_copied_from_guard()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF current_user = 'authenticated' THEN
    IF TG_OP = 'INSERT' AND NEW.copied_from_lesson_id IS NOT NULL THEN
      RAISE EXCEPTION 'copied_from_lesson_id is set by duplicate_lesson() only' USING ERRCODE = 'insufficient_privilege';
    ELSIF TG_OP = 'UPDATE' AND NEW.copied_from_lesson_id IS DISTINCT FROM OLD.copied_from_lesson_id THEN
      RAISE EXCEPTION 'copied_from_lesson_id cannot be changed' USING ERRCODE = 'insufficient_privilege';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.lessons_copied_from_guard() FROM PUBLIC;
DROP TRIGGER IF EXISTS lessons_copied_from_guard ON public.lessons;
CREATE TRIGGER lessons_copied_from_guard
  BEFORE INSERT OR UPDATE OF copied_from_lesson_id ON public.lessons
  FOR EACH ROW EXECUTE FUNCTION public.lessons_copied_from_guard();

-- ---------------------------------------------------------------------------
-- duplicate_lesson(p_lesson_id, p_term_id, p_course_id)
--   returns {"lesson_id": new lesson, "course_id": target course, "materials_copied": n}
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.duplicate_lesson(
  p_lesson_id uuid,
  p_term_id uuid DEFAULT NULL,
  p_course_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_tenant uuid := public.assert_active_teacher();
  v_uid uuid := auth.uid();
  v_source record;
  v_course uuid;
  v_new uuid;
  v_n integer;
BEGIN
  IF p_lesson_id IS NULL OR (p_term_id IS NULL) = (p_course_id IS NULL) THEN
    RAISE EXCEPTION 'invalid_input: give the lesson and either a term or a course' USING ERRCODE = 'check_violation';
  END IF;

  -- The original: in this school, and readable by this teacher (the lessons table's own rule).
  SELECT l.id, l.title, l.description, l.course_id, c.class_subject_id
    INTO v_source
  FROM public.lessons l
  JOIN public.courses c ON c.id = l.course_id AND c.tenant_id = l.tenant_id
  WHERE l.id = p_lesson_id
    AND l.tenant_id = v_tenant
    AND (l.created_by = v_uid
         OR (l.status <> 'draft' AND l.course_id IN (SELECT public.teacher_course_ids())));
  IF NOT FOUND THEN
    RAISE EXCEPTION 'lesson_not_found: no such lesson, or you cannot see it' USING ERRCODE = 'no_data_found';
  END IF;

  -- The target course.
  IF p_course_id IS NOT NULL THEN
    SELECT c.id INTO v_course FROM public.courses c WHERE c.id = p_course_id AND c.tenant_id = v_tenant;
    IF v_course IS NULL THEN
      RAISE EXCEPTION 'not_assigned: you are not assigned to that course' USING ERRCODE = 'insufficient_privilege';
    END IF;
  ELSE
    SELECT c.id INTO v_course
    FROM public.courses c
    WHERE c.tenant_id = v_tenant AND c.class_subject_id = v_source.class_subject_id AND c.term_id = p_term_id;
    IF v_course IS NULL THEN
      RAISE EXCEPTION 'no_course_in_term: this class and subject has no course in that term yet' USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  IF v_course NOT IN (SELECT public.teacher_course_ids()) THEN
    RAISE EXCEPTION 'not_assigned: you are not assigned to that course' USING ERRCODE = 'insufficient_privilege';
  END IF;

  -- The copy: a draft of the caller's, pointing back at the original.
  INSERT INTO public.lessons (tenant_id, course_id, title, description, status, created_by, copied_from_lesson_id)
  VALUES (v_tenant, v_course, v_source.title, v_source.description, 'draft', v_uid, v_source.id)
  RETURNING id INTO v_new;

  -- The materials: new rows, the same files and links, the same order.
  INSERT INTO public.lesson_materials (tenant_id, lesson_id, kind, file_id, external_url, sort_order)
  SELECT m.tenant_id, v_new, m.kind, m.file_id, m.external_url, m.sort_order
  FROM public.lesson_materials m
  WHERE m.lesson_id = v_source.id AND m.tenant_id = v_tenant
  ORDER BY m.sort_order, m.id;
  GET DIAGNOSTICS v_n = ROW_COUNT;

  RETURN jsonb_build_object('lesson_id', v_new, 'course_id', v_course, 'materials_copied', v_n);
END;
$$;

REVOKE ALL ON FUNCTION public.duplicate_lesson(uuid, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.duplicate_lesson(uuid, uuid, uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;