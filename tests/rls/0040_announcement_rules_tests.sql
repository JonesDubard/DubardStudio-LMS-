-- Tests for 0040: who reads and changes announcements (audience and author in the database).
-- Rolled back at the end.
\pset tuples_only on
\pset format unaligned

BEGIN;

CREATE SCHEMA rls_test;

CREATE FUNCTION rls_test.eq(label text, got bigint, want bigint) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  IF got IS DISTINCT FROM want THEN
    RAISE EXCEPTION 'FAIL - % (got %, want %)', label, got, want;
  END IF;
  RAISE NOTICE 'ok - %', label;
END $$;

-- The statement must fail (any error), or change no row when want_text = 'no rows'.
CREATE FUNCTION rls_test.refused(label text, stmt text) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
  n bigint;
BEGIN
  BEGIN
    EXECUTE stmt;
    GET DIAGNOSTICS n = ROW_COUNT;
  EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'ok - % (refused: %)', label, SQLERRM;
    RETURN;
  END;
  IF n = 0 THEN
    RAISE NOTICE 'ok - % (no row changed)', label;
    RETURN;
  END IF;
  RAISE EXCEPTION 'FAIL - % (was allowed, % rows)', label, n;
END $$;

CREATE FUNCTION rls_test.as_user(uid uuid) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
  claims jsonb := public.custom_access_token_hook(jsonb_build_object(
    'user_id', uid, 'claims', jsonb_build_object('sub', uid, 'role', 'authenticated')))->'claims';
