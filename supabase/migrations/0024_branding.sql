-- 0022: school branding (US-020a).
--   1. branding bucket     public, PNG / JPG / WebP only, 2 MB max (no SVG: it can carry scripts)
--   2. storage policies    only a School Admin writes, and only into their own school's folder
--   3. tenants columns     favicon_180_url and logo_transforms (the transform settings)
--   4. colour checks       primary_color and secondary_color must be #RRGGBB
--   5. logo address checks every logo address must point into the school's OWN branding folder
--   6. who may update      a School Admin changes the colours and the logo columns of their own
--                          school, and nothing else on the record
--   7. get_branding()      also returns favicon_180_url
--
-- Rename this file to the next free number if 0022 is taken.
-- Needs 0005, 0007 and 0010 applied first. Safe to re-run.
--
-- The bucket is public on purpose: the logo is shown on the login page before anyone signs
-- in, and its address is stored on the school's record, so a short-lived signed link cannot
-- be used. Logos are not secret. Everything else stays in the private tenant-files bucket.
-- The header and favicon versions are Supabase image transformations of the stored logo
-- (needs the Pro plan on the hosted project; switch it on locally in config.toml).
--
-- Why the address checks: the Edge Function that saves a logo acts as the signed-in admin
-- (the repo rule is that only _shared/client.ts may use the service role). So the database
-- itself makes sure an admin can only save addresses inside their own school's folder.

BEGIN;

-- ---------------------------------------------------------------------------
-- 0. Preflight
-- ---------------------------------------------------------------------------

DO $$
DECLARE
  missing text[] := '{}';
  bad text;
BEGIN
  IF to_regprocedure('public.jwt_has_role(text)') IS NULL THEN missing := missing || '0005 (jwt_has_role)'::text; END IF;
  IF to_regclass('public.files') IS NULL THEN missing := missing || '0007 (files)'::text; END IF;
  IF to_regprocedure('public.get_branding(text)') IS NULL THEN missing := missing || '0010 (get_branding)'::text; END IF;
  IF array_length(missing, 1) > 0 THEN
    RAISE EXCEPTION '0022 needs these applied first: %', array_to_string(missing, ', ');
  END IF;

  SELECT string_agg(t.subdomain, ', ') INTO bad
  FROM public.tenants t
  WHERE (t.primary_color IS NOT NULL AND t.primary_color !~ '^#[0-9A-Fa-f]{6}$')
     OR (t.secondary_color IS NOT NULL AND t.secondary_color !~ '^#[0-9A-Fa-f]{6}$');
  IF bad IS NOT NULL THEN
    RAISE EXCEPTION '0022: these schools have colours that are not #RRGGBB. Fix them first: %', bad;
  END IF;

  SELECT string_agg(t.subdomain, ', ') INTO bad
  FROM public.tenants t
  WHERE (t.logo_url IS NOT NULL
         AND position('/storage/v1/object/public/branding/' || t.id::text || '/logos/' IN t.logo_url) = 0)
     OR (t.header_logo_url IS NOT NULL
         AND position('/storage/v1/render/image/public/branding/' || t.id::text || '/logos/' IN t.header_logo_url) = 0)
     OR (t.favicon_url IS NOT NULL
         AND position('/storage/v1/render/image/public/branding/' || t.id::text || '/logos/' IN t.favicon_url) = 0);
  IF bad IS NOT NULL THEN
    RAISE EXCEPTION '0022: these schools have logo addresses outside their own branding folder. Clear or fix them first: %', bad;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 1. The branding bucket (US-020a.1)
-- ---------------------------------------------------------------------------

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'branding', 'branding', true, 2097152,  -- 2 MB
  ARRAY['image/png', 'image/jpeg', 'image/webp']
)
ON CONFLICT (id) DO UPDATE SET
  public = true,
  file_size_limit = EXCLUDED.file_size_limit,
  allowed_mime_types = EXCLUDED.allowed_mime_types;

-- ---------------------------------------------------------------------------
-- 2. Storage policies: path is {tenant_id}/logos/{id}/{file}
--    Reading goes through the public bucket, so the login page needs no read policy.
--    The admin read policy only lets the upload helper clean up after itself.
--    No UPDATE policy: a logo is never overwritten in place; upload a new one.
-- ---------------------------------------------------------------------------

DROP POLICY IF EXISTS branding_admin_read ON storage.objects;
CREATE POLICY branding_admin_read ON storage.objects
  FOR SELECT TO authenticated
  USING (
    bucket_id = 'branding'
    AND (SELECT public.jwt_has_role('school_admin'))
    AND (storage.foldername(name))[1] = (SELECT public.jwt_tenant_id())::text
  );

DROP POLICY IF EXISTS branding_admin_upload ON storage.objects;
CREATE POLICY branding_admin_upload ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'branding'
    AND (SELECT public.jwt_has_role('school_admin'))
    AND (storage.foldername(name))[1] = (SELECT public.jwt_tenant_id())::text
    AND (storage.foldername(name))[2] = 'logos'
  );

