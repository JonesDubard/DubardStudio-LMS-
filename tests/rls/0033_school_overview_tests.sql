-- Tests for 0033 (US-038): the School Admin overview (counts + setup progress), and who may call it.
-- Run on a database with 0001-0033 applied; rolled back at the end.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f tests/rls/0033_school_overview_tests.sql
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

-- The four steps of a setup report in order: branding|academic_setup|first_teacher_invited|first_lesson_published
CREATE FUNCTION rls_test.st(report jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(s ->> 'state', '|' ORDER BY ord) FROM jsonb_array_elements(report -> 'steps') WITH ORDINALITY AS e(s, ord)
$$;

-- One count from the overview, e.g. rls_test.count('teachers').
CREATE FUNCTION rls_test.count(k text) RETURNS text LANGUAGE sql AS $$
  SELECT public.my_school_overview() -> 'counts' ->> k
$$;

CREATE FUNCTION rls_test.claims(uid uuid, tenant uuid, roles text) RETURNS text LANGUAGE sql AS $$
  SELECT jsonb_strip_nulls(jsonb_build_object('sub', uid, 'role', 'authenticated', 'tenant_id', tenant,
                                              'app_roles', roles::jsonb))::text
$$;

-- Insert one row, filling every required column that has no default, so the test does not depend on
-- columns it does not care about. uuid columns must be given.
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

-- A class, subject, class-subject link and course for a school (lessons and assignments need a course).
CREATE FUNCTION rls_test.make_course(t uuid) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE cl uuid; su uuid; cs uuid; co uuid;
BEGIN
  cl := rls_test.put('classes', jsonb_build_object('tenant_id', t));
  su := rls_test.put('subjects', jsonb_build_object('tenant_id', t));
  cs := rls_test.put('class_subjects', jsonb_build_object('tenant_id', t, 'class_id', cl, 'subject_id', su));
  co := rls_test.put('courses', jsonb_build_object('tenant_id', t, 'class_subject_id', cs,
          'term_id', (SELECT id FROM public.terms WHERE tenant_id = t ORDER BY sequence LIMIT 1)));
  RETURN co;
END $$;

CREATE FUNCTION rls_test.make_lesson(t uuid, course uuid, lesson_status text, creator uuid) RETURNS uuid LANGUAGE sql AS $$
  SELECT rls_test.put('lessons', jsonb_build_object('tenant_id', t, 'course_id', course, 'status', lesson_status,
                                                    'created_by', creator, 'published_at', CASE WHEN lesson_status = 'published' THEN now() END))
$$;

CREATE FUNCTION rls_test.make_assessment(t uuid, course uuid, kind text, st text, creator uuid) RETURNS uuid LANGUAGE sql AS $$
  SELECT rls_test.put('assessments', jsonb_build_object('tenant_id', t, 'course_id', course, 'type', kind, 'status', st,
                                                        'created_by', creator, 'max_score', 10,
                                                        'published_at', CASE WHEN st = 'published' THEN now() END))
$$;

GRANT USAGE ON SCHEMA rls_test TO service_role, authenticated, anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO service_role, authenticated, anon;
GRANT SELECT ON rls_test.ids TO service_role, authenticated, anon;

-- ---------------------------------------------------------------------------
-- Two schools, created the way the platform creates them
--   A: admins adm1 and adm2 (adm2 is also a teacher), teachers t1, t2 (membership suspended) and
--      t3 (profile suspended), students s1-s3, s4 (membership removed), s5 (invited), parent p1,
--      and adm3, an admin who is removed later in the test.
--   B: admin b1, teacher bt1, students bs1 and bs2.
-- ---------------------------------------------------------------------------

INSERT INTO auth.users (id, email) VALUES
  ('f3800000-0a38-4a38-8a38-000000000001', 'pa38@test'),
  ('a3800000-0a38-4a38-8a38-000000000001', 'adm1-a@test'),
  ('a3800000-0a38-4a38-8a38-000000000002', 'adm2-a@test'),
  ('a3800000-0a38-4a38-8a38-000000000003', 'adm3-a@test'),
  ('a3800000-0a38-4a38-8a38-000000000011', 't1-a@test'),
  ('a3800000-0a38-4a38-8a38-000000000012', 't2-a@test'),
  ('a3800000-0a38-4a38-8a38-000000000013', 't3-a@test'),
  ('a3800000-0a38-4a38-8a38-000000000021', 's1-a@test'),
  ('a3800000-0a38-4a38-8a38-000000000022', 's2-a@test'),
  ('a3800000-0a38-4a38-8a38-000000000023', 's3-a@test'),
  ('a3800000-0a38-4a38-8a38-000000000024', 's4-a@test'),
  ('a3800000-0a38-4a38-8a38-000000000025', 's5-a@test'),
  ('a3800000-0a38-4a38-8a38-000000000031', 'p1-a@test'),
  ('b3800000-0a38-4a38-8a38-000000000001', 'b1-b@test'),
  ('b3800000-0a38-4a38-8a38-000000000002', 'bt1-b@test'),
  ('b3800000-0a38-4a38-8a38-000000000003', 'bs1-b@test'),
  ('b3800000-0a38-4a38-8a38-000000000004', 'bs2-b@test');
INSERT INTO public.platform_admins (id, full_name, email, is_active)
VALUES ('f3800000-0a38-4a38-8a38-000000000001', 'PA', 'pa38@test', true);

SET LOCAL ROLE service_role;
SELECT public.provision_tenant('School A', 't38-a', 'Ama', 'ama@t38a.test', 'f3800000-0a38-4a38-8a38-000000000001');
SELECT public.provision_tenant('School B', 't38-b', 'Bo',  'bo@t38b.test',  'f3800000-0a38-4a38-8a38-000000000001');
RESET ROLE;

INSERT INTO rls_test.ids SELECT 'a', id FROM public.tenants WHERE subdomain = 't38-a';
INSERT INTO rls_test.ids SELECT 'b', id FROM public.tenants WHERE subdomain = 't38-b';

INSERT INTO public.profiles (id, tenant_id, full_name, email)
SELECT u.id, CASE WHEN u.id::text LIKE 'a%' THEN rls_test.id('a') ELSE rls_test.id('b') END, u.email, u.email
FROM auth.users u WHERE u.id::text ~ '^[ab]3800000-0a38-4a38-8a38-'
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.memberships (tenant_id, profile_id, role) VALUES
  (rls_test.id('a'), 'a3800000-0a38-4a38-8a38-000000000001', 'school_admin'),
  (rls_test.id('a'), 'a3800000-0a38-4a38-8a38-000000000002', 'school_admin'),
  (rls_test.id('a'), 'a3800000-0a38-4a38-8a38-000000000002', 'teacher'),
  (rls_test.id('a'), 'a3800000-0a38-4a38-8a38-000000000003', 'school_admin'),
  (rls_test.id('a'), 'a3800000-0a38-4a38-8a38-000000000011', 'teacher'),
  (rls_test.id('a'), 'a3800000-0a38-4a38-8a38-000000000012', 'teacher'),
  (rls_test.id('a'), 'a3800000-0a38-4a38-8a38-000000000013', 'teacher'),
  (rls_test.id('a'), 'a3800000-0a38-4a38-8a38-000000000021', 'student'),
  (rls_test.id('a'), 'a3800000-0a38-4a38-8a38-000000000022', 'student'),
  (rls_test.id('a'), 'a3800000-0a38-4a38-8a38-000000000023', 'student'),
  (rls_test.id('a'), 'a3800000-0a38-4a38-8a38-000000000024', 'student'),
  (rls_test.id('a'), 'a3800000-0a38-4a38-8a38-000000000025', 'student'),
  (rls_test.id('a'), 'a3800000-0a38-4a38-8a38-000000000031', 'parent'),
  (rls_test.id('b'), 'b3800000-0a38-4a38-8a38-000000000001', 'school_admin'),
  (rls_test.id('b'), 'b3800000-0a38-4a38-8a38-000000000002', 'teacher'),
  (rls_test.id('b'), 'b3800000-0a38-4a38-8a38-000000000003', 'student'),
  (rls_test.id('b'), 'b3800000-0a38-4a38-8a38-000000000004', 'student');

-- People who must not be counted.
UPDATE public.memberships SET status = 'suspended' WHERE profile_id = 'a3800000-0a38-4a38-8a38-000000000012';
UPDATE public.profiles    SET status = 'suspended' WHERE id         = 'a3800000-0a38-4a38-8a38-000000000013';
UPDATE public.memberships SET status = 'removed'   WHERE profile_id = 'a3800000-0a38-4a38-8a38-000000000024';
UPDATE public.memberships SET status = 'invited'   WHERE profile_id = 'a3800000-0a38-4a38-8a38-000000000025';

-- Lessons and assessments. A: 2 published lessons (+ a draft and an archived one); 2 published assignments
-- (+ a draft assignment and a published quiz). B: 1 published lesson and 1 published assignment.
\o /dev/null
SELECT rls_test.make_course(rls_test.id('a')) AS course_a \gset
SELECT rls_test.make_course(rls_test.id('b')) AS course_b \gset
SELECT rls_test.make_lesson(rls_test.id('a'), :'course_a', 'published', 'a3800000-0a38-4a38-8a38-000000000011');
SELECT rls_test.make_lesson(rls_test.id('a'), :'course_a', 'published', 'a3800000-0a38-4a38-8a38-000000000011');
SELECT rls_test.make_lesson(rls_test.id('a'), :'course_a', 'draft',     'a3800000-0a38-4a38-8a38-000000000011');
SELECT rls_test.make_lesson(rls_test.id('a'), :'course_a', 'archived',  'a3800000-0a38-4a38-8a38-000000000011');
SELECT rls_test.make_assessment(rls_test.id('a'), :'course_a', 'assignment', 'published', 'a3800000-0a38-4a38-8a38-000000000011');
SELECT rls_test.make_assessment(rls_test.id('a'), :'course_a', 'assignment', 'published', 'a3800000-0a38-4a38-8a38-000000000011');
SELECT rls_test.make_assessment(rls_test.id('a'), :'course_a', 'assignment', 'draft',     'a3800000-0a38-4a38-8a38-000000000011');
SELECT rls_test.make_assessment(rls_test.id('a'), :'course_a', 'quiz',       'published', 'a3800000-0a38-4a38-8a38-000000000011');
SELECT rls_test.make_lesson(rls_test.id('b'), :'course_b', 'published', 'b3800000-0a38-4a38-8a38-000000000002');
SELECT rls_test.make_assessment(rls_test.id('b'), :'course_b', 'assignment', 'published', 'b3800000-0a38-4a38-8a38-000000000002');

\o

-- ---------------------------------------------------------------------------
-- School Admin A: the five counts and the setup progress
-- ---------------------------------------------------------------------------

SELECT set_config('request.jwt.claims', rls_test.claims('a3800000-0a38-4a38-8a38-000000000001', rls_test.id('a'), '["school_admin"]'), true);
SET LOCAL ROLE authenticated;

SELECT rls_test.is('the answer is the school, the counts and the setup, nothing else',
  (SELECT string_agg(k, ',' ORDER BY k) FROM jsonb_object_keys(public.my_school_overview()) k),
  'counts,setup,tenant_id');
SELECT rls_test.is('it is the admin''s own school', public.my_school_overview() ->> 'tenant_id', rls_test.id('a')::text);
SELECT rls_test.is('there are exactly five counts',
  (SELECT string_agg(k, ',' ORDER BY k) FROM jsonb_object_keys(public.my_school_overview() -> 'counts') k),
  'admins,assignments,published_lessons,students,teachers');
SELECT rls_test.is('teachers: active ones only (a teacher who is also an admin counts; suspended membership or profile does not)',
  rls_test.count('teachers'), '2');
SELECT rls_test.is('students: active ones only (removed and invited do not count)', rls_test.count('students'), '3');
SELECT rls_test.is('admins: all three, one person with two roles counted in each', rls_test.count('admins'), '3');
SELECT rls_test.is('published lessons: drafts and archived are not counted', rls_test.count('published_lessons'), '2');
SELECT rls_test.is('assignments: published assignments only (not drafts, not quizzes)', rls_test.count('assignments'), '2');
SELECT rls_test.is('every count is a number',
  (SELECT bool_and(jsonb_typeof(v) = 'number')::text FROM jsonb_each(public.my_school_overview() -> 'counts') e(k, v)), 'true');

SELECT rls_test.is('the setup progress is the same as my_school_setup()',
  ((public.my_school_overview() -> 'setup') = public.my_school_setup())::text, 'true');
SELECT rls_test.is('the setup has the status and all four steps',
  (public.my_school_overview() -> 'setup' ->> 'onboarding_status') || ' ' || jsonb_array_length(public.my_school_overview() -> 'setup' -> 'steps'),
  'in_progress 4');
SELECT rls_test.is('the setup steps show what has been done: academic setup and the first lesson',
  rls_test.st(public.my_school_overview() -> 'setup'), 'to_do|done|to_do|done');
RESET ROLE;

-- Counts follow the data, straight away.
-- Changes made here are made by the database owner, not by the signed-in admin: clear the claims, or the
-- lesson and assessment triggers would treat them as a user back-dating published_at.
SELECT set_config('request.jwt.claims', '', true);
UPDATE public.lessons SET status = 'published', published_at = now()
WHERE tenant_id = rls_test.id('a') AND status = 'draft';
UPDATE public.assessments SET status = 'published', published_at = now()
WHERE tenant_id = rls_test.id('a') AND type = 'assignment' AND status = 'draft';
UPDATE public.memberships SET status = 'active' WHERE profile_id = 'a3800000-0a38-4a38-8a38-000000000012';
SELECT set_config('request.jwt.claims', rls_test.claims('a3800000-0a38-4a38-8a38-000000000001', rls_test.id('a'), '["school_admin"]'), true);
SET LOCAL ROLE authenticated;
SELECT rls_test.is('a published draft lesson is counted at once', rls_test.count('published_lessons'), '3');
SELECT rls_test.is('a published draft assignment is counted at once', rls_test.count('assignments'), '3');
SELECT rls_test.is('a reactivated teacher is counted at once', rls_test.count('teachers'), '3');
RESET ROLE;

-- ---------------------------------------------------------------------------
-- School Admin B: only school B's numbers
-- ---------------------------------------------------------------------------

SELECT set_config('request.jwt.claims', rls_test.claims('b3800000-0a38-4a38-8a38-000000000001', rls_test.id('b'), '["school_admin"]'), true);
SET LOCAL ROLE authenticated;
SELECT rls_test.is('admin B gets school B', public.my_school_overview() ->> 'tenant_id', rls_test.id('b')::text);
SELECT rls_test.is('admin B: teachers, students, admins',
  rls_test.count('teachers') || ',' || rls_test.count('students') || ',' || rls_test.count('admins'), '1,2,1');
SELECT rls_test.is('admin B: published lessons and assignments (none of school A''s)',
  rls_test.count('published_lessons') || ',' || rls_test.count('assignments'), '1,1');
SELECT rls_test.is('admin B''s setup is school B''s own',
  public.my_school_overview() -> 'setup' ->> 'tenant_id', rls_test.id('b')::text);
RESET ROLE;

-- ---------------------------------------------------------------------------
-- Everyone else is refused
-- ---------------------------------------------------------------------------

-- Admin B with a token that names school A: the database says admin B is not an admin of A.
SELECT set_config('request.jwt.claims', rls_test.claims('b3800000-0a38-4a38-8a38-000000000001', rls_test.id('a'), '["school_admin"]'), true);
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('another school''s admin cannot read school A, even with a token that names it',
  'SELECT public.my_school_overview()', 'not_school_admin');
RESET ROLE;

SELECT set_config('request.jwt.claims', rls_test.claims('a3800000-0a38-4a38-8a38-000000000011', rls_test.id('a'), '["teacher"]'), true);
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('a teacher of the same school is refused', 'SELECT public.my_school_overview()', 'not_school_admin');
RESET ROLE;

SELECT set_config('request.jwt.claims', rls_test.claims('a3800000-0a38-4a38-8a38-000000000011', rls_test.id('a'), '["teacher","school_admin"]'), true);
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('a teacher whose token claims school_admin is refused (the database is checked, not the token)',
  'SELECT public.my_school_overview()', 'not_school_admin');
RESET ROLE;

SELECT set_config('request.jwt.claims', rls_test.claims('b3800000-0a38-4a38-8a38-000000000002', rls_test.id('b'), '["teacher"]'), true);
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('a teacher of another school is refused', 'SELECT public.my_school_overview()', 'not_school_admin');
RESET ROLE;

SELECT set_config('request.jwt.claims', rls_test.claims('a3800000-0a38-4a38-8a38-000000000021', rls_test.id('a'), '["student"]'), true);
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('a student is refused', 'SELECT public.my_school_overview()', 'not_school_admin');
RESET ROLE;

SELECT set_config('request.jwt.claims', rls_test.claims('a3800000-0a38-4a38-8a38-000000000031', rls_test.id('a'), '["parent"]'), true);
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('a parent is refused', 'SELECT public.my_school_overview()', 'not_school_admin');
RESET ROLE;

SELECT set_config('request.jwt.claims', rls_test.claims('f3800000-0a38-4a38-8a38-000000000001', NULL, '["platform_admin"]'), true);
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('a Platform Admin has no school, so is refused', 'SELECT public.my_school_overview()', 'not_school_admin');
RESET ROLE;

-- A removed admin whose token (valid for up to an hour) still says school_admin.
SELECT set_config('request.jwt.claims', rls_test.claims('a3800000-0a38-4a38-8a38-000000000003', rls_test.id('a'), '["school_admin"]'), true);
SET LOCAL ROLE authenticated;
SELECT rls_test.is('admin 3 can read while still an admin', rls_test.count('admins'), '3');
RESET ROLE;
SELECT set_config('request.jwt.claims', '', true);
UPDATE public.memberships SET status = 'removed' WHERE profile_id = 'a3800000-0a38-4a38-8a38-000000000003';
SELECT set_config('request.jwt.claims', rls_test.claims('a3800000-0a38-4a38-8a38-000000000003', rls_test.id('a'), '["school_admin"]'), true);
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('a removed admin is refused straight away, although the token is still valid',
  'SELECT public.my_school_overview()', 'not_school_admin');
RESET ROLE;

-- No token, or no user.
SELECT set_config('request.jwt.claims', '', true);
SET LOCAL ROLE anon;
SELECT rls_test.refused('someone who is not signed in cannot call it', 'SELECT public.my_school_overview()', 'permission denied');
RESET ROLE;
SELECT set_config('request.jwt.claims', rls_test.claims('a3800000-0a38-4a38-8a38-000000000001', rls_test.id('a'), '["school_admin"]'), true);
SET LOCAL ROLE anon;
SELECT rls_test.refused('the anon role cannot call it even with an admin''s token', 'SELECT public.my_school_overview()', 'permission denied');
RESET ROLE;

SELECT rls_test.is('anon has no execute right on it, signed-in users do',
  has_function_privilege('anon', 'public.my_school_overview()', 'EXECUTE')::text || ','
  || has_function_privilege('authenticated', 'public.my_school_overview()', 'EXECUTE')::text,
  'false,true');

\echo 'All 0033 tests passed. Rolling back.'
ROLLBACK;