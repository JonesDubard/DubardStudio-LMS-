-- NF-04b.2: every table that holds school data is checked for isolation between schools.
-- Run on a database with all migrations applied; rolled back at the end.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f tests/rls/isolation/every_table_tests.sql
--
-- How it works
--   1. Two schools, A and B, each with a School Admin, a teacher, a student and a parent.
--   2. One row of school A in EVERY public table with a tenant_id column (the fixtures below).
--      If a table has no school A row, the test FAILS and names the table: a new table needs a
--      fixture here, so it can never be added without an isolation test.
--   3. For every such table, each user of school B (all four roles) tries to read, change and
--      delete school A's rows. Any row seen, changed or deleted is a FAIL, naming table, role and action.
--   4. A user of school A with a token for school B is checked the same way (a stale or forged school).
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


GRANT USAGE ON SCHEMA rls_test TO service_role, authenticated, anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO service_role, authenticated, anon;
GRANT SELECT ON rls_test.ids TO service_role, authenticated, anon;

-- ---------------------------------------------------------------------------
-- Two schools and their people
-- ---------------------------------------------------------------------------

INSERT INTO auth.users (id, email) VALUES
  ('f0400000-0b04-4b04-8b04-000000000001', 'pa-nf04b@test'),
  ('a0400000-0b04-4b04-8b04-000000000001', 'adm-a-nf04b@test'),
  ('a0400000-0b04-4b04-8b04-000000000002', 't-a-nf04b@test'),
  ('a0400000-0b04-4b04-8b04-000000000003', 's-a-nf04b@test'),
  ('a0400000-0b04-4b04-8b04-000000000004', 'p-a-nf04b@test'),
  ('b0400000-0b04-4b04-8b04-000000000001', 'adm-b-nf04b@test'),
  ('b0400000-0b04-4b04-8b04-000000000002', 't-b-nf04b@test'),
  ('b0400000-0b04-4b04-8b04-000000000003', 's-b-nf04b@test'),
  ('b0400000-0b04-4b04-8b04-000000000004', 'p-b-nf04b@test');
INSERT INTO public.platform_admins (id, full_name, email, is_active)
VALUES ('f0400000-0b04-4b04-8b04-000000000001', 'PA', 'pa-nf04b@test', true);

SET LOCAL ROLE service_role;
SELECT public.provision_tenant('School A', 'nf04b-a', 'Ama', 'ama@nf04b-a.test', 'f0400000-0b04-4b04-8b04-000000000001');
SELECT public.provision_tenant('School B', 'nf04b-b', 'Bo',  'bo@nf04b-b.test',  'f0400000-0b04-4b04-8b04-000000000001');
RESET ROLE;

INSERT INTO rls_test.ids SELECT 'a', id FROM public.tenants WHERE subdomain = 'nf04b-a';
INSERT INTO rls_test.ids SELECT 'b', id FROM public.tenants WHERE subdomain = 'nf04b-b';
INSERT INTO rls_test.ids VALUES
  ('a_admin', 'a0400000-0b04-4b04-8b04-000000000001'), ('a_teacher', 'a0400000-0b04-4b04-8b04-000000000002'),
  ('a_student', 'a0400000-0b04-4b04-8b04-000000000003'), ('a_parent', 'a0400000-0b04-4b04-8b04-000000000004'),
  ('b_admin', 'b0400000-0b04-4b04-8b04-000000000001'), ('b_teacher', 'b0400000-0b04-4b04-8b04-000000000002'),
  ('b_student', 'b0400000-0b04-4b04-8b04-000000000003'), ('b_parent', 'b0400000-0b04-4b04-8b04-000000000004');

INSERT INTO public.profiles (id, tenant_id, full_name, email)
SELECT u.id, CASE WHEN u.id::text LIKE 'a%' THEN rls_test.id('a') ELSE rls_test.id('b') END, u.email, u.email
FROM auth.users u WHERE u.id::text ~ '^[ab]0400000-0b04-4b04-8b04-'
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.memberships (tenant_id, profile_id, role)
SELECT CASE WHEN n.name LIKE 'a_%' THEN rls_test.id('a') ELSE rls_test.id('b') END, n.id,
       (CASE split_part(n.name, '_', 2) WHEN 'admin' THEN 'school_admin' ELSE split_part(n.name, '_', 2) END)::public.user_role
