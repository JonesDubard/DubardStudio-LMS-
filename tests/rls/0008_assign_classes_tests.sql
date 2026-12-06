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
  ('a3400000-0000-0000-0000-000000000001', 'admin34@test.org'),
  ('a3400000-0000-0000-0000-000000000002', 'teach1-34@test.org'),
  ('a3400000-0000-0000-0000-000000000003', 'teach2-34@test.org'),
  ('a3400000-0000-0000-0000-000000000004', 'stud1-34@test.org'),
  ('a3400000-0000-0000-0000-000000000005', 'stud2-34@test.org'),
  ('a3400000-0000-0000-0000-000000000006', 'parent34@test.org'),
  ('b3400000-0000-0000-0000-000000000001', 'adminb34@test.org'),
  ('b3400000-0000-0000-0000-000000000002', 'teachb34@test.org');

INSERT INTO public.tenants (id, name, subdomain, subscription_status, contact_name, contact_email) VALUES
  ('a3400000-0000-0000-0000-000000000000', 'Assign School', 'assign-school34', 'active', 'A', 'a@school.org'),
  ('b3400000-0000-0000-0000-000000000000', 'Other School',  'other-school34',  'active', 'B', 'b@school.org');

INSERT INTO public.profiles (id, tenant_id, full_name, email) VALUES
  ('a3400000-0000-0000-0000-000000000001', 'a3400000-0000-0000-0000-000000000000', 'Admin',    'admin34@test.org'),
  ('a3400000-0000-0000-0000-000000000002', 'a3400000-0000-0000-0000-000000000000', 'Teach 1',  'teach1-34@test.org'),
  ('a3400000-0000-0000-0000-000000000003', 'a3400000-0000-0000-0000-000000000000', 'Teach 2',  'teach2-34@test.org'),
  ('a3400000-0000-0000-0000-000000000004', 'a3400000-0000-0000-0000-000000000000', 'Stud 1',   'stud1-34@test.org'),
  ('a3400000-0000-0000-0000-000000000005', 'a3400000-0000-0000-0000-000000000000', 'Stud 2',   'stud2-34@test.org'),
  ('a3400000-0000-0000-0000-000000000006', 'a3400000-0000-0000-0000-000000000000', 'Parent',   'parent34@test.org'),
  ('b3400000-0000-0000-0000-000000000001', 'b3400000-0000-0000-0000-000000000000', 'Admin B',  'adminb34@test.org'),
  ('b3400000-0000-0000-0000-000000000002', 'b3400000-0000-0000-0000-000000000000', 'Teach B',  'teachb34@test.org');

INSERT INTO public.memberships (tenant_id, profile_id, role, status) VALUES
  ('a3400000-0000-0000-0000-000000000000', 'a3400000-0000-0000-0000-000000000001', 'school_admin', 'active'),
  ('a3400000-0000-0000-0000-000000000000', 'a3400000-0000-0000-0000-000000000002', 'teacher', 'active'),
  ('a3400000-0000-0000-0000-000000000000', 'a3400000-0000-0000-0000-000000000003', 'teacher', 'active'),
  ('a3400000-0000-0000-0000-000000000000', 'a3400000-0000-0000-0000-000000000004', 'student', 'active'),
  ('a3400000-0000-0000-0000-000000000000', 'a3400000-0000-0000-0000-000000000005', 'student', 'active'),
  ('a3400000-0000-0000-0000-000000000000', 'a3400000-0000-0000-0000-000000000006', 'parent', 'active'),
  ('b3400000-0000-0000-0000-000000000000', 'b3400000-0000-0000-0000-000000000001', 'school_admin', 'active'),
  ('b3400000-0000-0000-0000-000000000000', 'b3400000-0000-0000-0000-000000000002', 'teacher', 'active');

INSERT INTO public.academic_years (id, tenant_id, name, start_date, end_date, is_current) VALUES
  ('a3400000-0000-0000-0000-0000000000a1', 'a3400000-0000-0000-0000-000000000000', '2026/27', '2026-09-01', '2027-07-31', true),
  ('b3400000-0000-0000-0000-0000000000a1', 'b3400000-0000-0000-0000-000000000000', '2026/27', '2026-09-01', '2027-07-31', true);
INSERT INTO public.classes (id, tenant_id, name) VALUES
  ('a3400000-0000-0000-0000-0000000000c1', 'a3400000-0000-0000-0000-000000000000', 'JSS 1'),
  ('a3400000-0000-0000-0000-0000000000c2', 'a3400000-0000-0000-0000-000000000000', 'JSS 2'),
  ('b3400000-0000-0000-0000-0000000000c1', 'b3400000-0000-0000-0000-000000000000', 'B Class');
