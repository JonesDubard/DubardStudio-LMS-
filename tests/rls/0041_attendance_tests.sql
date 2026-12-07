-- Tests for 0034 + 0041: attendance. A teacher marks only students enrolled in that class.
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
  ('a4100000-0000-0000-0000-000000000001', 'admin41@test.org'),
  ('a4100000-0000-0000-0000-000000000002', 'teach1-41@test.org'),
  ('a4100000-0000-0000-0000-000000000003', 'teach2-41@test.org'),
  ('a4100000-0000-0000-0000-000000000004', 'stud1-41@test.org'),
  ('a4100000-0000-0000-0000-000000000005', 'stud2-41@test.org'),
  ('a4100000-0000-0000-0000-000000000006', 'parent41@test.org'),
  ('b4100000-0000-0000-0000-000000000001', 'adminb41@test.org'),
  ('b4100000-0000-0000-0000-000000000002', 'teachb41@test.org');

INSERT INTO public.tenants (id, name, subdomain, subscription_status, contact_name, contact_email) VALUES
  ('a4100000-0000-0000-0000-000000000000', 'Assign School', 'assign-school41', 'active', 'A', 'a@school.org'),
  ('b4100000-0000-0000-0000-000000000000', 'Other School',  'other-school41',  'active', 'B', 'b@school.org');

INSERT INTO public.profiles (id, tenant_id, full_name, email) VALUES
  ('a4100000-0000-0000-0000-000000000001', 'a4100000-0000-0000-0000-000000000000', 'Admin',    'admin41@test.org'),
  ('a4100000-0000-0000-0000-000000000002', 'a4100000-0000-0000-0000-000000000000', 'Teach 1',  'teach1-41@test.org'),
  ('a4100000-0000-0000-0000-000000000003', 'a4100000-0000-0000-0000-000000000000', 'Teach 2',  'teach2-41@test.org'),
  ('a4100000-0000-0000-0000-000000000004', 'a4100000-0000-0000-0000-000000000000', 'Stud 1',   'stud1-41@test.org'),
  ('a4100000-0000-0000-0000-000000000005', 'a4100000-0000-0000-0000-000000000000', 'Stud 2',   'stud2-41@test.org'),
  ('a4100000-0000-0000-0000-000000000006', 'a4100000-0000-0000-0000-000000000000', 'Parent',   'parent41@test.org'),
  ('b4100000-0000-0000-0000-000000000001', 'b4100000-0000-0000-0000-000000000000', 'Admin B',  'adminb41@test.org'),
  ('b4100000-0000-0000-0000-000000000002', 'b4100000-0000-0000-0000-000000000000', 'Teach B',  'teachb41@test.org');

INSERT INTO public.memberships (tenant_id, profile_id, role, status) VALUES
  ('a4100000-0000-0000-0000-000000000000', 'a4100000-0000-0000-0000-000000000001', 'school_admin', 'active'),
  ('a4100000-0000-0000-0000-000000000000', 'a4100000-0000-0000-0000-000000000002', 'teacher', 'active'),
  ('a4100000-0000-0000-0000-000000000000', 'a4100000-0000-0000-0000-000000000003', 'teacher', 'active'),
  ('a4100000-0000-0000-0000-000000000000', 'a4100000-0000-0000-0000-000000000004', 'student', 'active'),
  ('a4100000-0000-0000-0000-000000000000', 'a4100000-0000-0000-0000-000000000005', 'student', 'active'),
  ('a4100000-0000-0000-0000-000000000000', 'a4100000-0000-0000-0000-000000000006', 'parent', 'active'),
  ('b4100000-0000-0000-0000-000000000000', 'b4100000-0000-0000-0000-000000000001', 'school_admin', 'active'),
  ('b4100000-0000-0000-0000-000000000000', 'b4100000-0000-0000-0000-000000000002', 'teacher', 'active');

INSERT INTO public.academic_years (id, tenant_id, name, start_date, end_date, is_current) VALUES
  ('a4100000-0000-0000-0000-0000000000a1', 'a4100000-0000-0000-0000-000000000000', '2026/27', '2026-09-01', '2027-07-31', true),
  ('b4100000-0000-0000-0000-0000000000a1', 'b4100000-0000-0000-0000-000000000000', '2026/27', '2026-09-01', '2027-07-31', true);
