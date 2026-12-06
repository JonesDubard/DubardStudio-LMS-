-- Attendance tracking for teachers; school admins / students / parents can read.

BEGIN;

DO $$
BEGIN
  CREATE TYPE public.attendance_status AS ENUM ('present', 'absent', 'late');
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

CREATE TABLE IF NOT EXISTS public.attendance (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES public.tenants (id),
  class_id uuid NOT NULL,
  student_id uuid NOT NULL,
  date date NOT NULL,
  status public.attendance_status NOT NULL,
  recorded_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT attendance_class_student_date_key UNIQUE (class_id, student_id, date),
  CONSTRAINT attendance_id_tenant_id_key UNIQUE (id, tenant_id),
  CONSTRAINT attendance_class_tenant_fk
    FOREIGN KEY (class_id, tenant_id) REFERENCES public.classes (id, tenant_id) ON DELETE CASCADE,
  CONSTRAINT attendance_student_tenant_fk
    FOREIGN KEY (student_id, tenant_id) REFERENCES public.profiles (id, tenant_id) ON DELETE CASCADE,
  CONSTRAINT attendance_recorded_by_tenant_fk
    FOREIGN KEY (recorded_by, tenant_id) REFERENCES public.profiles (id, tenant_id) ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS attendance_tenant_class_date_idx
  ON public.attendance (tenant_id, class_id, date);
CREATE INDEX IF NOT EXISTS attendance_student_date_idx
  ON public.attendance (student_id, date);

-- Keep tenant_id / recorded_by aligned with the JWT on write.
CREATE OR REPLACE FUNCTION public.attendance_before_write()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  jwt_tenant uuid := (SELECT public.jwt_tenant_id());
  uid uuid := (SELECT auth.uid());
BEGIN
  IF jwt_tenant IS NULL THEN
    RAISE EXCEPTION 'attendance: missing tenant in session'
      USING ERRCODE = 'check_violation';
  END IF;

  IF TG_OP = 'INSERT' THEN
    NEW.tenant_id := jwt_tenant;
  ELSIF NEW.tenant_id IS DISTINCT FROM OLD.tenant_id THEN
    RAISE EXCEPTION 'attendance: tenant_id cannot change'
      USING ERRCODE = 'check_violation';
  END IF;

  IF uid IS NOT NULL THEN
    NEW.recorded_by := uid;
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.attendance_before_write() FROM PUBLIC;

DROP TRIGGER IF EXISTS attendance_before_write ON public.attendance;
CREATE TRIGGER attendance_before_write
  BEFORE INSERT OR UPDATE ON public.attendance
  FOR EACH ROW EXECUTE FUNCTION public.attendance_before_write();

DROP TRIGGER IF EXISTS attendance_student_role ON public.attendance;
CREATE TRIGGER attendance_student_role
  BEFORE INSERT OR UPDATE OF student_id, tenant_id ON public.attendance
  FOR EACH ROW EXECUTE FUNCTION public.check_member_role('student_id', 'student');

ALTER TABLE public.attendance ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS tenant_isolation ON public.attendance;
CREATE POLICY tenant_isolation ON public.attendance
  AS RESTRICTIVE FOR ALL TO authenticated
  USING (tenant_id = (SELECT public.jwt_tenant_id()));

DROP POLICY IF EXISTS attendance_admin_select ON public.attendance;
CREATE POLICY attendance_admin_select ON public.attendance
  FOR SELECT TO authenticated
  USING ((SELECT public.jwt_has_role('school_admin')));

DROP POLICY IF EXISTS attendance_teacher_select ON public.attendance;
CREATE POLICY attendance_teacher_select ON public.attendance
  FOR SELECT TO authenticated
  USING (
    (SELECT public.jwt_has_role('teacher'))
    AND class_id IN (SELECT public.teacher_class_ids())
  );

DROP POLICY IF EXISTS attendance_teacher_insert ON public.attendance;
CREATE POLICY attendance_teacher_insert ON public.attendance
  FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT public.jwt_has_role('teacher'))
    AND class_id IN (SELECT public.teacher_class_ids())
    AND student_id IN (SELECT public.teacher_student_ids())
    AND recorded_by = (SELECT auth.uid())
  );

DROP POLICY IF EXISTS attendance_teacher_update ON public.attendance;
CREATE POLICY attendance_teacher_update ON public.attendance
  FOR UPDATE TO authenticated
  USING (
    (SELECT public.jwt_has_role('teacher'))
    AND class_id IN (SELECT public.teacher_class_ids())
    AND student_id IN (SELECT public.teacher_student_ids())
  )
  WITH CHECK (
    (SELECT public.jwt_has_role('teacher'))
    AND class_id IN (SELECT public.teacher_class_ids())
    AND student_id IN (SELECT public.teacher_student_ids())
    AND recorded_by = (SELECT auth.uid())
  );

DROP POLICY IF EXISTS attendance_student_select ON public.attendance;
CREATE POLICY attendance_student_select ON public.attendance
  FOR SELECT TO authenticated
  USING (
    (SELECT public.jwt_has_role('student'))
    AND student_id = (SELECT auth.uid())
  );

DROP POLICY IF EXISTS attendance_parent_select ON public.attendance;
CREATE POLICY attendance_parent_select ON public.attendance
  FOR SELECT TO authenticated
  USING (
    (SELECT public.jwt_has_role('parent'))
    AND student_id IN (SELECT public.my_child_ids())
  );

REVOKE ALL ON TABLE public.attendance FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE ON TABLE public.attendance TO authenticated;

COMMIT;

NOTIFY pgrst, 'reload schema';