FROM rls_test.ids n WHERE n.name ~ '^[ab]_(admin|teacher|student|parent)$';

-- ---------------------------------------------------------------------------
-- Fixtures: at least one row of school A in every table with a tenant_id.
-- A new table with a tenant_id needs a row here (the coverage check below names it).
-- ---------------------------------------------------------------------------

\o /dev/null
SELECT rls_test.name_it('Y1', (SELECT academic_year_id FROM public.terms WHERE tenant_id = rls_test.id('a') ORDER BY start_date, sequence LIMIT 1));
SELECT rls_test.name_it('T1', (SELECT id FROM public.terms WHERE tenant_id = rls_test.id('a') ORDER BY start_date, sequence LIMIT 1));
SELECT rls_test.name_it('C1', rls_test.put('classes', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'A class')));
SELECT rls_test.name_it('Su', rls_test.put('subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'A subject')));
SELECT rls_test.name_it('CS', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'class_id', rls_test.id('C1'), 'subject_id', rls_test.id('Su'))));
SELECT rls_test.name_it('Co', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'A course', 'class_subject_id', rls_test.id('CS'), 'term_id', rls_test.id('T1'))));
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('a'), 'teacher_id', rls_test.id('a_teacher'), 'class_subject_id', rls_test.id('CS')));
SELECT rls_test.put('enrollments', jsonb_build_object('tenant_id', rls_test.id('a'), 'student_id', rls_test.id('a_student'), 'class_id', rls_test.id('C1'), 'academic_year_id', rls_test.id('Y1')));
SELECT rls_test.put('parent_children', jsonb_build_object('tenant_id', rls_test.id('a'), 'parent_id', rls_test.id('a_parent'), 'student_id', rls_test.id('a_student')));
SELECT rls_test.name_it('L', rls_test.put('lessons', jsonb_build_object('tenant_id', rls_test.id('a'), 'course_id', rls_test.id('Co'), 'title', 'A lesson',
         'status', 'published', 'published_at', now(), 'created_by', rls_test.id('a_teacher'))));
SELECT rls_test.act('a_student', 'a', '["student"]');
INSERT INTO public.lesson_views (tenant_id, student_id, lesson_id)
VALUES (rls_test.id('a'), rls_test.id('a_student'), rls_test.id('L'));
SELECT rls_test.owner();
SELECT rls_test.name_it('CK', rls_test.put('lesson_checks', jsonb_build_object(
         'tenant_id', rls_test.id('a'), 'lesson_id', rls_test.id('L'), 'created_by', rls_test.id('a_teacher'))));
SELECT rls_test.put('lesson_check_questions', jsonb_build_object(
         'tenant_id', rls_test.id('a'), 'check_id', rls_test.id('CK'), 'position', 1, 'prompt', 'A question',
         'question_type', 'mcq', 'options', '["A","B"]'::jsonb, 'correct_option_index', 0));
SELECT rls_test.put('lesson_check_attempts', jsonb_build_object(
         'tenant_id', rls_test.id('a'), 'check_id', rls_test.id('CK'), 'student_id', rls_test.id('a_student'),
         'attempt_number', 1, 'answers', '[]'::jsonb, 'correct_count', 0, 'total_questions', 1, 'score_percent', 0));
SELECT rls_test.name_it('F', rls_test.put('files', jsonb_build_object('tenant_id', rls_test.id('a'), 'storage_path', rls_test.id('a')::text || '/lessons/a.pdf',
         'original_name', 'a.pdf', 'mime_type', 'application/pdf', 'size_bytes', 10, 'scan_status', 'clean', 'uploaded_by', rls_test.id('a_teacher'))));
SELECT rls_test.name_it('F2', rls_test.put('files', jsonb_build_object('tenant_id', rls_test.id('a'), 'storage_path', rls_test.id('a')::text || '/assessments/a.pdf',
         'original_name', 'a2.pdf', 'mime_type', 'application/pdf', 'size_bytes', 10, 'scan_status', 'clean', 'uploaded_by', rls_test.id('a_teacher'))));
