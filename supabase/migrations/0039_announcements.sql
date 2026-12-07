-- 0039: school notice board (announcements)
-- Tenant-scoped announcements with role-targeted audience.
-- SELECT: any authenticated member of the tenant (audience filtered in app).
-- INSERT/UPDATE/DELETE: school_admin or teacher.

BEGIN;

CREATE TABLE IF NOT EXISTS public.announcements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES public.tenants (id),
  title text NOT NULL,
  content text NOT NULL,
  author_id uuid NOT NULL REFERENCES public.profiles (id),
  audience text NOT NULL DEFAULT 'all'
    CHECK (audience IN ('all', 'teachers', 'students', 'parents')),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS announcements_tenant_created_idx
  ON public.announcements (tenant_id, created_at DESC);

ALTER TABLE public.announcements ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS tenant_isolation ON public.announcements;
CREATE POLICY tenant_isolation ON public.announcements
  AS RESTRICTIVE FOR ALL TO authenticated
  USING (tenant_id = (SELECT public.jwt_tenant_id()));

DROP POLICY IF EXISTS announcements_select ON public.announcements;
CREATE POLICY announcements_select ON public.announcements
  FOR SELECT TO authenticated
  USING (true);

DROP POLICY IF EXISTS announcements_admin_teacher_insert ON public.announcements;
CREATE POLICY announcements_admin_teacher_insert ON public.announcements
  FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT public.jwt_has_role('school_admin'))
    OR (SELECT public.jwt_has_role('teacher'))
  );

DROP POLICY IF EXISTS announcements_admin_teacher_update ON public.announcements;
CREATE POLICY announcements_admin_teacher_update ON public.announcements
  FOR UPDATE TO authenticated
  USING (
    (SELECT public.jwt_has_role('school_admin'))
    OR (SELECT public.jwt_has_role('teacher'))
  )
  WITH CHECK (
    (SELECT public.jwt_has_role('school_admin'))
    OR (SELECT public.jwt_has_role('teacher'))
  );

DROP POLICY IF EXISTS announcements_admin_teacher_delete ON public.announcements;
CREATE POLICY announcements_admin_teacher_delete ON public.announcements
  FOR DELETE TO authenticated
  USING (
    (SELECT public.jwt_has_role('school_admin'))
    OR (SELECT public.jwt_has_role('teacher'))
  );

REVOKE ALL ON TABLE public.announcements FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.announcements TO authenticated;

COMMIT;

NOTIFY pgrst, 'reload schema';
