-- Public branding logos (resized WebP). Free-tier safe: no Image Transformations.

BEGIN;

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'public-branding',
  'public-branding',
  true,
  10485760, -- 10 MB
  ARRAY['image/webp']
)
ON CONFLICT (id) DO UPDATE SET
  public = true,
  file_size_limit = EXCLUDED.file_size_limit,
  allowed_mime_types = EXCLUDED.allowed_mime_types;

-- Public read for school logos (emails, login, PWA icons).
DROP POLICY IF EXISTS public_branding_read ON storage.objects;
CREATE POLICY public_branding_read ON storage.objects
  FOR SELECT
  TO public
  USING (bucket_id = 'public-branding');

-- School admins upload into their own tenant folder only.
DROP POLICY IF EXISTS public_branding_insert ON storage.objects;
CREATE POLICY public_branding_insert ON storage.objects
  FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'public-branding'
    AND (storage.foldername(name))[1] = (SELECT public.jwt_tenant_id())::text
    AND (SELECT public.jwt_has_role('school_admin'))
  );

DROP POLICY IF EXISTS public_branding_update ON storage.objects;
CREATE POLICY public_branding_update ON storage.objects
  FOR UPDATE
  TO authenticated
  USING (
    bucket_id = 'public-branding'
    AND (storage.foldername(name))[1] = (SELECT public.jwt_tenant_id())::text
    AND (SELECT public.jwt_has_role('school_admin'))
  )
  WITH CHECK (
    bucket_id = 'public-branding'
    AND (storage.foldername(name))[1] = (SELECT public.jwt_tenant_id())::text
    AND (SELECT public.jwt_has_role('school_admin'))
  );

DROP POLICY IF EXISTS public_branding_delete ON storage.objects;
CREATE POLICY public_branding_delete ON storage.objects
  FOR DELETE
  TO authenticated
  USING (
    bucket_id = 'public-branding'
    AND (storage.foldername(name))[1] = (SELECT public.jwt_tenant_id())::text
    AND (SELECT public.jwt_has_role('school_admin'))
  );

COMMIT;

NOTIFY pgrst, 'reload schema';