SELECT rls_test.put('lesson_materials', jsonb_build_object('tenant_id', rls_test.id('a'), 'lesson_id', rls_test.id('L'), 'kind', 'pdf', 'file_id', rls_test.id('F')));
SELECT rls_test.name_it('GC', rls_test.put('gradebook_categories', jsonb_build_object('tenant_id', rls_test.id('a'), 'course_id', rls_test.id('Co'), 'name', 'Homework')));
SELECT rls_test.name_it('As', rls_test.put('assessments', jsonb_build_object('tenant_id', rls_test.id('a'), 'course_id', rls_test.id('Co'), 'title', 'A task',
         'type', 'assignment', 'max_score', 10, 'status', 'published', 'published_at', now(), 'due_date', now() + interval '3 days',
         'created_by', rls_test.id('a_teacher'), 'gradebook_category_id', rls_test.id('GC'))));
SELECT rls_test.put('assessment_materials', jsonb_build_object('tenant_id', rls_test.id('a'), 'assessment_id', rls_test.id('As'), 'file_id', rls_test.id('F2')));
SELECT rls_test.put('submissions', jsonb_build_object('tenant_id', rls_test.id('a'), 'assessment_id', rls_test.id('As'), 'student_id', rls_test.id('a_student'), 'text_content', 'My answer'));
SELECT rls_test.put('grades', jsonb_build_object('tenant_id', rls_test.id('a'), 'assessment_id', rls_test.id('As'), 'student_id', rls_test.id('a_student'), 'score', 7, 'graded_by', rls_test.id('a_teacher')));
-- Attendance takes the school from the token, so the class's teacher records it.
SELECT rls_test.act('a_teacher', 'a', '["teacher"]');
INSERT INTO public.attendance (tenant_id, class_id, student_id, date, status, recorded_by)
VALUES (rls_test.id('a'), rls_test.id('C1'), rls_test.id('a_student'), current_date, 'present', rls_test.id('a_teacher'));
SELECT rls_test.owner();
SELECT rls_test.put('announcements', jsonb_build_object('tenant_id', rls_test.id('a'), 'title', 'A notice', 'content', 'Hello', 'author_id', rls_test.id('a_admin'), 'audience', 'all'));
SELECT rls_test.name_it('J', rls_test.put('jobs', jsonb_build_object('tenant_id', rls_test.id('a'), 'kind', 'csv_import', 'created_by', rls_test.id('a_admin'))));
INSERT INTO public.job_items (tenant_id, job_id, item_no, payload) VALUES (rls_test.id('a'), rls_test.id('J'), 1, '{}');
SELECT rls_test.name_it('Inv', rls_test.put('invitations', jsonb_build_object('tenant_id', rls_test.id('a'), 'role', 'student',
         'email', 'new.student@nf04b-a.test', 'token_hash', md5('nf04b'), 'invited_by', rls_test.id('a_admin'))));
SELECT rls_test.put('pending_parent_links', jsonb_build_object('tenant_id', rls_test.id('a'), 'student_invitation_id', rls_test.id('Inv'), 'parent_id', rls_test.id('a_parent')));
INSERT INTO public.school_setup_skips (tenant_id, step) VALUES (rls_test.id('a'), 'branding');
INSERT INTO public.login_handle_seq (tenant_id, next_value) VALUES (rls_test.id('a'), 1);
INSERT INTO public.audit_log (tenant_id, actor_kind, action, resource_type) VALUES (rls_test.id('a'), 'system', 'nf04b.test', 'test');
\o

-- ---------------------------------------------------------------------------
-- Coverage: every public table with a tenant_id has at least one school A row
-- ---------------------------------------------------------------------------

CREATE TABLE rls_test.tenant_tables AS
SELECT c.relname::text AS name
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p')
  AND EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped);
GRANT SELECT ON rls_test.tenant_tables TO authenticated;

DO $$
DECLARE
  t text;
  n bigint;
  missing text[] := '{}';
BEGIN
  FOR t IN SELECT name FROM rls_test.tenant_tables ORDER BY 1 LOOP
    EXECUTE format('SELECT count(*) FROM public.%I WHERE tenant_id = $1', t) INTO n USING rls_test.id('a');
    IF n = 0 THEN missing := missing || t; END IF;
  END LOOP;
  IF array_length(missing, 1) > 0 THEN
    RAISE EXCEPTION 'FAIL - these tables have no isolation test yet. Add a school A row for each in the fixtures of tests/rls/isolation/every_table_tests.sql: %',
      array_to_string(missing, ', ');
  END IF;
  RAISE NOTICE 'ok - all % tables with a tenant_id have a school A row to test', (SELECT count(*) FROM rls_test.tenant_tables);