INSERT INTO public.subjects (id, tenant_id, name) VALUES
  ('a3400000-0000-0000-0000-0000000000d1', 'a3400000-0000-0000-0000-000000000000', 'Maths'),
  ('b3400000-0000-0000-0000-0000000000d1', 'b3400000-0000-0000-0000-000000000000', 'Maths');
INSERT INTO public.class_subjects (id, tenant_id, class_id, subject_id) VALUES
  ('a3400000-0000-0000-0000-0000000000e1', 'a3400000-0000-0000-0000-000000000000', 'a3400000-0000-0000-0000-0000000000c1', 'a3400000-0000-0000-0000-0000000000d1'),
  ('a3400000-0000-0000-0000-0000000000e2', 'a3400000-0000-0000-0000-000000000000', 'a3400000-0000-0000-0000-0000000000c2', 'a3400000-0000-0000-0000-0000000000d1'),
  ('b3400000-0000-0000-0000-0000000000e1', 'b3400000-0000-0000-0000-000000000000', 'b3400000-0000-0000-0000-0000000000c1', 'b3400000-0000-0000-0000-0000000000d1');

-- ---------------------------------------------------------------------------
-- 1. The School Admin assigns and unassigns (what assignTeacherClass,
--    unassignTeacherClass, assignStudentClass and removeStudentClass do)
-- ---------------------------------------------------------------------------
SELECT rls_test.as_user('a3400000-0000-0000-0000-000000000001');

INSERT INTO public.teacher_assignments (tenant_id, teacher_id, class_subject_id, role) VALUES
  ('a3400000-0000-0000-0000-000000000000', 'a3400000-0000-0000-0000-000000000002', 'a3400000-0000-0000-0000-0000000000e1', 'lead'),
  ('a3400000-0000-0000-0000-000000000000', 'a3400000-0000-0000-0000-000000000003', 'a3400000-0000-0000-0000-0000000000e2', 'lead'),
  ('a3400000-0000-0000-0000-000000000000', 'a3400000-0000-0000-0000-000000000003', 'a3400000-0000-0000-0000-0000000000e1', 'lead');
SELECT rls_test.eq('admin: assigns teachers to class subjects', (SELECT count(*) FROM public.teacher_assignments), 3);

INSERT INTO public.enrollments (tenant_id, student_id, class_id, academic_year_id, status) VALUES
  ('a3400000-0000-0000-0000-000000000000', 'a3400000-0000-0000-0000-000000000004', 'a3400000-0000-0000-0000-0000000000c1', 'a3400000-0000-0000-0000-0000000000a1', 'active'),
  ('a3400000-0000-0000-0000-000000000000', 'a3400000-0000-0000-0000-000000000005', 'a3400000-0000-0000-0000-0000000000c2', 'a3400000-0000-0000-0000-0000000000a1', 'active');
SELECT rls_test.eq('admin: places students in classes', (SELECT count(*) FROM public.enrollments), 2);

-- unassignTeacherClass: Teach 2 leaves JSS 1 Maths.
DELETE FROM public.teacher_assignments
WHERE teacher_id = 'a3400000-0000-0000-0000-000000000003' AND class_subject_id = 'a3400000-0000-0000-0000-0000000000e1';
SELECT rls_test.eq('admin: unassigns a teacher', (SELECT count(*) FROM public.teacher_assignments
  WHERE teacher_id = 'a3400000-0000-0000-0000-000000000003'), 1);

-- removeStudentClass: withdraws the enrolment (kept for history), never deletes it.
UPDATE public.enrollments SET status = 'withdrawn', ended_at = now()
WHERE student_id = 'a3400000-0000-0000-0000-000000000005' AND class_id = 'a3400000-0000-0000-0000-0000000000c2';
SELECT rls_test.eq('admin: removes a student from a class (withdrawn)', (SELECT count(*) FROM public.enrollments
  WHERE student_id = 'a3400000-0000-0000-0000-000000000005' AND status = 'withdrawn'), 1);
UPDATE public.enrollments SET status = 'active', ended_at = NULL
WHERE student_id = 'a3400000-0000-0000-0000-000000000005' AND class_id = 'a3400000-0000-0000-0000-0000000000c2';

-- Wrong role or wrong school (US-034.3).
SELECT rls_test.refused('admin: a parent cannot be assigned as a teacher',
  $$INSERT INTO public.teacher_assignments (tenant_id, teacher_id, class_subject_id) VALUES
    ('a3400000-0000-0000-0000-000000000000', 'a3400000-0000-0000-0000-000000000006', 'a3400000-0000-0000-0000-0000000000e2')$$);
SELECT rls_test.refused('admin: a teacher cannot be placed in a class as a student',
  $$INSERT INTO public.enrollments (tenant_id, student_id, class_id, academic_year_id) VALUES
    ('a3400000-0000-0000-0000-000000000000', 'a3400000-0000-0000-0000-000000000002', 'a3400000-0000-0000-0000-0000000000c2', 'a3400000-0000-0000-0000-0000000000a1')$$);
