-- Tests for 0056: School Admin Lesson Check progress.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f tests/rls/0056_school_admin_progress_tests.sql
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
CREATE TABLE rls_test.ids (name text PRIMARY KEY, id uuid NOT NULL);
CREATE FUNCTION rls_test.id(n text) RETURNS uuid LANGUAGE sql AS $$ SELECT id FROM rls_test.ids WHERE name = n $$;
CREATE FUNCTION rls_test.name_it(n text, i uuid) RETURNS uuid LANGUAGE sql AS $$
  INSERT INTO rls_test.ids VALUES (n, i) RETURNING id
$$;
GRANT USAGE ON SCHEMA rls_test TO service_role, authenticated, anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO service_role, authenticated, anon;
GRANT SELECT ON rls_test.ids TO service_role, authenticated, anon;

INSERT INTO auth.users (id, email) VALUES
  ('f5600000-0a56-4a56-8a56-000000000001', 'pa56@test'),
  ('a5600000-0a56-4a56-8a56-000000000001', 'adm1-a56@test'),
  ('a5600000-0a56-4a56-8a56-000000000011', 't1-a56@test'),
  ('a5600000-0a56-4a56-8a56-000000000021', 's1-a56@test'),
  ('b5600000-0a56-4a56-8a56-000000000001', 'adm1-b56@test'),
  ('b5600000-0a56-4a56-8a56-000000000011', 'bt1-b56@test'),
  ('b5600000-0a56-4a56-8a56-000000000021', 'bs1-b56@test');
INSERT INTO public.platform_admins (id, full_name, email, is_active)
VALUES ('f5600000-0a56-4a56-8a56-000000000001', 'PA', 'pa56@test', true);

SET LOCAL ROLE service_role;
SELECT public.provision_tenant('Progress School A', 't56-a', 'Ama', 'ama@t56a.test', 'f5600000-0a56-4a56-8a56-000000000001');
SELECT public.provision_tenant('Progress School B', 't56-b', 'Bo', 'bo@t56b.test', 'f5600000-0a56-4a56-8a56-000000000001');
RESET ROLE;

INSERT INTO rls_test.ids SELECT 'a', id FROM public.tenants WHERE subdomain = 't56-a';
INSERT INTO rls_test.ids SELECT 'b', id FROM public.tenants WHERE subdomain = 't56-b';
INSERT INTO rls_test.ids
SELECT split_part(split_part(u.email, '@', 1), '-', 1), u.id
FROM auth.users u
WHERE u.id::text ~ '^[ab]5600000-0a56-4a56-8a56-'
  AND u.email NOT LIKE 'adm1-%';
SELECT rls_test.name_it('admin_a', 'a5600000-0a56-4a56-8a56-000000000001');
SELECT rls_test.name_it('admin_b', 'b5600000-0a56-4a56-8a56-000000000001');

INSERT INTO public.profiles (id, tenant_id, full_name, email, login_handle)
SELECT u.id,
       CASE WHEN u.id::text LIKE 'a%' THEN rls_test.id('a') ELSE rls_test.id('b') END,
       u.email, u.email,
       CASE split_part(split_part(u.email, '@', 1), '-', 1)
         WHEN 's1' THEN 't56-a-s-1' WHEN 'bs1' THEN 't56-b-s-1' END
FROM auth.users u WHERE u.id::text ~ '^[ab]5600000-0a56-4a56-8a56-'
ON CONFLICT (id) DO UPDATE SET login_handle = EXCLUDED.login_handle, tenant_id = EXCLUDED.tenant_id;

INSERT INTO public.memberships (tenant_id, profile_id, role, status) VALUES
  (rls_test.id('a'), rls_test.id('admin_a'), 'school_admin', 'active'),
  (rls_test.id('b'), rls_test.id('admin_b'), 'school_admin', 'active');
INSERT INTO public.memberships (tenant_id, profile_id, role, status)
SELECT CASE WHEN i.name LIKE 'b%' THEN rls_test.id('b') ELSE rls_test.id('a') END, i.id,
       (CASE substr(regexp_replace(i.name, '^b', ''), 1, 1)
          WHEN 't' THEN 'teacher' ELSE 'student' END)::public.user_role,
       'active'
