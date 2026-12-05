BEGIN;

DROP POLICY IF EXISTS files_teacher_insert ON public.files;
CREATE POLICY files_teacher_insert ON public.files
  FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT public.jwt_has_role('teacher'))
    AND files.tenant_id = (SELECT public.jwt_tenant_id())
    AND uploaded_by = (SELECT auth.uid())
    AND EXISTS (
      SELECT 1
      FROM public.lessons l
      WHERE l.id::text = split_part(files.storage_path, '/', 2)
        AND l.tenant_id = files.tenant_id
        AND (
          l.created_by = (SELECT auth.uid())
          OR l.course_id IN (SELECT public.teacher_course_ids())
        )
    )
  );

DROP POLICY IF EXISTS tenant_files_upload ON storage.objects;
CREATE POLICY tenant_files_upload ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'tenant-files'
    AND (storage.foldername(name))[1] = (SELECT public.jwt_tenant_id())::text
    AND (
      (SELECT public.jwt_has_role('school_admin'))
      OR (
        (SELECT public.jwt_has_role('teacher'))
        AND EXISTS (
          SELECT 1
          FROM public.lessons l
          WHERE l.id::text = (storage.foldername(name))[2]
            AND l.tenant_id = (SELECT public.jwt_tenant_id())
            AND (
              l.created_by = (SELECT auth.uid())
              OR l.course_id IN (SELECT public.teacher_course_ids())
            )
        )
      )
    )
  );

COMMIT;

NOTIFY pgrst, 'reload schema';