BEGIN
  PERFORM set_config('request.jwt.claims', claims::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';
END $$;

GRANT USAGE ON SCHEMA rls_test TO anon, authenticated, service_role;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Data. School A: admin, two teachers, two students, a parent; JSS 1 and JSS 2 with
-- Maths in both. School B: an admin, a teacher and a class.
-- ---------------------------------------------------------------------------
INSERT INTO auth.users (id, email) VALUES
  ('a4000000-0000-0000-0000-000000000001', 'admin40@test.org'),
  ('a4000000-0000-0000-0000-000000000002', 'teach1-40@test.org'),
  ('a4000000-0000-0000-0000-000000000003', 'teach2-40@test.org'),
  ('a4000000-0000-0000-0000-000000000004', 'stud1-40@test.org'),
  ('a4000000-0000-0000-0000-000000000005', 'stud2-40@test.org'),
  ('a4000000-0000-0000-0000-000000000006', 'parent40@test.org'),
  ('b4000000-0000-0000-0000-000000000001', 'adminb40@test.org'),
  ('b4000000-0000-0000-0000-000000000002', 'teachb40@test.org');

INSERT INTO public.tenants (id, name, subdomain, subscription_status, contact_name, contact_email) VALUES
  ('a4000000-0000-0000-0000-000000000000', 'Assign School', 'assign-school40', 'active', 'A', 'a@school.org'),
  ('b4000000-0000-0000-0000-000000000000', 'Other School',  'other-school40',  'active', 'B', 'b@school.org');

INSERT INTO public.profiles (id, tenant_id, full_name, email) VALUES
  ('a4000000-0000-0000-0000-000000000001', 'a4000000-0000-0000-0000-000000000000', 'Admin',    'admin40@test.org'),
  ('a4000000-0000-0000-0000-000000000002', 'a4000000-0000-0000-0000-000000000000', 'Teach 1',  'teach1-40@test.org'),
  ('a4000000-0000-0000-0000-000000000003', 'a4000000-0000-0000-0000-000000000000', 'Teach 2',  'teach2-40@test.org'),
  ('a4000000-0000-0000-0000-000000000004', 'a4000000-0000-0000-0000-000000000000', 'Stud 1',   'stud1-40@test.org'),
  ('a4000000-0000-0000-0000-000000000005', 'a4000000-0000-0000-0000-000000000000', 'Stud 2',   'stud2-40@test.org'),
  ('a4000000-0000-0000-0000-000000000006', 'a4000000-0000-0000-0000-000000000000', 'Parent',   'parent40@test.org'),
  ('b4000000-0000-0000-0000-000000000001', 'b4000000-0000-0000-0000-000000000000', 'Admin B',  'adminb40@test.org'),
  ('b4000000-0000-0000-0000-000000000002', 'b4000000-0000-0000-0000-000000000000', 'Teach B',  'teachb40@test.org');

INSERT INTO public.memberships (tenant_id, profile_id, role, status) VALUES
  ('a4000000-0000-0000-0000-000000000000', 'a4000000-0000-0000-0000-000000000001', 'school_admin', 'active'),
  ('a4000000-0000-0000-0000-000000000000', 'a4000000-0000-0000-0000-000000000002', 'teacher', 'active'),
  ('a4000000-0000-0000-0000-000000000000', 'a4000000-0000-0000-0000-000000000003', 'teacher', 'active'),
  ('a4000000-0000-0000-0000-000000000000', 'a4000000-0000-0000-0000-000000000004', 'student', 'active'),
  ('a4000000-0000-0000-0000-000000000000', 'a4000000-0000-0000-0000-000000000005', 'student', 'active'),
  ('a4000000-0000-0000-0000-000000000000', 'a4000000-0000-0000-0000-000000000006', 'parent', 'active'),
  ('b4000000-0000-0000-0000-000000000000', 'b4000000-0000-0000-0000-000000000001', 'school_admin', 'active'),
  ('b4000000-0000-0000-0000-000000000000', 'b4000000-0000-0000-0000-000000000002', 'teacher', 'active');

INSERT INTO public.academic_years (id, tenant_id, name, start_date, end_date, is_current) VALUES
  ('a4000000-0000-0000-0000-0000000000a1', 'a4000000-0000-0000-0000-000000000000', '2026/27', '2026-09-01', '2027-07-31', true),
  ('b4000000-0000-0000-0000-0000000000a1', 'b4000000-0000-0000-0000-000000000000', '2026/27', '2026-09-01', '2027-07-31', true);
INSERT INTO public.classes (id, tenant_id, name) VALUES
  ('a4000000-0000-0000-0000-0000000000c1', 'a4000000-0000-0000-0000-000000000000', 'JSS 1'),
  ('a4000000-0000-0000-0000-0000000000c2', 'a4000000-0000-0000-0000-000000000000', 'JSS 2'),
  ('b4000000-0000-0000-0000-0000000000c1', 'b4000000-0000-0000-0000-000000000000', 'B Class');
INSERT INTO public.subjects (id, tenant_id, name) VALUES
  ('a4000000-0000-0000-0000-0000000000d1', 'a4000000-0000-0000-0000-000000000000', 'Maths'),
  ('b4000000-0000-0000-0000-0000000000d1', 'b4000000-0000-0000-0000-000000000000', 'Maths');
INSERT INTO public.class_subjects (id, tenant_id, class_id, subject_id) VALUES
  ('a4000000-0000-0000-0000-0000000000e1', 'a4000000-0000-0000-0000-000000000000', 'a4000000-0000-0000-0000-0000000000c1', 'a4000000-0000-0000-0000-0000000000d1'),
  ('a4000000-0000-0000-0000-0000000000e2', 'a4000000-0000-0000-0000-000000000000', 'a4000000-0000-0000-0000-0000000000c2', 'a4000000-0000-0000-0000-0000000000d1'),
  ('b4000000-0000-0000-0000-0000000000e1', 'b4000000-0000-0000-0000-000000000000', 'b4000000-0000-0000-0000-0000000000c1', 'b4000000-0000-0000-0000-0000000000d1');


-- ---------------------------------------------------------------------------
-- Announcements in school A: one per audience by the admin, one by Teach 1 for teachers.
-- Ids: Admin ...001, Teach 1 ...002, Teach 2 ...003, Stud 1 ...004, Stud 2 ...005, Parent ...006
-- ---------------------------------------------------------------------------
SELECT rls_test.as_user('a4000000-0000-0000-0000-000000000001');
INSERT INTO public.announcements (id, tenant_id, title, content, author_id, audience) VALUES
  ('a4000000-0000-0000-0000-0000000000f1', 'a4000000-0000-0000-0000-000000000000', 'All',      'x', 'a4000000-0000-0000-0000-000000000001', 'all'),
  ('a4000000-0000-0000-0000-0000000000f2', 'a4000000-0000-0000-0000-000000000000', 'Teachers', 'x', 'a4000000-0000-0000-0000-000000000001', 'teachers'),
  ('a4000000-0000-0000-0000-0000000000f3', 'a4000000-0000-0000-0000-000000000000', 'Students', 'x', 'a4000000-0000-0000-0000-000000000001', 'students'),
  ('a4000000-0000-0000-0000-0000000000f4', 'a4000000-0000-0000-0000-000000000000', 'Parents',  'x', 'a4000000-0000-0000-0000-000000000001', 'parents');
SELECT rls_test.eq('admin: posts to every audience', (SELECT count(*) FROM public.announcements), 4);
SELECT rls_test.refused('admin: cannot post as someone else',
  $q$INSERT INTO public.announcements (tenant_id, title, content, author_id) VALUES
     ('a4000000-0000-0000-0000-000000000000', 'Fake', 'x', 'a4000000-0000-0000-0000-000000000002')$q$);
RESET ROLE;

SELECT rls_test.as_user('a4000000-0000-0000-0000-000000000002'); -- Teach 1
INSERT INTO public.announcements (id, tenant_id, title, content, author_id, audience) VALUES
  ('a4000000-0000-0000-0000-0000000000f5', 'a4000000-0000-0000-0000-000000000000', 'Staff meeting', 'x', 'a4000000-0000-0000-0000-000000000002', 'teachers');
SELECT rls_test.eq('teacher: sees all + teachers (3 admin/own, not students or parents)',
  (SELECT count(*) FROM public.announcements), 3);
SELECT rls_test.refused('teacher: cannot post as the admin',
  $q$INSERT INTO public.announcements (tenant_id, title, content, author_id) VALUES
     ('a4000000-0000-0000-0000-000000000000', 'Fake', 'x', 'a4000000-0000-0000-0000-000000000001')$q$);
SELECT rls_test.refused('teacher: cannot edit the admin''s announcement',
  $q$UPDATE public.announcements SET title = 'Hacked' WHERE id = 'a4000000-0000-0000-0000-0000000000f1'$q$);
SELECT rls_test.refused('teacher: cannot delete the admin''s announcement',
  $q$DELETE FROM public.announcements WHERE id = 'a4000000-0000-0000-0000-0000000000f2'$q$);
UPDATE public.announcements SET title = 'Staff meeting (moved)' WHERE id = 'a4000000-0000-0000-0000-0000000000f5';
SELECT rls_test.eq('teacher: edits their own', (SELECT count(*) FROM public.announcements WHERE title = 'Staff meeting (moved)'), 1);
SELECT rls_test.refused('teacher: cannot hand their announcement to someone else',
  $q$UPDATE public.announcements SET author_id = 'a4000000-0000-0000-0000-000000000003' WHERE id = 'a4000000-0000-0000-0000-0000000000f5'$q$);
RESET ROLE;

SELECT rls_test.as_user('a4000000-0000-0000-0000-000000000003'); -- Teach 2
SELECT rls_test.refused('another teacher: cannot delete Teach 1''s announcement',
  $q$DELETE FROM public.announcements WHERE id = 'a4000000-0000-0000-0000-0000000000f5'$q$);
RESET ROLE;

SELECT rls_test.as_user('a4000000-0000-0000-0000-000000000004'); -- Stud 1
SELECT rls_test.eq('student: sees only "all" and "students"', (SELECT count(*) FROM public.announcements), 2);
SELECT rls_test.eq('student: never sees a teachers-only announcement',
  (SELECT count(*) FROM public.announcements WHERE audience = 'teachers'), 0);
SELECT rls_test.refused('student: cannot post',
  $q$INSERT INTO public.announcements (tenant_id, title, content, author_id) VALUES
     ('a4000000-0000-0000-0000-000000000000', 'Hi', 'x', 'a4000000-0000-0000-0000-000000000004')$q$);
RESET ROLE;

SELECT rls_test.as_user('a4000000-0000-0000-0000-000000000006'); -- Parent
SELECT rls_test.eq('parent: sees only "all" and "parents"', (SELECT count(*) FROM public.announcements), 2);
RESET ROLE;

SELECT rls_test.as_user('b4000000-0000-0000-0000-000000000001'); -- Admin of school B
SELECT rls_test.eq('other school''s admin: sees none of school A''s', (SELECT count(*) FROM public.announcements), 0);
RESET ROLE;

SELECT rls_test.as_user('a4000000-0000-0000-0000-000000000001');
SELECT rls_test.eq('admin: sees all five', (SELECT count(*) FROM public.announcements), 5);
DELETE FROM public.announcements WHERE id = 'a4000000-0000-0000-0000-0000000000f5';
SELECT rls_test.eq('admin: can remove a teacher''s announcement', (SELECT count(*) FROM public.announcements), 4);
RESET ROLE;

\echo 'All 0040 tests passed. Rolling back.'
ROLLBACK;
