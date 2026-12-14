-- Tests for 0047 : who can open a lesson material's file.
-- Run on a database with 0001-0047 applied; rolled back at the end.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f tests/rls/0047_lesson_material_link_tests.sql
-- Each check prints "ok - ..."; the first failure stops the script with "FAIL - ...".
--
-- What is checked, by task:
--   US-064.1  lesson_material_file() gives the file's name, size, type and storage path to sign a link for
--   US-064.2  only students in that class (published lessons), their parents, the class's teachers (a
--             draft only for its author) and the School Admin get it; removed members are refused, by the
--             function and by the table and storage rules; everyone else, drafts for learners, video links, blocked files and
--             unknown ids answer not_found; the storage rules agree (a learner can't read another class's file)
--   US-064.3  a student in the class gets a link; a student in another class is refused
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


-- A lesson made by the owner, published (or not) a given time ago.
CREATE FUNCTION rls_test.lesson(n text, school text, course text, lesson_status text, age interval) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM rls_test.name_it(n, rls_test.put('lessons', jsonb_build_object(
    'tenant_id', rls_test.id(school), 'course_id', rls_test.id(course), 'title', 'Lesson ' || n,
    'status', lesson_status, 'created_by', rls_test.id(CASE school WHEN 'a' THEN 't1' ELSE 'bt1' END),
    'created_at', now() - age,
    'published_at', CASE WHEN lesson_status = 'published' THEN now() - age END)));
END $$;


-- A file and its stored object, made by the owner and the storage service; name_it(n) is the file.
CREATE FUNCTION rls_test.file(n text, school text, status text DEFAULT 'clean') RETURNS void LANGUAGE plpgsql AS $$
DECLARE p text := rls_test.id(school)::text || '/lessons/' || n || '.pdf';
BEGIN
  PERFORM rls_test.name_it(n, rls_test.put('files', jsonb_build_object(
    'tenant_id', rls_test.id(school), 'storage_path', p, 'original_name', n || '.pdf',
    'mime_type', 'application/pdf', 'size_bytes', 12345, 'scan_status', status)));
  -- As the owner; where the owner may not write storage, as the storage service would.
  BEGIN
    INSERT INTO storage.objects (bucket_id, name) VALUES ('tenant-files', p);
  EXCEPTION WHEN insufficient_privilege THEN
    SET LOCAL ROLE service_role;
    INSERT INTO storage.objects (bucket_id, name) VALUES ('tenant-files', p);
    RESET ROLE;
  END;
END $$;