INSERT INTO public.classes (id, tenant_id, name) VALUES
  ('a4100000-0000-0000-0000-0000000000c1', 'a4100000-0000-0000-0000-000000000000', 'JSS 1'),
  ('a4100000-0000-0000-0000-0000000000c2', 'a4100000-0000-0000-0000-000000000000', 'JSS 2'),
  ('b4100000-0000-0000-0000-0000000000c1', 'b4100000-0000-0000-0000-000000000000', 'B Class');
INSERT INTO public.subjects (id, tenant_id, name) VALUES
  ('a4100000-0000-0000-0000-0000000000d1', 'a4100000-0000-0000-0000-000000000000', 'Maths'),
  ('b4100000-0000-0000-0000-0000000000d1', 'b4100000-0000-0000-0000-000000000000', 'Maths');
INSERT INTO public.class_subjects (id, tenant_id, class_id, subject_id) VALUES
  ('a4100000-0000-0000-0000-0000000000e1', 'a4100000-0000-0000-0000-000000000000', 'a4100000-0000-0000-0000-0000000000c1', 'a4100000-0000-0000-0000-0000000000d1'),
  ('a4100000-0000-0000-0000-0000000000e2', 'a4100000-0000-0000-0000-000000000000', 'a4100000-0000-0000-0000-0000000000c2', 'a4100000-0000-0000-0000-0000000000d1'),
  ('b4100000-0000-0000-0000-0000000000e1', 'b4100000-0000-0000-0000-000000000000', 'b4100000-0000-0000-0000-0000000000c1', 'b4100000-0000-0000-0000-0000000000d1');


-- Teach 1 teaches Maths in JSS 1 and JSS 2. Stud 1 is in JSS 1, Stud 2 in JSS 2.
-- Teach 2 teaches nothing. School B's teacher teaches B Class.
INSERT INTO public.teacher_assignments (tenant_id, teacher_id, class_subject_id, role) VALUES
  ('a4100000-0000-0000-0000-000000000000', 'a4100000-0000-0000-0000-000000000002', 'a4100000-0000-0000-0000-0000000000e1', 'lead'),
  ('a4100000-0000-0000-0000-000000000000', 'a4100000-0000-0000-0000-000000000002', 'a4100000-0000-0000-0000-0000000000e2', 'lead'),
  ('b4100000-0000-0000-0000-000000000000', 'b4100000-0000-0000-0000-000000000002', 'b4100000-0000-0000-0000-0000000000e1', 'lead');
INSERT INTO public.enrollments (tenant_id, student_id, class_id, academic_year_id, status) VALUES
  ('a4100000-0000-0000-0000-000000000000', 'a4100000-0000-0000-0000-000000000004', 'a4100000-0000-0000-0000-0000000000c1', 'a4100000-0000-0000-0000-0000000000a1', 'active'),
  ('a4100000-0000-0000-0000-000000000000', 'a4100000-0000-0000-0000-000000000005', 'a4100000-0000-0000-0000-0000000000c2', 'a4100000-0000-0000-0000-0000000000a1', 'active');
INSERT INTO public.parent_children (tenant_id, parent_id, student_id) VALUES
  ('a4100000-0000-0000-0000-000000000000', 'a4100000-0000-0000-0000-000000000006', 'a4100000-0000-0000-0000-000000000004');

-- 1. Teach 1
SELECT rls_test.as_user('a4100000-0000-0000-0000-000000000002');
INSERT INTO public.attendance (tenant_id, class_id, student_id, date, status, recorded_by) VALUES
  ('a4100000-0000-0000-0000-000000000000', 'a4100000-0000-0000-0000-0000000000c1', 'a4100000-0000-0000-0000-000000000004', '2026-12-07', 'present', 'a4100000-0000-0000-0000-000000000002'),
  ('a4100000-0000-0000-0000-000000000000', 'a4100000-0000-0000-0000-0000000000c2', 'a4100000-0000-0000-0000-000000000005', '2026-12-07', 'absent',  'a4100000-0000-0000-0000-000000000002');
SELECT rls_test.eq('teacher: marks their own enrolled students', (SELECT count(*) FROM public.attendance), 2);
SELECT rls_test.refused('teacher: cannot mark a JSS 2 student in JSS 1 (the Ama case)',
  $q$INSERT INTO public.attendance (tenant_id, class_id, student_id, date, status, recorded_by) VALUES
     ('a4100000-0000-0000-0000-000000000000', 'a4100000-0000-0000-0000-0000000000c1', 'a4100000-0000-0000-0000-000000000005', '2026-12-07', 'present', 'a4100000-0000-0000-0000-000000000002')$q$);