FROM rls_test.ids i WHERE i.name ~ '^b?[ts][0-9]$';

INSERT INTO public.classes (id, tenant_id, name) VALUES
  ('a5600000-0a56-4a56-8a56-000000000101', rls_test.id('a'), 'Class 1'),
  ('a5600000-0a56-4a56-8a56-000000000102', rls_test.id('a'), 'Class 2'),
  ('b5600000-0a56-4a56-8a56-000000000101', rls_test.id('b'), 'B class');
INSERT INTO public.subjects (id, tenant_id, name) VALUES
  ('a5600000-0a56-4a56-8a56-000000000201', rls_test.id('a'), 'Maths'),
  ('a5600000-0a56-4a56-8a56-000000000202', rls_test.id('a'), 'English'),
  ('b5600000-0a56-4a56-8a56-000000000201', rls_test.id('b'), 'B subject');
INSERT INTO public.class_subjects (id, tenant_id, class_id, subject_id) VALUES
  ('a5600000-0a56-4a56-8a56-000000000301', rls_test.id('a'),
   'a5600000-0a56-4a56-8a56-000000000101', 'a5600000-0a56-4a56-8a56-000000000201'),
  ('a5600000-0a56-4a56-8a56-000000000302', rls_test.id('a'),
   'a5600000-0a56-4a56-8a56-000000000102', 'a5600000-0a56-4a56-8a56-000000000202'),
  ('b5600000-0a56-4a56-8a56-000000000301', rls_test.id('b'),
   'b5600000-0a56-4a56-8a56-000000000101', 'b5600000-0a56-4a56-8a56-000000000201');

SELECT rls_test.name_it('C1', 'a5600000-0a56-4a56-8a56-000000000101');
SELECT rls_test.name_it('C2', 'a5600000-0a56-4a56-8a56-000000000102');
SELECT rls_test.name_it('Su1', 'a5600000-0a56-4a56-8a56-000000000201');
SELECT rls_test.name_it('CS1', 'a5600000-0a56-4a56-8a56-000000000301');
SELECT rls_test.name_it('CS2', 'a5600000-0a56-4a56-8a56-000000000302');
SELECT rls_test.name_it('T1', (SELECT id FROM public.terms WHERE tenant_id = rls_test.id('a') ORDER BY start_date LIMIT 1));
SELECT rls_test.name_it('Y1', (SELECT academic_year_id FROM public.terms WHERE id = rls_test.id('T1')));
SELECT rls_test.name_it('TB', (SELECT id FROM public.terms WHERE tenant_id = rls_test.id('b') ORDER BY start_date LIMIT 1));
SELECT rls_test.name_it('YB', (SELECT academic_year_id FROM public.terms WHERE id = rls_test.id('TB')));

INSERT INTO public.courses (id, tenant_id, name, class_subject_id, term_id) VALUES
  ('a5600000-0a56-4a56-8a56-000000000401', rls_test.id('a'), 'Maths C1', rls_test.id('CS1'), rls_test.id('T1')),
  ('a5600000-0a56-4a56-8a56-000000000402', rls_test.id('a'), 'English C2', rls_test.id('CS2'), rls_test.id('T1')),
  ('b5600000-0a56-4a56-8a56-000000000401', rls_test.id('b'), 'B course',
   'b5600000-0a56-4a56-8a56-000000000301', rls_test.id('TB'));
SELECT rls_test.name_it('co1', 'a5600000-0a56-4a56-8a56-000000000401');
SELECT rls_test.name_it('co2', 'a5600000-0a56-4a56-8a56-000000000402');

INSERT INTO public.teacher_assignments (tenant_id, teacher_id, class_subject_id) VALUES
  (rls_test.id('a'), rls_test.id('t1'), rls_test.id('CS1')),
  (rls_test.id('b'), rls_test.id('bt1'), 'b5600000-0a56-4a56-8a56-000000000301');