-- A material of a lesson: a file (kind pdf) or, with no file, a video link.
CREATE FUNCTION rls_test.material(n text, school text, lesson text, file text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM rls_test.name_it(n, rls_test.put('lesson_materials', jsonb_build_object(
    'tenant_id', rls_test.id(school), 'lesson_id', rls_test.id(lesson),
    'kind', CASE WHEN file IS NULL THEN 'external_video' ELSE 'pdf' END,
    'file_id', rls_test.id(file),
    'external_url', CASE WHEN file IS NULL THEN 'https://www.youtube.com/watch?v=abc123' END)));
END $$;

-- What the caller gets for a material: "<name>|<size>" or "not_found".
CREATE FUNCTION rls_test.gets(m text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE a jsonb;
BEGIN
  a := public.lesson_material_file(rls_test.id(m));
  RETURN (a ->> 'name') || '|' || (a ->> 'size_bytes');
EXCEPTION WHEN no_data_found THEN
  RETURN CASE WHEN SQLERRM LIKE 'not_found%' THEN 'not_found' ELSE SQLERRM END;
END $$;


GRANT USAGE ON SCHEMA rls_test TO service_role, authenticated, anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO service_role, authenticated, anon;
GRANT SELECT ON rls_test.ids TO service_role, authenticated, anon;

-- ---------------------------------------------------------------------------
-- Two schools, created the way the platform creates them
--   A: teachers t1 (teaches Class 1 Maths and Class 2 Art), tx (teaches nothing); students s1 (Class 1),
--      s2 (Class 2), s3 (no class), s4 (Class 1, removed from the school), s5 (Class 1, enrollment withdrawn);
--      parent p1 (child s1); School Admin adm
--   B: teacher bt1, student bs1
-- Courses: co1 = Class 1 Maths, co2 = Class 2 Art, co3 = Class 1 Maths in a later year.
-- ---------------------------------------------------------------------------

INSERT INTO auth.users (id, email) VALUES
  ('f6300000-0a63-4a63-8a63-000000000001', 'pa63@test'),
  ('a6300000-0a63-4a63-8a63-000000000011', 't1-a63@test'),
  ('a6300000-0a63-4a63-8a63-000000000021', 's1-a63@test'),
  ('a6300000-0a63-4a63-8a63-000000000022', 's2-a63@test'),
  ('a6300000-0a63-4a63-8a63-000000000023', 's3-a63@test'),
  ('a6300000-0a63-4a63-8a63-000000000024', 's4-a63@test'),
  ('a6300000-0a63-4a63-8a63-000000000025', 's5-a63@test'),
  ('a6300000-0a63-4a63-8a63-000000000031', 'p1-a63@test'),
  ('b6300000-0a63-4a63-8a63-000000000011', 'bt1-b63@test'),
  ('b6300000-0a63-4a63-8a63-000000000021', 'bs1-b63@test');
INSERT INTO public.platform_admins (id, full_name, email, is_active)
VALUES ('f6300000-0a63-4a63-8a63-000000000001', 'PA', 'pa63@test', true);

SET LOCAL ROLE service_role;
SELECT public.provision_tenant('School A', 't63-a', 'Ama', 'ama@t63a.test', 'f6300000-0a63-4a63-8a63-000000000001');
SELECT public.provision_tenant('School B', 't63-b', 'Bo',  'bo@t63b.test',  'f6300000-0a63-4a63-8a63-000000000001');
RESET ROLE;

INSERT INTO rls_test.ids SELECT 'a', id FROM public.tenants WHERE subdomain = 't63-a';
INSERT INTO rls_test.ids SELECT 'b', id FROM public.tenants WHERE subdomain = 't63-b';
INSERT INTO rls_test.ids VALUES
  ('t1', 'a6300000-0a63-4a63-8a63-000000000011'),
  ('s1', 'a6300000-0a63-4a63-8a63-000000000021'), ('s2', 'a6300000-0a63-4a63-8a63-000000000022'),
  ('s3', 'a6300000-0a63-4a63-8a63-000000000023'), ('s4', 'a6300000-0a63-4a63-8a63-000000000024'),
  ('s5', 'a6300000-0a63-4a63-8a63-000000000025'), ('p1', 'a6300000-0a63-4a63-8a63-000000000031'),
  ('bt1', 'b6300000-0a63-4a63-8a63-000000000011'), ('bs1', 'b6300000-0a63-4a63-8a63-000000000021');

INSERT INTO public.profiles (id, tenant_id, full_name, email)
SELECT u.id, CASE WHEN u.id::text LIKE 'a%' THEN rls_test.id('a') ELSE rls_test.id('b') END, u.email, u.email
FROM auth.users u WHERE u.id::text ~ '^[ab]6300000-0a63-4a63-8a63-'
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.memberships (tenant_id, profile_id, role, status) VALUES
  (rls_test.id('a'), rls_test.id('t1'), 'teacher', 'active'),
  (rls_test.id('a'), rls_test.id('s1'), 'student', 'active'),
  (rls_test.id('a'), rls_test.id('s2'), 'student', 'active'),
  (rls_test.id('a'), rls_test.id('s3'), 'student', 'active'),
  (rls_test.id('a'), rls_test.id('s4'), 'student', 'active'),
  (rls_test.id('a'), rls_test.id('s5'), 'student', 'active'),
  (rls_test.id('a'), rls_test.id('p1'), 'parent', 'active'),
  (rls_test.id('b'), rls_test.id('bt1'), 'teacher', 'active'),
  (rls_test.id('b'), rls_test.id('bs1'), 'student', 'active');

\o /dev/null
SELECT rls_test.name_it('C1',    rls_test.put('classes',  jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Class 1')));
SELECT rls_test.name_it('C2',    rls_test.put('classes',  jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Class 2')));
SELECT rls_test.name_it('Maths', rls_test.put('subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Maths')));
SELECT rls_test.name_it('Art',   rls_test.put('subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Art')));
SELECT rls_test.name_it('CS1', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'class_id', rls_test.id('C1'), 'subject_id', rls_test.id('Maths'))));
SELECT rls_test.name_it('CS2', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'class_id', rls_test.id('C2'), 'subject_id', rls_test.id('Art'))));

