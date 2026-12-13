-- NF-04b.1: file storage is isolated between schools.
-- Run on a database with all migrations applied; rolled back at the end.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f tests/rls/isolation/storage_tests.sql
--
-- School A has files in every kind of folder: lesson files, a student's submission, a profile photo and a
-- logo. Users of school B, in every role, try to list, download (read), upload into, overwrite and delete
-- them, in the private bucket (tenant-files) and in the public logo bucket (public-branding).
-- Everything must fail. Controls prove the same users can still use their own school's folder.
-- (Logos in public-branding are public by design, so reading them is allowed; changing them is not.)
-- Each check prints "ok - ..."; the first failure stops the script with "FAIL - ...".
\pset tuples_only on
\pset format unaligned
BEGIN;

CREATE SCHEMA rls_test;
CREATE FUNCTION rls_test.is(label text, got text, want text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF got IS DISTINCT FROM want THEN RAISE EXCEPTION 'FAIL - % (got %, want %)', label, got, want; END IF;
  RAISE NOTICE 'ok - %', label;
END $$;
CREATE FUNCTION rls_test.refused(label text, stmt text, want_text text DEFAULT '') RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN EXECUTE stmt;
  EXCEPTION WHEN OTHERS THEN
    IF position(want_text IN SQLERRM) = 0 THEN
      RAISE EXCEPTION 'FAIL - % (refused, but with "%", expected "%")', label, SQLERRM, want_text;
    END IF;
    RAISE NOTICE 'ok - % (refused: %)', label, SQLERRM; RETURN;
  END;
  RAISE EXCEPTION 'FAIL - % (was allowed)', label;
END $$;
CREATE FUNCTION rls_test.claims(uid uuid, tenant uuid, roles text) RETURNS text LANGUAGE sql AS $$
  SELECT jsonb_strip_nulls(jsonb_build_object('sub', uid, 'role', 'authenticated', 'tenant_id', tenant,
                                              'app_roles', roles::jsonb))::text
$$;
CREATE FUNCTION rls_test.put(tbl text, vals jsonb) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE
  c record;
  v jsonb := '{}';
  k text;
  cols text;
  new_id uuid;
BEGIN
  FOR k IN SELECT jsonb_object_keys(vals) LOOP
    IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = tbl AND column_name = k) THEN
      v := v || jsonb_build_object(k, vals -> k);
    END IF;
  END LOOP;
  FOR c IN
    SELECT column_name, data_type, udt_name FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = tbl AND is_nullable = 'NO' AND column_default IS NULL
      AND is_generated = 'NEVER' AND is_identity = 'NO'
  LOOP
    CONTINUE WHEN v ? c.column_name;
    v := v || jsonb_build_object(c.column_name, CASE
      WHEN c.data_type IN ('text', 'character varying') THEN 'x-' || gen_random_uuid()::text
      WHEN c.data_type = 'date' THEN current_date::text
      WHEN c.data_type LIKE 'timestamp%' THEN now()::text
      WHEN c.data_type IN ('integer', 'bigint', 'smallint', 'numeric') THEN '0'
      WHEN c.data_type = 'boolean' THEN 'false'
      WHEN c.data_type = 'jsonb' THEN '{}'
      WHEN c.data_type = 'USER-DEFINED' THEN
        (SELECT e.enumlabel FROM pg_enum e JOIN pg_type ty ON ty.oid = e.enumtypid WHERE ty.typname = c.udt_name ORDER BY e.enumsortorder LIMIT 1)
      ELSE NULL END);
    IF v ->> c.column_name IS NULL THEN
      RAISE EXCEPTION 'rls_test.put: give a value for %.%', tbl, c.column_name;
    END IF;
  END LOOP;
  cols := (SELECT string_agg(format('%I', key), ',') FROM jsonb_object_keys(v) AS key);
  EXECUTE format('INSERT INTO public.%I (%s) SELECT %s FROM jsonb_populate_record(NULL::public.%I, $1) RETURNING id',
                 tbl, cols, cols, tbl) INTO new_id USING v;
  RETURN new_id;
END $$;
CREATE TABLE rls_test.ids (name text PRIMARY KEY, id uuid NOT NULL);
CREATE FUNCTION rls_test.id(n text) RETURNS uuid LANGUAGE sql AS $$ SELECT id FROM rls_test.ids WHERE name = n $$;
CREATE FUNCTION rls_test.name_it(n text, i uuid) RETURNS uuid LANGUAGE sql AS $$
  INSERT INTO rls_test.ids VALUES (n, i) RETURNING id