INSERT INTO public.enrollments (tenant_id, student_id, class_id, academic_year_id, status) VALUES
  (rls_test.id('a'), rls_test.id('s1'), rls_test.id('C1'), rls_test.id('Y1'), 'active'),
  (rls_test.id('b'), rls_test.id('bs1'), 'b5600000-0a56-4a56-8a56-000000000101', rls_test.id('YB'), 'active');

INSERT INTO public.lessons (id, tenant_id, course_id, title, status, published_at, created_by, learning_objective) VALUES
  ('a5600000-0a56-4a56-8a56-000000000501', rls_test.id('a'), rls_test.id('co1'), 'Checked lesson', 'published', now(), rls_test.id('t1'), 'Add fractions'),
  ('a5600000-0a56-4a56-8a56-000000000502', rls_test.id('a'), rls_test.id('co1'), 'Plain lesson', 'published', now(), rls_test.id('t1'), NULL),
  ('a5600000-0a56-4a56-8a56-000000000503', rls_test.id('a'), rls_test.id('co2'), 'English lesson', 'published', now(), rls_test.id('t1'), NULL),
  ('b5600000-0a56-4a56-8a56-000000000501', rls_test.id('b'), 'b5600000-0a56-4a56-8a56-000000000401', 'B lesson', 'published', now(), rls_test.id('bt1'), NULL);

SELECT rls_test.act('s1', 'a', '["student"]');
INSERT INTO public.lesson_views (tenant_id, student_id, lesson_id)
VALUES (rls_test.id('a'), rls_test.id('s1'), 'a5600000-0a56-4a56-8a56-000000000502');
SELECT rls_test.owner();

SELECT rls_test.act('t1', 'a', '["teacher"]');
SELECT rls_test.refused('a teacher cannot read school admin progress',
  $q$SELECT public.school_admin_lesson_check_progress(NULL, NULL, NULL)$q$,
  'not_school_admin');
SELECT rls_test.act('s1', 'a', '["student"]');
SELECT rls_test.refused('a student cannot read school admin progress',
  $q$SELECT public.school_admin_lesson_check_progress(NULL, NULL, NULL)$q$,
  'not_school_admin');

SELECT rls_test.act('admin_a', 'a', '["school_admin"]');
SELECT rls_test.is('school A admin sees only school A published lesson rows',
  (SELECT count(*)::text FROM jsonb_array_elements(public.school_admin_lesson_check_progress(NULL, NULL, NULL) -> 'rows')),
  '2');
SELECT rls_test.is('a viewed lesson with no check is completed',
  (SELECT r ->> 'status'
   FROM jsonb_array_elements(public.school_admin_lesson_check_progress(NULL, NULL, NULL) -> 'rows') r
   WHERE r ->> 'lesson_title' = 'Plain lesson'),
  'completed');
SELECT rls_test.is('class filter keeps only Class 1 rows',
  (SELECT count(*)::text FROM jsonb_array_elements(
     public.school_admin_lesson_check_progress(rls_test.id('C1'), NULL, NULL) -> 'rows')),
  '2');
SELECT rls_test.is('subject filter for English returns no Class 1 maths rows',
  (SELECT count(*)::text FROM jsonb_array_elements(
     public.school_admin_lesson_check_progress(NULL, 'a5600000-0a56-4a56-8a56-000000000202', NULL) -> 'rows')),
  '0');
SELECT rls_test.is('login id comes from login_handle',
  (SELECT r ->> 'login_handle'
   FROM jsonb_array_elements(public.school_admin_lesson_check_progress(NULL, NULL, NULL) -> 'rows') r
   LIMIT 1),
  't56-a-s-1');

SELECT rls_test.act('admin_b', 'b', '["school_admin"]');
SELECT rls_test.is('school B admin does not see school A rows',
  (SELECT count(*)::text FROM jsonb_array_elements(public.school_admin_lesson_check_progress(NULL, NULL, NULL) -> 'rows') r
   WHERE r ->> 'lesson_title' <> 'B lesson'),
  '0');

\echo 'All 0056 tests passed. Rolling back.'
ROLLBACK;