SELECT rls_test.name_it('T1', (SELECT id FROM public.terms WHERE tenant_id = rls_test.id('a') ORDER BY start_date, sequence LIMIT 1));
SELECT rls_test.name_it('Y1', (SELECT academic_year_id FROM public.terms WHERE id = rls_test.id('T1')));
SELECT rls_test.name_it('Y2', rls_test.put('academic_years', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Later year',
         'start_date', '2090-09-01', 'end_date', '2091-07-31')));
SELECT rls_test.name_it('T2', rls_test.put('terms', jsonb_build_object('tenant_id', rls_test.id('a'), 'academic_year_id', rls_test.id('Y2'),
         'name', 'Later term', 'start_date', '2090-09-01', 'end_date', '2090-12-20', 'sequence', 1)));

SELECT rls_test.name_it('co1', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Maths C1 T1', 'class_subject_id', rls_test.id('CS1'), 'term_id', rls_test.id('T1'))));
SELECT rls_test.name_it('co2', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Art C2 T1',   'class_subject_id', rls_test.id('CS2'), 'term_id', rls_test.id('T1'))));
SELECT rls_test.name_it('co3', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Maths C1 T2', 'class_subject_id', rls_test.id('CS1'), 'term_id', rls_test.id('T2'))));

SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('a'), 'teacher_id', rls_test.id('t1'), 'class_subject_id', rls_test.id('CS1')));
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('a'), 'teacher_id', rls_test.id('t1'), 'class_subject_id', rls_test.id('CS2')));

SELECT rls_test.put('enrollments', jsonb_build_object('tenant_id', rls_test.id('a'), 'student_id', rls_test.id('s1'), 'class_id', rls_test.id('C1'), 'academic_year_id', rls_test.id('Y1')));
SELECT rls_test.put('enrollments', jsonb_build_object('tenant_id', rls_test.id('a'), 'student_id', rls_test.id('s2'), 'class_id', rls_test.id('C2'), 'academic_year_id', rls_test.id('Y1')));
SELECT rls_test.put('enrollments', jsonb_build_object('tenant_id', rls_test.id('a'), 'student_id', rls_test.id('s4'), 'class_id', rls_test.id('C1'), 'academic_year_id', rls_test.id('Y1')));
SELECT rls_test.put('enrollments', jsonb_build_object('tenant_id', rls_test.id('a'), 'student_id', rls_test.id('s5'), 'class_id', rls_test.id('C1'), 'academic_year_id', rls_test.id('Y1'), 'status', 'withdrawn'));
INSERT INTO public.parent_children (tenant_id, parent_id, student_id) VALUES (rls_test.id('a'), rls_test.id('p1'), rls_test.id('s1'));
-- s4 is removed from the school after being enrolled (their token still says student).
UPDATE public.memberships SET status = 'removed' WHERE profile_id = rls_test.id('s4');

SELECT rls_test.name_it('cl_b', rls_test.put('classes',  jsonb_build_object('tenant_id', rls_test.id('b'), 'name', 'B class')));
SELECT rls_test.name_it('su_b', rls_test.put('subjects', jsonb_build_object('tenant_id', rls_test.id('b'), 'name', 'B subject')));
SELECT rls_test.name_it('cs_b', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('b'), 'class_id', rls_test.id('cl_b'), 'subject_id', rls_test.id('su_b'))));
SELECT rls_test.name_it('co_b', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('b'), 'class_subject_id', rls_test.id('cs_b'),
         'term_id', (SELECT id FROM public.terms WHERE tenant_id = rls_test.id('b') ORDER BY start_date, sequence LIMIT 1))));
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('b'), 'teacher_id', rls_test.id('bt1'), 'class_subject_id', rls_test.id('cs_b')));
SELECT rls_test.put('enrollments', jsonb_build_object('tenant_id', rls_test.id('b'), 'student_id', rls_test.id('bs1'), 'class_id', rls_test.id('cl_b'),
         'academic_year_id', (SELECT academic_year_id FROM public.terms WHERE tenant_id = rls_test.id('b') ORDER BY start_date, sequence LIMIT 1)));