END $$;

-- ---------------------------------------------------------------------------
-- The check: as the caller, try to read, change and delete school A's rows in every table.
-- Returns the list of leaks, empty when there are none.
-- ---------------------------------------------------------------------------

CREATE FUNCTION rls_test.leaks_into(school uuid) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  t text;
  n bigint;
  found text[] := '{}';
BEGIN
  FOR t IN SELECT name FROM rls_test.tenant_tables ORDER BY 1 LOOP
    -- read (also covers download links and lists: they all start with a read)
    BEGIN
      EXECUTE format('SELECT count(*) FROM public.%I WHERE tenant_id = $1', t) INTO n USING school;
    EXCEPTION WHEN insufficient_privilege THEN n := 0;
    END;
    IF n > 0 THEN found := found || format('%s: reads %s row(s)', t, n); END IF;

    -- change (a no-op update still counts as reaching the row)
    BEGIN
      EXECUTE format('UPDATE public.%I SET tenant_id = tenant_id WHERE tenant_id = $1', t) USING school;
      GET DIAGNOSTICS n = ROW_COUNT;
    EXCEPTION WHEN OTHERS THEN n := 0;
    END;
    IF n > 0 THEN found := found || format('%s: changes %s row(s)', t, n); END IF;

    -- delete
    BEGIN
      EXECUTE format('DELETE FROM public.%I WHERE tenant_id = $1', t) USING school;
      GET DIAGNOSTICS n = ROW_COUNT;
    EXCEPTION WHEN OTHERS THEN n := 0;
    END;
    IF n > 0 THEN found := found || format('%s: deletes %s row(s)', t, n); END IF;
  END LOOP;
  RETURN array_to_string(found, '; ');
END $$;
GRANT EXECUTE ON FUNCTION rls_test.leaks_into(uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- School B users, every role, against school A
-- ---------------------------------------------------------------------------

SELECT rls_test.act('b_admin', 'b', '["school_admin"]') \gset
SELECT rls_test.is('School Admin of B: no table of school A can be read, changed or deleted', rls_test.leaks_into(rls_test.id('a')), '');
SELECT rls_test.act('b_teacher', 'b', '["teacher"]') \gset
SELECT rls_test.is('teacher of B: no table of school A can be read, changed or deleted', rls_test.leaks_into(rls_test.id('a')), '');
SELECT rls_test.act('b_student', 'b', '["student"]') \gset
SELECT rls_test.is('student of B: no table of school A can be read, changed or deleted', rls_test.leaks_into(rls_test.id('a')), '');
SELECT rls_test.act('b_parent', 'b', '["parent"]') \gset
SELECT rls_test.is('parent of B: no table of school A can be read, changed or deleted', rls_test.leaks_into(rls_test.id('a')), '');
SELECT rls_test.act('b_admin', 'b', '["school_admin","teacher","student","parent"]') \gset
SELECT rls_test.is('a B token claiming every role: still nothing of school A', rls_test.leaks_into(rls_test.id('a')), '');

-- A school A user whose token names school B (stale or forged): nothing of school A either,
-- because every rule goes by the school in the token.
SELECT rls_test.act('a_admin', 'b', '["school_admin"]') \gset
SELECT rls_test.is('School Admin of A with a token for B: no table of school A is reached', rls_test.leaks_into(rls_test.id('a')), '');
SELECT rls_test.act('a_teacher', 'b', '["teacher"]') \gset
SELECT rls_test.is('teacher of A with a token for B: no table of school A is reached', rls_test.leaks_into(rls_test.id('a')), '');

-- A token with no school at all.
SELECT rls_test.owner() \gset
SELECT set_config('request.jwt.claims', '{"sub":"b0400000-0b04-4b04-8b04-000000000001","role":"authenticated","app_roles":["school_admin"]}', true) \gset
SET LOCAL ROLE authenticated;
SELECT rls_test.is('a token with no school: no table of school A is reached', rls_test.leaks_into(rls_test.id('a')), '');

-- Control: the check does find rows when they are there (so a pass above means something).
SELECT rls_test.owner() \gset
SELECT rls_test.is('control: the table owner reaches school A rows', (rls_test.leaks_into(rls_test.id('a')) <> '')::text, 'true');

\echo 'All NF-04b every-table isolation tests passed. Rolling back.'
ROLLBACK;
