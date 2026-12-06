-- Tests for 0022 (US-020a): colours, logo addresses, who may update what, the branding bucket,
-- get_branding. Run on a database with 0001-0022 applied. Inserts its own two schools and is
-- rolled back at the end.
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -v ON_ERROR_STOP=1 -f tests/rls/0022_branding_tests.sql
-- Each check prints "ok - ..."; the first failure stops the script with "FAIL - ...".

\pset tuples_only on
\pset format unaligned

BEGIN;

CREATE SCHEMA rls_test;

CREATE FUNCTION rls_test.is(label text, got text, want text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  IF got IS DISTINCT FROM want THEN
    RAISE EXCEPTION 'FAIL - % (got %, want %)', label, got, want;
  END IF;
  RAISE NOTICE 'ok - %', label;
END $$;

-- Runs a statement and checks how many rows it touched (RLS hides rows silently).
CREATE FUNCTION rls_test.rows(label text, stmt text, want bigint) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE n bigint;
BEGIN
  EXECUTE stmt;
  GET DIAGNOSTICS n = ROW_COUNT;
  IF n IS DISTINCT FROM want THEN
    RAISE EXCEPTION 'FAIL - % (got %, want %)', label, n, want;
  END IF;
  RAISE NOTICE 'ok - %', label;
END $$;

-- The statement must fail, and its error must contain want_text.
CREATE FUNCTION rls_test.refused(label text, stmt text, want_text text DEFAULT '') RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE stmt;
  EXCEPTION WHEN OTHERS THEN
    IF position(want_text IN SQLERRM) = 0 THEN
      RAISE EXCEPTION 'FAIL - % (refused, but with "%", expected "%")', label, SQLERRM, want_text;
    END IF;
    RAISE NOTICE 'ok - % (refused: %)', label, SQLERRM;
    RETURN;
  END;
  RAISE EXCEPTION 'FAIL - % (was allowed)', label;
END $$;

-- Sign in as a user: claims come from the real login hook.
CREATE FUNCTION rls_test.login(uid uuid) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  PERFORM set_config('request.jwt.claims',
    (public.custom_access_token_hook(jsonb_build_object(
      'user_id', uid, 'claims', jsonb_build_object('sub', uid, 'role', 'authenticated')
    )) -> 'claims')::text, true);
END $$;

GRANT USAGE ON SCHEMA rls_test TO authenticated, anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO authenticated, anon;

-- ---------------------------------------------------------------------------
-- Data: school A (admin aA, teacher tA) and school B (admin aB)
-- ---------------------------------------------------------------------------

INSERT INTO public.tenants (id, name, subdomain, primary_color, secondary_color) VALUES
  ('a0000000-0000-4000-8000-000000000a0a', 'School A 0022', 'school-a-0022', '#1F3A5F', '#F2A900'),
  ('b0000000-0000-4000-8000-000000000b0b', 'School B 0022', 'school-b-0022', '#1F3A5F', '#F2A900');

INSERT INTO auth.users (id, email) VALUES
  ('a1000000-0000-4000-8000-000000000001', 'aa-0022@test'),
  ('a2000000-0000-4000-8000-000000000001', 'ta-0022@test'),
  ('b1000000-0000-4000-8000-000000000001', 'ab-0022@test');

INSERT INTO public.profiles (id, tenant_id, full_name, email) VALUES
  ('a1000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000a0a', 'aA', 'aa-0022@test'),
  ('a2000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000a0a', 'tA', 'ta-0022@test'),
  ('b1000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000b0b', 'aB', 'ab-0022@test');

INSERT INTO public.memberships (tenant_id, profile_id, role) VALUES
  ('a0000000-0000-4000-8000-000000000a0a', 'a1000000-0000-4000-8000-000000000001', 'school_admin'),
  ('a0000000-0000-4000-8000-000000000a0a', 'a2000000-0000-4000-8000-000000000001', 'teacher'),
  ('b0000000-0000-4000-8000-000000000b0b', 'b1000000-0000-4000-8000-000000000001', 'school_admin');

-- ---------------------------------------------------------------------------
-- 1. The branding bucket (US-020a.1)
-- ---------------------------------------------------------------------------

SELECT rls_test.is('branding bucket: 2 MB limit and public',
  (SELECT file_size_limit || '/' || public FROM storage.buckets WHERE id = 'branding'), '2097152/true');
SELECT rls_test.is('branding bucket: PNG, JPG and WebP only (no SVG)',
  (SELECT array_to_string(ARRAY(SELECT unnest(allowed_mime_types) ORDER BY 1), ',') FROM storage.buckets WHERE id = 'branding'),
  'image/jpeg,image/png,image/webp');

-- ---------------------------------------------------------------------------
-- 2. The database refuses bad values for everyone, the owner included
-- ---------------------------------------------------------------------------

SELECT rls_test.refused('a colour without the # is refused',
  $$UPDATE public.tenants SET primary_color = '1F3A5F' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 'tenants_primary_color_hex');
SELECT rls_test.refused('a colour that is a name is refused',
  $$UPDATE public.tenants SET primary_color = 'red' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 'tenants_primary_color_hex');
SELECT rls_test.refused('a short colour is refused',
  $$UPDATE public.tenants SET secondary_color = '#12345' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 'tenants_secondary_color_hex');
SELECT rls_test.refused('a colour that is not hex is refused',
  $$UPDATE public.tenants SET secondary_color = '#GGGGGG' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 'tenants_secondary_color_hex');
SELECT rls_test.refused('a colour with 8 digits is refused',
  $$UPDATE public.tenants SET secondary_color = '#1F3A5FFF' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 'tenants_secondary_color_hex');
SELECT rls_test.rows('lowercase hex is accepted',
  $$UPDATE public.tenants SET primary_color = '#aabbcc' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 1);
SELECT rls_test.rows('no colour at all (NULL) is accepted',
  $$UPDATE public.tenants SET secondary_color = NULL WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 1);
SELECT rls_test.rows('(put the colours back)',
  $$UPDATE public.tenants SET primary_color = '#1F3A5F', secondary_color = '#F2A900' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 1);

SELECT rls_test.refused('a logo address outside the school''s folder is refused, even for the owner',
  $$UPDATE public.tenants SET logo_url = 'https://evil.example/logo.png' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 'tenants_logo_url_own_folder');
SELECT rls_test.refused('transform settings must be a JSON object',
  $$UPDATE public.tenants SET logo_transforms = '[]'::jsonb WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 'tenants_logo_transforms_object');

-- ---------------------------------------------------------------------------
-- 3. School Admin A: colours and logo columns yes, nothing else on the record
-- ---------------------------------------------------------------------------

SELECT rls_test.login('a1000000-0000-4000-8000-000000000001');
SET LOCAL ROLE authenticated;

SELECT rls_test.rows('admin A saves valid colours on own school',
  $$UPDATE public.tenants SET primary_color = '#112233', secondary_color = '#AABBCC' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 1);
SELECT rls_test.refused('admin A cannot save an invalid colour',
  $$UPDATE public.tenants SET primary_color = 'blue' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 'tenants_primary_color_hex');

SELECT rls_test.rows('admin A saves the logo and its three versions (own folder)',
  $$UPDATE public.tenants SET
      logo_url = 'https://example.test/storage/v1/object/public/branding/a0000000-0000-4000-8000-000000000a0a/logos/c0000000-0000-4000-8000-000000000001/logo.png',
      header_logo_url = 'https://example.test/storage/v1/render/image/public/branding/a0000000-0000-4000-8000-000000000a0a/logos/c0000000-0000-4000-8000-000000000001/logo.png?height=128&resize=contain',
      favicon_url = 'https://example.test/storage/v1/render/image/public/branding/a0000000-0000-4000-8000-000000000a0a/logos/c0000000-0000-4000-8000-000000000001/logo.png?width=32&height=32&resize=cover',
      favicon_180_url = 'https://example.test/storage/v1/render/image/public/branding/a0000000-0000-4000-8000-000000000a0a/logos/c0000000-0000-4000-8000-000000000001/logo.png?width=180&height=180&resize=cover',
      logo_transforms = '{"header":{"height":128,"resize":"contain"},"favicon_32":{"width":32,"height":32,"resize":"cover"},"favicon_180":{"width":180,"height":180,"resize":"cover"}}'::jsonb
    WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 1);

SELECT rls_test.refused('admin A cannot save a logo address on another website',
  $$UPDATE public.tenants SET logo_url = 'https://evil.example/logo.png' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 'tenants_logo_url_own_folder');
SELECT rls_test.refused('admin A cannot point the logo at school B''s folder',
  $$UPDATE public.tenants SET logo_url = 'https://example.test/storage/v1/object/public/branding/b0000000-0000-4000-8000-000000000b0b/logos/c0000000-0000-4000-8000-000000000009/logo.png'
    WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 'tenants_logo_url_own_folder');
SELECT rls_test.refused('admin A cannot save a header logo address on another website',
  $$UPDATE public.tenants SET header_logo_url = 'https://evil.example/h.png' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 'tenants_header_logo_url_own_folder');
SELECT rls_test.refused('admin A cannot save a favicon address on another website',
  $$UPDATE public.tenants SET favicon_url = 'https://evil.example/f.png' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 'tenants_favicon_url_own_folder');
SELECT rls_test.refused('admin A cannot save a 180 favicon address on another website',
  $$UPDATE public.tenants SET favicon_180_url = 'https://evil.example/f180.png' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 'tenants_favicon_180_url_own_folder');

SELECT rls_test.rows('admin A cannot change school B (colours)',
  $$UPDATE public.tenants SET primary_color = '#000000' WHERE id = 'b0000000-0000-4000-8000-000000000b0b'$$, 0);
SELECT rls_test.rows('admin A cannot change school B (logo)',
  $$UPDATE public.tenants SET logo_url = NULL WHERE id = 'b0000000-0000-4000-8000-000000000b0b'$$, 0);

SELECT rls_test.refused('admin A cannot rename the school',
  $$UPDATE public.tenants SET name = 'Hacked' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 'permission denied');
SELECT rls_test.refused('admin A cannot change the subdomain',
  $$UPDATE public.tenants SET subdomain = 'hacked-0022' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 'permission denied');
SELECT rls_test.refused('admin A cannot change the subscription status',
  $$UPDATE public.tenants SET subscription_status = 'active' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 'permission denied');
SELECT rls_test.refused('admin A cannot change the onboarding status',
  $$UPDATE public.tenants SET onboarding_status = 'complete' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 'permission denied');
SELECT rls_test.refused('admin A cannot change the contact details',
  $$UPDATE public.tenants SET contact_email = 'x@example.test' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 'permission denied');

-- Storage: the branding bucket takes writes only into the admin's own school folder, under logos/
SELECT rls_test.rows('admin A can upload into school A''s logos folder',
  $$INSERT INTO storage.objects (bucket_id, name) VALUES ('branding', 'a0000000-0000-4000-8000-000000000a0a/logos/c0000000-0000-4000-8000-000000000001/logo.png')$$, 1);
SELECT rls_test.refused('admin A cannot upload into school B''s folder',
  $$INSERT INTO storage.objects (bucket_id, name) VALUES ('branding', 'b0000000-0000-4000-8000-000000000b0b/logos/c0000000-0000-4000-8000-000000000002/logo.png')$$, 'row-level security');
SELECT rls_test.refused('admin A cannot upload outside the logos folder',
  $$INSERT INTO storage.objects (bucket_id, name) VALUES ('branding', 'a0000000-0000-4000-8000-000000000a0a/other/c0000000-0000-4000-8000-000000000003/logo.png')$$, 'row-level security');
RESET ROLE;

-- ---------------------------------------------------------------------------
-- 4. Teacher A and School Admin B can change nothing of school A
-- ---------------------------------------------------------------------------

SELECT rls_test.login('a2000000-0000-4000-8000-000000000001');
SET LOCAL ROLE authenticated;
SELECT rls_test.rows('a teacher changes nothing: colours',
  $$UPDATE public.tenants SET primary_color = '#000000' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 0);
SELECT rls_test.rows('a teacher changes nothing: logo',
  $$UPDATE public.tenants SET logo_url = NULL WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 0);
SELECT rls_test.refused('a teacher cannot upload a logo',
  $$INSERT INTO storage.objects (bucket_id, name) VALUES ('branding', 'a0000000-0000-4000-8000-000000000a0a/logos/c0000000-0000-4000-8000-000000000004/logo.png')$$, 'row-level security');
RESET ROLE;

SELECT rls_test.login('b1000000-0000-4000-8000-000000000001');
SET LOCAL ROLE authenticated;
SELECT rls_test.rows('another school''s admin changes nothing of school A: colours',
  $$UPDATE public.tenants SET primary_color = '#000000' WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 0);
SELECT rls_test.rows('another school''s admin changes nothing of school A: logo',
  $$UPDATE public.tenants SET logo_url = NULL WHERE id = 'a0000000-0000-4000-8000-000000000a0a'$$, 0);
SELECT rls_test.refused('another school''s admin cannot upload into school A''s folder',
  $$INSERT INTO storage.objects (bucket_id, name) VALUES ('branding', 'a0000000-0000-4000-8000-000000000a0a/logos/c0000000-0000-4000-8000-000000000005/logo.png')$$, 'row-level security');
RESET ROLE;

SELECT rls_test.is('school A''s colours and logo are what admin A saved',
  (SELECT primary_color || '/' || secondary_color || '/' || (logo_url IS NOT NULL)::text FROM public.tenants WHERE id = 'a0000000-0000-4000-8000-000000000a0a'),
  '#112233/#AABBCC/true');

-- ---------------------------------------------------------------------------
-- 5. get_branding returns the new values straight away, to anyone (US-020a.6)
-- ---------------------------------------------------------------------------

SET LOCAL ROLE anon;
SELECT rls_test.is('get_branding (no sign-in): name and colours',
  (SELECT name || '/' || primary_color || '/' || secondary_color FROM public.get_branding('school-a-0022')),
  'School A 0022/#112233/#AABBCC');
SELECT rls_test.is('get_branding (no sign-in): all four logo addresses',
  (SELECT (logo_url LIKE '%/object/public/branding/a0000000-0000-4000-8000-000000000a0a/logos/%')::text
          || '/' || (header_logo_url LIKE '%height=128%')::text
          || '/' || (favicon_url LIKE '%width=32&height=32%')::text
          || '/' || (favicon_180_url LIKE '%width=180&height=180%')::text
   FROM public.get_branding('school-a-0022')),
  'true/true/true/true');
SELECT rls_test.is('get_branding: school B has no logo and is not mixed up with school A',
  (SELECT (logo_url IS NULL)::text || '/' || name FROM public.get_branding('school-b-0022')),
  'true/School B 0022');
RESET ROLE;

\echo 'All 0022 tests passed. Rolling back.'
ROLLBACK;