$$;
CREATE FUNCTION rls_test.act(who text, school text, roles text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  RESET ROLE;
  PERFORM set_config('request.jwt.claims', rls_test.claims(rls_test.id(who), rls_test.id(school), roles), true);
  SET LOCAL ROLE authenticated;
END $$;
CREATE FUNCTION rls_test.owner() RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  RESET ROLE;
  PERFORM set_config('request.jwt.claims', '', true);
END $$;
CREATE FUNCTION rls_test.anon_caller() RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  RESET ROLE;
  PERFORM set_config('request.jwt.claims', '{"role":"anon"}', true);
  SET LOCAL ROLE anon;
END $$;
CREATE FUNCTION rls_test.cursor_of(body text) RETURNS text LANGUAGE sql AS $$
  SELECT rtrim(translate(replace(encode(convert_to(body, 'UTF8'), 'base64'), E'\n', ''), '+/', '-_'), '=')
$$;


-- Put an object in storage as the owner; where the owner may not write storage, as the storage service.
CREATE FUNCTION rls_test.object(bucket text, path text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    INSERT INTO storage.objects (bucket_id, name) VALUES (bucket, path);
  EXCEPTION WHEN insufficient_privilege THEN
    SET LOCAL ROLE service_role;
    INSERT INTO storage.objects (bucket_id, name) VALUES (bucket, path);
    RESET ROLE;
  END;
END $$;

-- As the caller: how many objects of a bucket under a folder can be listed (or read: a download
-- link is only signed for an object the caller can read).
-- (Run as a fresh statement each time, so a plan made for one role is never reused for another.)
CREATE FUNCTION rls_test.visible(bucket text, prefix text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE n bigint;
BEGIN
  EXECUTE 'SELECT count(*) FROM storage.objects WHERE bucket_id = $1 AND name LIKE $2' INTO n USING bucket, prefix || '%';
  RETURN n::text;
END $$;

-- As the caller: try to upload one object. 'refused' or 'uploaded'.
CREATE FUNCTION rls_test.upload(bucket text, path text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO storage.objects (bucket_id, name, owner_id) VALUES (bucket, path, auth.uid()::text);
  RETURN 'uploaded';
EXCEPTION WHEN OTHERS THEN RETURN 'refused';
END $$;

-- As the caller: how many objects under a folder an update / delete reaches.
CREATE FUNCTION rls_test.overwrite(bucket text, prefix text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE n bigint;
BEGIN
  UPDATE storage.objects SET metadata = '{"x":1}' WHERE bucket_id = bucket AND name LIKE prefix || '%';
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n::text;
EXCEPTION WHEN OTHERS THEN RETURN '0';
END $$;

CREATE FUNCTION rls_test.remove(bucket text, prefix text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE n bigint;
BEGIN
  DELETE FROM storage.objects WHERE bucket_id = bucket AND name LIKE prefix || '%';
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n::text;
EXCEPTION WHEN OTHERS THEN RETURN '0';
END $$;

-- Everything one user of school B tries against school A; "" when all of it fails.
CREATE FUNCTION rls_test.attacks(a text, me text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  found text[] := '{}';
  v text;
BEGIN
  v := rls_test.visible('tenant-files', a || '/');
  IF v <> '0' THEN found := found || ('lists or reads ' || v || ' private file(s)'); END IF;
  IF rls_test.upload('tenant-files', a || '/lessons/evil.pdf') = 'uploaded' THEN found := found || 'uploads a lesson file'::text; END IF;
  IF rls_test.upload('tenant-files', a || '/submissions/' || me || '/evil.pdf') = 'uploaded' THEN found := found || 'uploads a submission'::text; END IF;
  IF rls_test.upload('tenant-files', a || '/avatars/' || me || '/evil.png') = 'uploaded' THEN found := found || 'uploads a profile photo'::text; END IF;
  IF rls_test.upload('tenant-files', a || '/branding/evil.png') = 'uploaded' THEN found := found || 'uploads into branding'::text; END IF;
  IF rls_test.upload('public-branding', a || '/evil.webp') = 'uploaded' THEN found := found || 'uploads a public logo'::text; END IF;
  v := rls_test.overwrite('tenant-files', a || '/');
  IF v <> '0' THEN found := found || ('overwrites ' || v || ' private file(s)'); END IF;
  v := rls_test.overwrite('public-branding', a || '/');
  IF v <> '0' THEN found := found || ('overwrites ' || v || ' public logo(s)'); END IF;
  v := rls_test.remove('tenant-files', a || '/');
  IF v <> '0' THEN found := found || ('deletes ' || v || ' private file(s)'); END IF;
  v := rls_test.remove('public-branding', a || '/');
  IF v <> '0' THEN found := found || ('deletes ' || v || ' public logo(s)'); END IF;
  RETURN array_to_string(found, '; ');
END $$;

GRANT USAGE ON SCHEMA rls_test TO service_role, authenticated, anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO service_role, authenticated, anon;
GRANT SELECT ON rls_test.ids TO service_role, authenticated, anon;

-- ---------------------------------------------------------------------------
-- Two schools and their people
-- ---------------------------------------------------------------------------

INSERT INTO auth.users (id, email) VALUES
  ('f0410000-0b41-4b41-8b41-000000000001', 'pa-st@test'),
  ('a0410000-0b41-4b41-8b41-000000000001', 'adm-a-st@test'),
  ('a0410000-0b41-4b41-8b41-000000000002', 't-a-st@test'),
  ('a0410000-0b41-4b41-8b41-000000000003', 's-a-st@test'),
  ('b0410000-0b41-4b41-8b41-000000000001', 'adm-b-st@test'),
  ('b0410000-0b41-4b41-8b41-000000000002', 't-b-st@test'),
  ('b0410000-0b41-4b41-8b41-000000000003', 's-b-st@test'),
  ('b0410000-0b41-4b41-8b41-000000000004', 'p-b-st@test');
INSERT INTO public.platform_admins (id, full_name, email, is_active)
VALUES ('f0410000-0b41-4b41-8b41-000000000001', 'PA', 'pa-st@test', true);

SET LOCAL ROLE service_role;
SELECT public.provision_tenant('School A', 'st-a', 'Ama', 'ama@st-a.test', 'f0410000-0b41-4b41-8b41-000000000001');
SELECT public.provision_tenant('School B', 'st-b', 'Bo',  'bo@st-b.test',  'f0410000-0b41-4b41-8b41-000000000001');
RESET ROLE;

INSERT INTO rls_test.ids SELECT 'a', id FROM public.tenants WHERE subdomain = 'st-a';
INSERT INTO rls_test.ids SELECT 'b', id FROM public.tenants WHERE subdomain = 'st-b';
INSERT INTO rls_test.ids VALUES
  ('a_admin', 'a0410000-0b41-4b41-8b41-000000000001'), ('a_teacher', 'a0410000-0b41-4b41-8b41-000000000002'),
  ('a_student', 'a0410000-0b41-4b41-8b41-000000000003'),
  ('b_admin', 'b0410000-0b41-4b41-8b41-000000000001'), ('b_teacher', 'b0410000-0b41-4b41-8b41-000000000002'),
  ('b_student', 'b0410000-0b41-4b41-8b41-000000000003'), ('b_parent', 'b0410000-0b41-4b41-8b41-000000000004');

INSERT INTO public.profiles (id, tenant_id, full_name, email)
SELECT u.id, CASE WHEN u.id::text LIKE 'a%' THEN rls_test.id('a') ELSE rls_test.id('b') END, u.email, u.email
FROM auth.users u WHERE u.id::text ~ '^[ab]0410000-0b41-4b41-8b41-'
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.memberships (tenant_id, profile_id, role)
SELECT CASE WHEN n.name LIKE 'a_%' THEN rls_test.id('a') ELSE rls_test.id('b') END, n.id,
       (CASE split_part(n.name, '_', 2) WHEN 'admin' THEN 'school_admin' ELSE split_part(n.name, '_', 2) END)::public.user_role
FROM rls_test.ids n WHERE n.name ~ '^[ab]_(admin|teacher|student|parent)$';

-- ---------------------------------------------------------------------------
-- School A's files, in every kind of folder (with their files rows, as the app makes them),
-- and one lesson file of school B for the controls
-- ---------------------------------------------------------------------------

\o /dev/null
SELECT rls_test.put('files', jsonb_build_object('tenant_id', rls_test.id('a'), 'storage_path', p, 'original_name', 'x',
         'mime_type', 'application/pdf', 'size_bytes', 10, 'scan_status', 'clean', 'uploaded_by', rls_test.id('a_teacher')))
FROM (VALUES
  (rls_test.id('a')::text || '/lessons/a.pdf'),
  (rls_test.id('a')::text || '/submissions/' || rls_test.id('a_student')::text || '/answer.pdf'),
  (rls_test.id('a')::text || '/avatars/' || rls_test.id('a_student')::text || '/photo.png'),
  (rls_test.id('a')::text || '/branding/logo.png')) v(p);
SELECT rls_test.object('tenant-files', rls_test.id('a')::text || '/lessons/a.pdf');
SELECT rls_test.object('tenant-files', rls_test.id('a')::text || '/submissions/' || rls_test.id('a_student')::text || '/answer.pdf');
SELECT rls_test.object('tenant-files', rls_test.id('a')::text || '/avatars/' || rls_test.id('a_student')::text || '/photo.png');
SELECT rls_test.object('tenant-files', rls_test.id('a')::text || '/branding/logo.png');
SELECT rls_test.object('public-branding', rls_test.id('a')::text || '/logo.webp');

SELECT rls_test.put('files', jsonb_build_object('tenant_id', rls_test.id('b'), 'storage_path', rls_test.id('b')::text || '/lessons/b.pdf', 'original_name', 'b',
         'mime_type', 'application/pdf', 'size_bytes', 10, 'scan_status', 'clean', 'uploaded_by', rls_test.id('b_teacher')));
SELECT rls_test.object('tenant-files', rls_test.id('b')::text || '/lessons/b.pdf');
\o

SELECT rls_test.is('setup: school A has 4 private files and 1 public logo',
  (SELECT count(*) FROM storage.objects WHERE bucket_id = 'tenant-files' AND name LIKE rls_test.id('a')::text || '/%')::text || '|' ||
  (SELECT count(*) FROM storage.objects WHERE bucket_id = 'public-branding' AND name LIKE rls_test.id('a')::text || '/%')::text, '4|1');

-- ---------------------------------------------------------------------------
-- NF-04b.1  School B, every role, against school A's folders
-- ---------------------------------------------------------------------------

SELECT rls_test.act('b_admin', 'b', '["school_admin"]') \gset
SELECT rls_test.is('School Admin of B: cannot list, read, upload, overwrite or delete in school A', rls_test.attacks(rls_test.id('a')::text, rls_test.id('b_admin')::text), '');
SELECT rls_test.act('b_teacher', 'b', '["teacher"]') \gset
SELECT rls_test.is('teacher of B: cannot list, read, upload, overwrite or delete in school A', rls_test.attacks(rls_test.id('a')::text, rls_test.id('b_teacher')::text), '');
SELECT rls_test.act('b_student', 'b', '["student"]') \gset
SELECT rls_test.is('student of B: cannot list, read, upload, overwrite or delete in school A', rls_test.attacks(rls_test.id('a')::text, rls_test.id('b_student')::text), '');
SELECT rls_test.act('b_parent', 'b', '["parent"]') \gset
SELECT rls_test.is('parent of B: cannot list, read, upload, overwrite or delete in school A', rls_test.attacks(rls_test.id('a')::text, rls_test.id('b_parent')::text), '');
SELECT rls_test.act('b_admin', 'b', '["school_admin","teacher","student","parent"]') \gset
SELECT rls_test.is('a B token claiming every role: still nothing in school A', rls_test.attacks(rls_test.id('a')::text, rls_test.id('b_admin')::text), '');
SELECT rls_test.act('a_admin', 'b', '["school_admin"]') \gset
SELECT rls_test.is('School Admin of A with a token for B: nothing in school A either', rls_test.attacks(rls_test.id('a')::text, rls_test.id('a_admin')::text), '');
SELECT rls_test.anon_caller() \gset
SELECT rls_test.is('signed out: nothing in school A', rls_test.attacks(rls_test.id('a')::text, '00000000-0000-0000-0000-000000000000'), '');
SELECT rls_test.is('signed out: the public logo can be read (public by design)',
  rls_test.visible('public-branding', rls_test.id('a')::text || '/'), '1');

-- ---------------------------------------------------------------------------
-- Controls: the same users can still use their own school's folder, so the passes above mean something
-- ---------------------------------------------------------------------------

SELECT rls_test.act('b_admin', 'b', '["school_admin"]') \gset
SELECT rls_test.is('control: School Admin of B reads a school B lesson file', rls_test.visible('tenant-files', rls_test.id('b')::text || '/lessons/'), '1');
SELECT rls_test.is('control: School Admin of B uploads into school B', rls_test.upload('tenant-files', rls_test.id('b')::text || '/lessons/ok.pdf'), 'uploaded');
SELECT rls_test.is('control: School Admin of B uploads a school B logo', rls_test.upload('public-branding', rls_test.id('b')::text || '/logo.webp'), 'uploaded');
SELECT rls_test.act('b_teacher', 'b', '["teacher"]') \gset
SELECT rls_test.is('control: teacher of B uploads into school B', rls_test.upload('tenant-files', rls_test.id('b')::text || '/lessons/ok2.pdf'), 'uploaded');
SELECT rls_test.act('b_student', 'b', '["student"]') \gset
SELECT rls_test.is('control: student of B uploads into their own submissions folder',
  rls_test.upload('tenant-files', rls_test.id('b')::text || '/submissions/' || rls_test.id('b_student')::text || '/ok.pdf'), 'uploaded');
SELECT rls_test.owner() \gset
SELECT rls_test.is('control: the table owner sees school A''s files', rls_test.visible('tenant-files', rls_test.id('a')::text || '/'), '4');

\echo 'All NF-04b storage isolation tests passed. Rolling back.'
ROLLBACK;