DROP POLICY IF EXISTS branding_admin_delete ON storage.objects;
CREATE POLICY branding_admin_delete ON storage.objects
  FOR DELETE TO authenticated
  USING (
    bucket_id = 'branding'
    AND (SELECT public.jwt_has_role('school_admin'))
    AND (storage.foldername(name))[1] = (SELECT public.jwt_tenant_id())::text
    AND (storage.foldername(name))[2] = 'logos'
  );

-- ---------------------------------------------------------------------------
-- 3. Columns for the logo versions (US-020a.3)
--    logo_url         the stored logo (exists)
--    header_logo_url  header version, at most 128 px high (exists)
--    favicon_url      favicon version, 32x32 (exists)
--    favicon_180_url  favicon version, 180x180 (new)
--    logo_transforms  the transform settings the versions were made with (new)
-- ---------------------------------------------------------------------------

ALTER TABLE public.tenants
  ADD COLUMN IF NOT EXISTS favicon_180_url text,
  ADD COLUMN IF NOT EXISTS logo_transforms jsonb;

DO $$
BEGIN
  ALTER TABLE public.tenants
    ADD CONSTRAINT tenants_logo_transforms_object
    CHECK (logo_transforms IS NULL OR jsonb_typeof(logo_transforms) = 'object');
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

-- ---------------------------------------------------------------------------
-- 4. Colours must be #RRGGBB (US-020a.4). Empty (NULL) is allowed: the app falls back to its theme.
-- ---------------------------------------------------------------------------

DO $$
BEGIN
  ALTER TABLE public.tenants
    ADD CONSTRAINT tenants_primary_color_hex
    CHECK (primary_color IS NULL OR primary_color ~ '^#[0-9A-Fa-f]{6}$');
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

DO $$
BEGIN
  ALTER TABLE public.tenants
    ADD CONSTRAINT tenants_secondary_color_hex
    CHECK (secondary_color IS NULL OR secondary_color ~ '^#[0-9A-Fa-f]{6}$');
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

-- ---------------------------------------------------------------------------
-- 5. Logo addresses must point into the school's own branding folder (US-020a.5)
--    The stored logo is a public object address; the three versions are image-transformation
--    addresses of that same object. Both contain {school id}/logos/ after the bucket name.
-- ---------------------------------------------------------------------------

DO $$
BEGIN
  ALTER TABLE public.tenants
    ADD CONSTRAINT tenants_logo_url_own_folder
    CHECK (logo_url IS NULL
           OR position('/storage/v1/object/public/branding/' || id::text || '/logos/' IN logo_url) > 0);
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

DO $$
BEGIN
  ALTER TABLE public.tenants
    ADD CONSTRAINT tenants_header_logo_url_own_folder
    CHECK (header_logo_url IS NULL
           OR position('/storage/v1/render/image/public/branding/' || id::text || '/logos/' IN header_logo_url) > 0);
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

DO $$
BEGIN
  ALTER TABLE public.tenants
    ADD CONSTRAINT tenants_favicon_url_own_folder
    CHECK (favicon_url IS NULL
           OR position('/storage/v1/render/image/public/branding/' || id::text || '/logos/' IN favicon_url) > 0);
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

DO $$
BEGIN
  ALTER TABLE public.tenants
    ADD CONSTRAINT tenants_favicon_180_url_own_folder
    CHECK (favicon_180_url IS NULL
           OR position('/storage/v1/render/image/public/branding/' || id::text || '/logos/' IN favicon_180_url) > 0);
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

-- ---------------------------------------------------------------------------
-- 6. Who may update what (US-020a.5)
--    Row rule (0005, unchanged): only a School Admin, and only their own school's row.
--    Column rule (here): the branding columns only. Name, subdomain, status, plan and the
--    rest stay with the Platform Admin.
-- ---------------------------------------------------------------------------

GRANT UPDATE (
  primary_color, secondary_color,
  logo_url, header_logo_url, favicon_url, favicon_180_url, logo_transforms
) ON TABLE public.tenants TO authenticated;

-- ---------------------------------------------------------------------------
-- 7. get_branding(): the return type gets one more column, so the function is replaced.
-- ---------------------------------------------------------------------------

DROP FUNCTION IF EXISTS public.get_branding(text);

CREATE FUNCTION public.get_branding(p_subdomain text)
RETURNS TABLE (
  tenant_id uuid,
  name text,
  primary_color text,
  secondary_color text,
  logo_url text,
  header_logo_url text,
  favicon_url text,
  favicon_180_url text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT t.id, t.name, t.primary_color, t.secondary_color, t.logo_url, t.header_logo_url,
         t.favicon_url, t.favicon_180_url
  FROM public.tenants t
  WHERE t.subdomain = lower(btrim(p_subdomain))
$$;

REVOKE ALL ON FUNCTION public.get_branding(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_branding(text) TO anon, authenticated, service_role;

NOTIFY pgrst, 'reload schema';

COMMIT;