SELECT rls_test.refused('admin: another school''s teacher cannot be assigned here',
  $$INSERT INTO public.teacher_assignments (tenant_id, teacher_id, class_subject_id) VALUES
    ('a3400000-0000-0000-0000-000000000000', 'b3400000-0000-0000-0000-000000000002', 'a3400000-0000-0000-0000-0000000000e2')$$);
SELECT rls_test.refused('admin: cannot assign into another school''s class',
  $$INSERT INTO public.teacher_assignments (tenant_id, teacher_id, class_subject_id) VALUES
    ('b3400000-0000-0000-0000-000000000000', 'b3400000-0000-0000-0000-000000000002', 'b3400000-0000-0000-0000-0000000000e1')$$);
RESET ROLE;

SELECT rls_test.as_user('b3400000-0000-0000-0000-000000000001');
SELECT rls_test.eq('other admin: sees none of school A''s assignments', (SELECT count(*) FROM public.teacher_assignments), 0);
SELECT rls_test.refused('other admin: cannot unassign school A''s teacher',
  $$DELETE FROM public.teacher_assignments WHERE teacher_id = 'a3400000-0000-0000-0000-000000000002'$$);
SELECT rls_test.refused('other admin: cannot remove school A''s student',
  $$UPDATE public.enrollments SET status = 'withdrawn' WHERE student_id = 'a3400000-0000-0000-0000-000000000004'$$);
RESET ROLE;

-- ---------------------------------------------------------------------------
-- 2. Teachers and students cannot assign anyone
-- ---------------------------------------------------------------------------
SELECT rls_test.as_user('a3400000-0000-0000-0000-000000000002');
SELECT rls_test.refused('teacher: cannot assign themselves to a class',
  $$INSERT INTO public.teacher_assignments (tenant_id, teacher_id, class_subject_id) VALUES
    ('a3400000-0000-0000-0000-000000000000', 'a3400000-0000-0000-0000-000000000002', 'a3400000-0000-0000-0000-0000000000e2')$$);
SELECT rls_test.refused('teacher: cannot place a student',
  $$INSERT INTO public.enrollments (tenant_id, student_id, class_id, academic_year_id) VALUES
    ('a3400000-0000-0000-0000-000000000000', 'a3400000-0000-0000-0000-000000000005', 'a3400000-0000-0000-0000-0000000000c1', 'a3400000-0000-0000-0000-0000000000a1')$$);
SELECT rls_test.refused('teacher: cannot remove another teacher',
  $$DELETE FROM public.teacher_assignments WHERE teacher_id = 'a3400000-0000-0000-0000-000000000003'$$);
RESET ROLE;

SELECT rls_test.as_user('a3400000-0000-0000-0000-000000000004');
SELECT rls_test.refused('student: cannot move themselves to another class',
  $$UPDATE public.enrollments SET class_id = 'a3400000-0000-0000-0000-0000000000c2'
    WHERE student_id = 'a3400000-0000-0000-0000-000000000004'$$);
RESET ROLE;

-- ---------------------------------------------------------------------------
-- 3. After assignment, people see only their own classes (US-034 acceptance)
-- ---------------------------------------------------------------------------
SELECT rls_test.as_user('a3400000-0000-0000-0000-000000000002'); -- Teach 1: JSS 1 Maths only
SELECT rls_test.eq('teacher: sees only their own assignment', (SELECT count(*) FROM public.teacher_assignments), 1);
SELECT rls_test.eq('teacher: sees only the students of their class', (SELECT count(*) FROM public.enrollments), 1);
SELECT rls_test.eq('teacher: the student they see is in JSS 1', (SELECT count(*) FROM public.enrollments
  WHERE class_id = 'a3400000-0000-0000-0000-0000000000c1'), 1);
RESET ROLE;

SELECT rls_test.as_user('a3400000-0000-0000-0000-000000000004'); -- Stud 1: JSS 1
SELECT rls_test.eq('student: sees only their own enrolment', (SELECT count(*) FROM public.enrollments), 1);
SELECT rls_test.eq('student: sees no teacher assignments rows of other classes', (SELECT count(*) FROM public.teacher_assignments
  WHERE class_subject_id = 'a3400000-0000-0000-0000-0000000000e2'), 0);
RESET ROLE;

-- Unassigned: Teach 1 loses JSS 1 Maths and with it the class's students.
DELETE FROM public.teacher_assignments WHERE teacher_id = 'a3400000-0000-0000-0000-000000000002';
SELECT rls_test.as_user('a3400000-0000-0000-0000-000000000002');
SELECT rls_test.eq('teacher: after unassigning, sees no students', (SELECT count(*) FROM public.enrollments), 0);
RESET ROLE;

\echo 'All US-034 tests passed. Rolling back.'
ROLLBACK;
