-- 0041: attendance, the student must be enrolled in the class being marked (follows 0034)
--
-- 0034 checked "a class I teach" and "a student of mine" separately. A teacher of JSS 1 and
-- JSS 2 could mark a JSS 2 student present in JSS 1. Now the student must have an active
-- enrolment in that exact class, on insert and on update (before and after the change).
--
-- student_enrolled_in_class() is SECURITY DEFINER, so the check does not depend on what the
-- caller may read in enrollments, and it only looks at the caller's own school.
--
-- Safe to re-run. Needs 0034.

BEGIN;

DO $$
BEGIN
  IF to_regclass('public.attendance') IS NULL THEN
    RAISE EXCEPTION '0041 needs 0034 (attendance) applied first';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.student_enrolled_in_class(p_class_id uuid, p_student_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.enrollments e
    WHERE e.class_id = p_class_id
      AND e.student_id = p_student_id
      AND e.status = 'active'
      AND e.tenant_id = (SELECT public.jwt_tenant_id())
  )
$$;
REVOKE ALL ON FUNCTION public.student_enrolled_in_class(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.student_enrolled_in_class(uuid, uuid) TO authenticated, service_role;

DROP POLICY IF EXISTS attendance_teacher_insert ON public.attendance;
CREATE POLICY attendance_teacher_insert ON public.attendance
  FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT public.jwt_has_role('teacher'))
    AND class_id IN (SELECT public.teacher_class_ids())
    AND public.student_enrolled_in_class(class_id, student_id)
    AND recorded_by = (SELECT auth.uid())
  );

DROP POLICY IF EXISTS attendance_teacher_update ON public.attendance;
CREATE POLICY attendance_teacher_update ON public.attendance
  FOR UPDATE TO authenticated
  USING (
    (SELECT public.jwt_has_role('teacher'))
    AND class_id IN (SELECT public.teacher_class_ids())
    AND public.student_enrolled_in_class(class_id, student_id)
  )
  WITH CHECK (
    (SELECT public.jwt_has_role('teacher'))
    AND class_id IN (SELECT public.teacher_class_ids())
    AND public.student_enrolled_in_class(class_id, student_id)
    AND recorded_by = (SELECT auth.uid())
  );

NOTIFY pgrst, 'reload schema';

COMMIT;