-- A teacher who teaches nothing, and the School Admin.
INSERT INTO auth.users (id, email) VALUES ('a6300000-0a63-4a63-8a63-000000000019', 'tx-a63@test');
INSERT INTO rls_test.ids VALUES ('tx', 'a6300000-0a63-4a63-8a63-000000000019');
INSERT INTO public.profiles (id, tenant_id, full_name, email) VALUES (rls_test.id('tx'), rls_test.id('a'), 'TX', 'tx-a63@test');
INSERT INTO public.memberships (tenant_id, profile_id, role, status) VALUES (rls_test.id('a'), rls_test.id('tx'), 'teacher', 'active');
INSERT INTO auth.users (id, email) VALUES ('a6300000-0a63-4a63-8a63-000000000001', 'adm-a63@test');
INSERT INTO rls_test.ids VALUES ('adm', 'a6300000-0a63-4a63-8a63-000000000001');
INSERT INTO public.profiles (id, tenant_id, full_name, email) VALUES (rls_test.id('adm'), rls_test.id('a'), 'ADM', 'adm-a63@test');
INSERT INTO public.memberships (tenant_id, profile_id, role, status) VALUES (rls_test.id('a'), rls_test.id('adm'), 'school_admin', 'active');

-- More people of school A: ty (teaches Class 1 Maths, did not write the lessons); removed members
-- tr (teacher of Class 1 Maths), ar (School Admin) and pr (parent of s1), removed after being set up.
INSERT INTO auth.users (id, email) VALUES
  ('a6300000-0a63-4a63-8a63-000000000041', 'ty-a63@test'), ('a6300000-0a63-4a63-8a63-000000000042', 'tr-a63@test'),
  ('a6300000-0a63-4a63-8a63-000000000043', 'ar-a63@test'), ('a6300000-0a63-4a63-8a63-000000000044', 'pr-a63@test');
INSERT INTO rls_test.ids VALUES
  ('ty', 'a6300000-0a63-4a63-8a63-000000000041'), ('tr', 'a6300000-0a63-4a63-8a63-000000000042'),
  ('ar', 'a6300000-0a63-4a63-8a63-000000000043'), ('pr', 'a6300000-0a63-4a63-8a63-000000000044');
INSERT INTO public.profiles (id, tenant_id, full_name, email)
SELECT i.id, rls_test.id('a'), i.name, i.name || '-a63@test' FROM rls_test.ids i WHERE i.name IN ('ty', 'tr', 'ar', 'pr');
INSERT INTO public.memberships (tenant_id, profile_id, role, status) VALUES
  (rls_test.id('a'), rls_test.id('ty'), 'teacher', 'active'), (rls_test.id('a'), rls_test.id('tr'), 'teacher', 'active'),
  (rls_test.id('a'), rls_test.id('ar'), 'school_admin', 'active'), (rls_test.id('a'), rls_test.id('pr'), 'parent', 'active');
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('a'), 'teacher_id', rls_test.id('ty'), 'class_subject_id', rls_test.id('CS1')));
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('a'), 'teacher_id', rls_test.id('tr'), 'class_subject_id', rls_test.id('CS1')));
INSERT INTO public.parent_children (tenant_id, parent_id, student_id) VALUES (rls_test.id('a'), rls_test.id('pr'), rls_test.id('s1'));
UPDATE public.memberships SET status = 'removed' WHERE profile_id IN (rls_test.id('tr'), rls_test.id('ar'), rls_test.id('pr'));

-- Lessons: L1 published and LD draft in Class 1 Maths; L4 in Class 2 Art; L5 in the later year; LB in school B.
SELECT rls_test.lesson('L1', 'a', 'co1', 'published', interval '3 days');
SELECT rls_test.lesson('LD', 'a', 'co1', 'draft',     interval '1 hour');
SELECT rls_test.lesson('L4', 'a', 'co2', 'published', interval '1 hour');
SELECT rls_test.lesson('L5', 'a', 'co3', 'published', interval '1 hour');
SELECT rls_test.lesson('LB', 'b', 'co_b', 'published', interval '1 hour');

-- Files and materials:
--   M1 (file F1) and MV (a video link) and MX (file FX, blocked by the virus scan) on L1
--   MD (file FD) on the draft LD; M4 (file F4) on L4; M5 (file F5) on L5; MB (file FB) on LB
SELECT rls_test.file('F1', 'a');
SELECT rls_test.file('FX', 'a', 'blocked');
SELECT rls_test.file('FD', 'a');
SELECT rls_test.file('F4', 'a');
SELECT rls_test.file('F5', 'a');
SELECT rls_test.file('FB', 'b');
SELECT rls_test.material('M1', 'a', 'L1', 'F1');
SELECT rls_test.material('MV', 'a', 'L1', NULL);
SELECT rls_test.material('MX', 'a', 'L1', 'FX');
SELECT rls_test.material('MD', 'a', 'LD', 'FD');
SELECT rls_test.material('M4', 'a', 'L4', 'F4');
SELECT rls_test.material('M5', 'a', 'L5', 'F5');
SELECT rls_test.material('MB', 'b', 'LB', 'FB');
\o

