-- 0051: record when a student opens a published lesson, so parents can see
-- lesson activity for linked children.
-- Needs 0008 (enrollments, parent_children, student_course_ids) and 0047 (my_child_ids).
-- Safe to re-run.

BEGIN;

DO $$
DECLARE
  missing text[] := '{}';
BEGIN
  IF to_regclass('public.lessons') IS NULL THEN missing := missing || '0003 (lessons)'::text; END IF;
  IF to_regprocedure('public.student_course_ids()') IS NULL THEN
    missing := missing || '0008 (student_course_ids)'::text;
  END IF;
  IF to_regprocedure('public.my_child_ids()') IS NULL THEN
    missing := missing || '0047 (my_child_ids)'::text;
  END IF;
  IF array_length(missing, 1) > 0 THEN
    RAISE EXCEPTION '0051 needs these applied first: %', array_to_string(missing, ', ');
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.lesson_views (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES public.tenants (id),
  student_id uuid NOT NULL,
  lesson_id uuid NOT NULL,
  viewed_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT lesson_views_student_lesson_key UNIQUE (student_id, lesson_id),
  CONSTRAINT lesson_views_id_tenant_id_key UNIQUE (id, tenant_id),
  CONSTRAINT lesson_views_student_tenant_fk
    FOREIGN KEY (student_id, tenant_id) REFERENCES public.profiles (id, tenant_id) ON DELETE CASCADE,
  CONSTRAINT lesson_views_lesson_tenant_fk
    FOREIGN KEY (lesson_id, tenant_id) REFERENCES public.lessons (id, tenant_id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS lesson_views_student_viewed_idx
  ON public.lesson_views (student_id, viewed_at DESC);
CREATE INDEX IF NOT EXISTS lesson_views_tenant_student_idx
  ON public.lesson_views (tenant_id, student_id, viewed_at DESC);

CREATE OR REPLACE FUNCTION public.lesson_views_before_write()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  jwt_tenant uuid := (SELECT public.jwt_tenant_id());
  uid uuid := (SELECT auth.uid());
BEGIN
  IF jwt_tenant IS NULL OR uid IS NULL THEN
    RAISE EXCEPTION 'lesson_views: missing session'
      USING ERRCODE = 'check_violation';
  END IF;
  NEW.tenant_id := jwt_tenant;
  NEW.student_id := uid;
  NEW.viewed_at := now();
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.lesson_views_before_write() FROM PUBLIC;

DROP TRIGGER IF EXISTS lesson_views_before_write ON public.lesson_views;
CREATE TRIGGER lesson_views_before_write
  BEFORE INSERT OR UPDATE ON public.lesson_views
  FOR EACH ROW EXECUTE FUNCTION public.lesson_views_before_write();

ALTER TABLE public.lesson_views ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS tenant_isolation ON public.lesson_views;
CREATE POLICY tenant_isolation ON public.lesson_views
  AS RESTRICTIVE FOR ALL TO authenticated
  USING (tenant_id = (SELECT public.jwt_tenant_id()));

DROP POLICY IF EXISTS lesson_views_student_select ON public.lesson_views;
CREATE POLICY lesson_views_student_select ON public.lesson_views
  FOR SELECT TO authenticated
  USING (
    (SELECT public.jwt_has_role('student'))
    AND student_id = (SELECT auth.uid())
  );

DROP POLICY IF EXISTS lesson_views_student_insert ON public.lesson_views;
CREATE POLICY lesson_views_student_insert ON public.lesson_views
  FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT public.jwt_has_role('student'))
    AND student_id = (SELECT auth.uid())
    AND EXISTS (
      SELECT 1
      FROM public.lessons l
      WHERE l.id = lesson_id
        AND l.tenant_id = (SELECT public.jwt_tenant_id())
        AND l.status = 'published'
        AND l.course_id IN (SELECT public.student_course_ids())
    )
  );

DROP POLICY IF EXISTS lesson_views_student_update ON public.lesson_views;
CREATE POLICY lesson_views_student_update ON public.lesson_views
  FOR UPDATE TO authenticated
  USING (
    (SELECT public.jwt_has_role('student'))
    AND student_id = (SELECT auth.uid())
  )
  WITH CHECK (
    (SELECT public.jwt_has_role('student'))
    AND student_id = (SELECT auth.uid())
  );

DROP POLICY IF EXISTS lesson_views_parent_select ON public.lesson_views;
CREATE POLICY lesson_views_parent_select ON public.lesson_views
  FOR SELECT TO authenticated
  USING (
    (SELECT public.jwt_has_role('parent'))
    AND student_id IN (SELECT public.my_child_ids())
  );

DROP POLICY IF EXISTS lesson_views_admin_select ON public.lesson_views;
CREATE POLICY lesson_views_admin_select ON public.lesson_views
  FOR SELECT TO authenticated
  USING ((SELECT public.jwt_has_role('school_admin')));

REVOKE ALL ON TABLE public.lesson_views FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE ON TABLE public.lesson_views TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