SELECT rls_test.refused('teacher: cannot move a mark to a class the student is not in',
  $q$UPDATE public.attendance SET class_id = 'a4100000-0000-0000-0000-0000000000c1'
     WHERE student_id = 'a4100000-0000-0000-0000-000000000005'$q$);
UPDATE public.attendance SET status = 'late' WHERE student_id = 'a4100000-0000-0000-0000-000000000004';
SELECT rls_test.eq('teacher: corrects a mark', (SELECT count(*) FROM public.attendance WHERE status = 'late'), 1);
RESET ROLE;

-- A withdrawn student can no longer be marked or have marks changed.
UPDATE public.enrollments SET status = 'withdrawn' WHERE student_id = 'a4100000-0000-0000-0000-000000000005';
SELECT rls_test.as_user('a4100000-0000-0000-0000-000000000002');
SELECT rls_test.refused('teacher: cannot mark a withdrawn student',
  $q$INSERT INTO public.attendance (tenant_id, class_id, student_id, date, status, recorded_by) VALUES
     ('a4100000-0000-0000-0000-000000000000', 'a4100000-0000-0000-0000-0000000000c2', 'a4100000-0000-0000-0000-000000000005', '2026-12-08', 'present', 'a4100000-0000-0000-0000-000000000002')$q$);
SELECT rls_test.refused('teacher: cannot change a withdrawn student''s mark',
  $q$UPDATE public.attendance SET status = 'present' WHERE student_id = 'a4100000-0000-0000-0000-000000000005'$q$);
RESET ROLE;

-- 2. A teacher with no classes
SELECT rls_test.as_user('a4100000-0000-0000-0000-000000000003');
SELECT rls_test.eq('teacher without the class: sees no marks', (SELECT count(*) FROM public.attendance), 0);
SELECT rls_test.refused('teacher without the class: cannot mark',
  $q$INSERT INTO public.attendance (tenant_id, class_id, student_id, date, status, recorded_by) VALUES
     ('a4100000-0000-0000-0000-000000000000', 'a4100000-0000-0000-0000-0000000000c1', 'a4100000-0000-0000-0000-000000000004', '2026-12-08', 'present', 'a4100000-0000-0000-0000-000000000003')$q$);
RESET ROLE;

-- 3. Students and parents read, never write
SELECT rls_test.as_user('a4100000-0000-0000-0000-000000000004');
SELECT rls_test.eq('student: sees only their own marks', (SELECT count(*) FROM public.attendance), 1);
SELECT rls_test.refused('student: cannot mark themselves present',
  $q$INSERT INTO public.attendance (tenant_id, class_id, student_id, date, status, recorded_by) VALUES
     ('a4100000-0000-0000-0000-000000000000', 'a4100000-0000-0000-0000-0000000000c1', 'a4100000-0000-0000-0000-000000000004', '2026-12-09', 'present', 'a4100000-0000-0000-0000-000000000004')$q$);
SELECT rls_test.refused('student: cannot change their mark',
  $q$UPDATE public.attendance SET status = 'present' WHERE student_id = 'a4100000-0000-0000-0000-000000000004'$q$);
RESET ROLE;

SELECT rls_test.as_user('a4100000-0000-0000-0000-000000000006');
SELECT rls_test.eq('parent: sees only their child''s marks', (SELECT count(*) FROM public.attendance), 1);
SELECT rls_test.refused('parent: cannot change a mark',
  $q$UPDATE public.attendance SET status = 'present'$q$);
RESET ROLE;

-- 4. Admins
SELECT rls_test.as_user('a4100000-0000-0000-0000-000000000001');
SELECT rls_test.eq('school admin: sees every mark in the school', (SELECT count(*) FROM public.attendance), 2);
RESET ROLE;
SELECT rls_test.as_user('b4100000-0000-0000-0000-000000000001');
SELECT rls_test.eq('other school''s admin: sees none', (SELECT count(*) FROM public.attendance), 0);
RESET ROLE;
SELECT rls_test.as_user('b4100000-0000-0000-0000-000000000002');
SELECT rls_test.refused('other school''s teacher: cannot mark school A''s student',
  $q$INSERT INTO public.attendance (tenant_id, class_id, student_id, date, status, recorded_by) VALUES
     ('a4100000-0000-0000-0000-000000000000', 'a4100000-0000-0000-0000-0000000000c1', 'a4100000-0000-0000-0000-000000000004', '2026-12-08', 'present', 'b4100000-0000-0000-0000-000000000002')$q$);
RESET ROLE;

\echo 'All 0041 attendance tests passed. Rolling back.'
ROLLBACK;