CREATE TABLE rls_test.paths AS SELECT i.name, f.storage_path AS p FROM rls_test.ids i JOIN public.files f ON f.id = i.id;
GRANT SELECT ON rls_test.paths TO authenticated, anon;

-- Can the caller read the stored object of a file (storage rules, as the caller)? 'yes' or 'no'.
CREATE FUNCTION rls_test.can_read_object(f text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN EXISTS (SELECT 1 FROM storage.objects o
    WHERE o.bucket_id = 'tenant-files' AND o.name = (SELECT p FROM rls_test.paths WHERE name = f)) THEN 'yes' ELSE 'no' END
$$;

-- ---------------------------------------------------------------------------
-- US-064.1 / .3  A student in the class
-- ---------------------------------------------------------------------------

SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT public.lesson_material_file(rls_test.id('M1')) AS m1 \gset
SELECT rls_test.is('a student of the class gets the file: name, size and type',
  (:'m1'::jsonb ->> 'name') || '|' || (:'m1'::jsonb ->> 'size_bytes') || '|' || (:'m1'::jsonb ->> 'mime_type'), 'F1.pdf|12345|application/pdf');
SELECT rls_test.is('... and the storage path to sign a link for', :'m1'::jsonb ->> 'storage_path', (SELECT p FROM rls_test.paths WHERE name = 'F1'));
SELECT rls_test.is('the storage rules let the student read that file', rls_test.can_read_object('F1'), 'yes');

-- ---------------------------------------------------------------------------
-- US-064.2  Everything a student must not get
-- ---------------------------------------------------------------------------

SELECT rls_test.is('a student in another class is refused', rls_test.gets('M4'), 'not_found');
SELECT rls_test.is('... and the storage rules agree', rls_test.can_read_object('F4'), 'no');
SELECT rls_test.is('a material of a draft lesson is refused', rls_test.gets('MD'), 'not_found');
SELECT rls_test.is('... and the storage rules agree', rls_test.can_read_object('FD'), 'no');
SELECT rls_test.is('a material of the same class in another school year is refused', rls_test.gets('M5'), 'not_found');
SELECT rls_test.is('... and the storage rules agree', rls_test.can_read_object('F5'), 'no');
SELECT rls_test.is('another school''s material is refused', rls_test.gets('MB'), 'not_found');
SELECT rls_test.is('... and the storage rules agree', rls_test.can_read_object('FB'), 'no');
SELECT rls_test.is('a video link has no file to give', rls_test.gets('MV'), 'not_found');
SELECT rls_test.is('a file blocked by the virus scan is refused', rls_test.gets('MX'), 'not_found');
SELECT rls_test.is('... and the storage rules agree', rls_test.can_read_object('FX'), 'no');
SELECT rls_test.is('an id that does not exist answers not_found', rls_test.gets('L1'), 'not_found');
SELECT rls_test.refused('no id answers not_found', 'SELECT public.lesson_material_file(NULL)', 'not_found');

SELECT rls_test.act('s2', 'a', '["student"]') \gset
SELECT rls_test.is('s2 (Class 2) gets the Class 2 file', rls_test.gets('M4'), 'F4.pdf|12345');
SELECT rls_test.is('s2 does not get the Class 1 file', rls_test.gets('M1'), 'not_found');
SELECT rls_test.is('... and the storage rules agree', rls_test.can_read_object('F1'), 'no');

SELECT rls_test.act('s3', 'a', '["student"]') \gset
SELECT rls_test.is('a student in no class is refused', rls_test.gets('M1'), 'not_found');
SELECT rls_test.act('s4', 'a', '["student"]') \gset
SELECT rls_test.is('a removed student with a token that is still valid is refused', rls_test.gets('M1'), 'not_found');
SELECT rls_test.act('s5', 'a', '["student"]') \gset
SELECT rls_test.is('a student whose enrollment was withdrawn is refused', rls_test.gets('M1'), 'not_found');
SELECT rls_test.act('s1', 'b', '["student"]') \gset
SELECT rls_test.is('a token for another school is refused', rls_test.gets('M1'), 'not_found');
SELECT rls_test.act('s1', 'a', '["teacher"]') \gset
SELECT rls_test.is('a student whose token claims the teacher role is refused', rls_test.gets('M1'), 'not_found');
SELECT rls_test.act('s1', 'a', '["school_admin"]') \gset
SELECT rls_test.is('a student whose token claims the School Admin role is refused', rls_test.gets('M1'), 'not_found');

-- ---------------------------------------------------------------------------
-- US-064.2  Teachers, parents, the School Admin
-- ---------------------------------------------------------------------------

SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.is('a teacher of the class gets the file', rls_test.gets('M1'), 'F1.pdf|12345');
SELECT rls_test.is('the author of a draft lesson gets its file', rls_test.gets('MD'), 'FD.pdf|12345');
SELECT rls_test.is('t1 also teaches Class 2 Art', rls_test.gets('M4'), 'F4.pdf|12345');
SELECT rls_test.is('a teacher does not get another school''s file', rls_test.gets('MB'), 'not_found');
SELECT rls_test.act('ty', 'a', '["teacher"]') \gset
SELECT rls_test.is('another teacher of the class gets a published lesson''s file', rls_test.gets('M1'), 'F1.pdf|12345');
SELECT rls_test.is('... but not the file of a draft they did not write', rls_test.gets('MD'), 'not_found');
SELECT rls_test.act('tx', 'a', '["teacher"]') \gset
SELECT rls_test.is('a teacher who does not teach the class is refused', rls_test.gets('M1'), 'not_found');

SELECT rls_test.act('p1', 'a', '["parent"]') \gset
SELECT rls_test.is('a parent of a student in the class gets the file', rls_test.gets('M1'), 'F1.pdf|12345');
SELECT rls_test.is('a parent does not get a draft lesson''s file', rls_test.gets('MD'), 'not_found');
SELECT rls_test.is('a parent does not get another class''s file', rls_test.gets('M4'), 'not_found');

SELECT rls_test.act('adm', 'a', '["school_admin"]') \gset
SELECT rls_test.is('the School Admin gets any file of the school', rls_test.gets('M4') || ',' || rls_test.gets('MD'), 'F4.pdf|12345,FD.pdf|12345');
SELECT rls_test.is('the School Admin does not get another school''s file', rls_test.gets('MB'), 'not_found');

-- ---------------------------------------------------------------------------
-- Removed members whose token is still valid: refused by the function, the tables and storage
-- ---------------------------------------------------------------------------

SELECT rls_test.act('tr', 'a', '["teacher"]') \gset
SELECT rls_test.is('a removed teacher is refused', rls_test.gets('M1'), 'not_found');
SELECT rls_test.is('... and cannot read the material in the table', (SELECT count(*) FROM public.lesson_materials WHERE id = rls_test.id('M1'))::text, '0');
SELECT rls_test.act('ar', 'a', '["school_admin"]') \gset
SELECT rls_test.is('a removed School Admin is refused', rls_test.gets('M1'), 'not_found');
SELECT rls_test.act('pr', 'a', '["parent"]') \gset
SELECT rls_test.is('a removed parent is refused', rls_test.gets('M1'), 'not_found');
SELECT rls_test.is('... and cannot read the material or its file in the tables',
  (SELECT count(*) FROM public.lesson_materials WHERE id = rls_test.id('M1'))::text || '|' ||
  (SELECT count(*) FROM public.files WHERE id = rls_test.id('F1'))::text, '0|0');
SELECT rls_test.is('... and the storage rules agree', rls_test.can_read_object('F1'), 'no');
SELECT rls_test.act('s4', 'a', '["student"]') \gset
SELECT rls_test.is('a removed student cannot read the material or its file in the tables',
  (SELECT count(*) FROM public.lesson_materials WHERE id = rls_test.id('M1'))::text || '|' ||
  (SELECT count(*) FROM public.files WHERE id = rls_test.id('F1'))::text, '0|0');
SELECT rls_test.is('... and the storage rules agree', rls_test.can_read_object('F1'), 'no');
SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.is('control: an active student of the class reads both in the tables',
  (SELECT count(*) FROM public.lesson_materials WHERE id = rls_test.id('M1'))::text || '|' ||
  (SELECT count(*) FROM public.files WHERE id = rls_test.id('F1'))::text, '1|1');

SELECT rls_test.anon_caller() \gset
SELECT rls_test.refused('a signed-out caller is refused', format('SELECT public.lesson_material_file(%L)', rls_test.id('M1')), 'permission denied');
SELECT rls_test.owner() \gset
SELECT rls_test.is('signed-in users cannot call is_active_member() directly',
  has_function_privilege('authenticated', 'public.is_active_member(uuid, uuid, text)', 'EXECUTE')::text, 'false');

\echo 'All 0047 lesson material link tests passed. Rolling back.'
ROLLBACK;
