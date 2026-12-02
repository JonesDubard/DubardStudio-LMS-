-- Restore tenant-scoped teacher file insert and simple storage upload.
-- 0023 keyed INSERT on a lessons EXISTS subquery (subject to lessons RLS),
-- which blocked legitimate teacher uploads after storage succeeded.

BEGIN;

DROP POLICY IF EXISTS files_teacher_insert ON public.files;
CREATE POLICY files_teacher_insert ON public.files
  FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT public.jwt_has_role('teacher'))
    AND tenant_id = (SELECT public.jwt_tenant_id())
    AND uploaded_by = (SELECT auth.uid())
    AND storage_path LIKE ((SELECT public.jwt_tenant_id())::text || '/%')
    AND storage_path NOT LIKE ((SELECT public.jwt_tenant_id())::text || '/submissions/%')
  );

DROP POLICY IF EXISTS tenant_files_upload ON storage.objects;
CREATE POLICY tenant_files_upload ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'tenant-files'
    AND (storage.foldername(name))[1] = (SELECT public.jwt_tenant_id())::text
    AND (
      (SELECT public.jwt_has_role('school_admin'))
      OR (SELECT public.jwt_has_role('teacher'))
    )
  );

COMMIT;

NOTIFY pgrst, 'reload schema';
