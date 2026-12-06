-- Tests for US-033: invite a parent and link children by hand. No migration: parent links
-- come from 0008 and the parent invite from 0019 (create_school_invitation). These prove them.
-- Run on a database with all migrations applied. Everything runs in one transaction and is rolled back.
--   Get-Content tests/rls/0008_parent_links_tests.sql | docker exec -i supabase_db_dubardstudio-lms psql -U postgres -v ON_ERROR_STOP=1
-- Each check prints "ok - ..."; the first failure stops the script with "FAIL - ...".
-- Users sign in through the real login hook, so the checks see what the app sees.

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


-- The statement must fail with an error that starts with want (the code the app maps).
CREATE FUNCTION rls_test.refused_with(label text, stmt text, want text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE stmt;
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE want || '%' THEN
      RAISE NOTICE 'ok - % (%)', label, want;
      RETURN;
    END IF;
    RAISE EXCEPTION 'FAIL - % (refused with "%", want "%")', label, SQLERRM, want;
  END;
  RAISE EXCEPTION 'FAIL - % (was allowed)', label;
END $$;
GRANT EXECUTE ON FUNCTION rls_test.refused_with(text, text, text) TO anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Data. School A: an admin, a teacher, three students in JSS 1, two parents.
-- School B: an admin, a student and a parent.
-- ---------------------------------------------------------------------------
INSERT INTO auth.users (id, email) VALUES
  ('a3300000-0000-0000-0000-000000000001', 'admin33@test.org'),
  ('a3300000-0000-0000-0000-000000000002', 'teach33@test.org'),
  ('a3300000-0000-0000-0000-000000000003', 'stud1-33@test.org'),
  ('a3300000-0000-0000-0000-000000000004', 'stud2-33@test.org'),
  ('a3300000-0000-0000-0000-000000000005', 'stud3-33@test.org'),
  ('a3300000-0000-0000-0000-000000000006', 'parent33@test.org'),
  ('a3300000-0000-0000-0000-000000000007', 'parent2-33@test.org'),
  ('b3300000-0000-0000-0000-000000000001', 'adminb33@test.org'),
  ('b3300000-0000-0000-0000-000000000003', 'studb33@test.org'),
  ('b3300000-0000-0000-0000-000000000006', 'parentb33@test.org');

INSERT INTO public.tenants (id, name, subdomain, subscription_status, contact_name, contact_email) VALUES
  ('a3300000-0000-0000-0000-000000000000', 'Parent School', 'parent-school33', 'active', 'A', 'a@school.org'),
  ('b3300000-0000-0000-0000-000000000000', 'Other School',  'other-school33',  'active', 'B', 'b@school.org');

INSERT INTO public.profiles (id, tenant_id, full_name, email) VALUES
  ('a3300000-0000-0000-0000-000000000001', 'a3300000-0000-0000-0000-000000000000', 'Admin',    'admin33@test.org'),
  ('a3300000-0000-0000-0000-000000000002', 'a3300000-0000-0000-0000-000000000000', 'Teach',    'teach33@test.org'),
  ('a3300000-0000-0000-0000-000000000003', 'a3300000-0000-0000-0000-000000000000', 'Stud 1',   'stud1-33@test.org'),
  ('a3300000-0000-0000-0000-000000000004', 'a3300000-0000-0000-0000-000000000000', 'Stud 2',   'stud2-33@test.org'),
  ('a3300000-0000-0000-0000-000000000005', 'a3300000-0000-0000-0000-000000000000', 'Stud 3',   'stud3-33@test.org'),
  ('a3300000-0000-0000-0000-000000000006', 'a3300000-0000-0000-0000-000000000000', 'Parent',   'parent33@test.org'),
  ('a3300000-0000-0000-0000-000000000007', 'a3300000-0000-0000-0000-000000000000', 'Parent 2', 'parent2-33@test.org'),
  ('b3300000-0000-0000-0000-000000000001', 'b3300000-0000-0000-0000-000000000000', 'Admin B',  'adminb33@test.org'),
  ('b3300000-0000-0000-0000-000000000003', 'b3300000-0000-0000-0000-000000000000', 'Stud B',   'studb33@test.org'),
  ('b3300000-0000-0000-0000-000000000006', 'b3300000-0000-0000-0000-000000000000', 'Parent B', 'parentb33@test.org');

INSERT INTO public.memberships (tenant_id, profile_id, role, status) VALUES
  ('a3300000-0000-0000-0000-000000000000', 'a3300000-0000-0000-0000-000000000001', 'school_admin', 'active'),
  ('a3300000-0000-0000-0000-000000000000', 'a3300000-0000-0000-0000-000000000002', 'teacher', 'active'),
  ('a3300000-0000-0000-0000-000000000000', 'a3300000-0000-0000-0000-000000000003', 'student', 'active'),
  ('a3300000-0000-0000-0000-000000000000', 'a3300000-0000-0000-0000-000000000004', 'student', 'active'),
  ('a3300000-0000-0000-0000-000000000000', 'a3300000-0000-0000-0000-000000000005', 'student', 'active'),
  ('a3300000-0000-0000-0000-000000000000', 'a3300000-0000-0000-0000-000000000006', 'parent', 'active'),
  ('a3300000-0000-0000-0000-000000000000', 'a3300000-0000-0000-0000-000000000007', 'parent', 'active'),
  ('b3300000-0000-0000-0000-000000000000', 'b3300000-0000-0000-0000-000000000001', 'school_admin', 'active'),
  ('b3300000-0000-0000-0000-000000000000', 'b3300000-0000-0000-0000-000000000003', 'student', 'active'),
  ('b3300000-0000-0000-0000-000000000000', 'b3300000-0000-0000-0000-000000000006', 'parent', 'active');

INSERT INTO public.academic_years (id, tenant_id, name, start_date, end_date, is_current) VALUES
  ('a3300000-0000-0000-0000-0000000000a1', 'a3300000-0000-0000-0000-000000000000', '2026/27', '2026-09-01', '2027-07-31', true);
INSERT INTO public.classes (id, tenant_id, name) VALUES
  ('a3300000-0000-0000-0000-0000000000c1', 'a3300000-0000-0000-0000-000000000000', 'JSS 1');
INSERT INTO public.enrollments (tenant_id, student_id, class_id, academic_year_id, status) VALUES
  ('a3300000-0000-0000-0000-000000000000', 'a3300000-0000-0000-0000-000000000003', 'a3300000-0000-0000-0000-0000000000c1', 'a3300000-0000-0000-0000-0000000000a1', 'active'),
  ('a3300000-0000-0000-0000-000000000000', 'a3300000-0000-0000-0000-000000000004', 'a3300000-0000-0000-0000-0000000000c1', 'a3300000-0000-0000-0000-0000000000a1', 'active'),
  ('a3300000-0000-0000-0000-000000000000', 'a3300000-0000-0000-0000-000000000005', 'a3300000-0000-0000-0000-0000000000c1', 'a3300000-0000-0000-0000-0000000000a1', 'active');

-- ---------------------------------------------------------------------------
-- 1. The School Admin links one parent to several children, and removes a link
--    (what linkParentChild and unlinkParentChild do, with the admin's own sign-in)
-- ---------------------------------------------------------------------------
SELECT rls_test.as_user('a3300000-0000-0000-0000-000000000001');

INSERT INTO public.parent_children (tenant_id, parent_id, student_id) VALUES
  ('a3300000-0000-0000-0000-000000000000', 'a3300000-0000-0000-0000-000000000006', 'a3300000-0000-0000-0000-000000000003'),
  ('a3300000-0000-0000-0000-000000000000', 'a3300000-0000-0000-0000-000000000006', 'a3300000-0000-0000-0000-000000000004'),
  ('a3300000-0000-0000-0000-000000000000', 'a3300000-0000-0000-0000-000000000007', 'a3300000-0000-0000-0000-000000000003');
SELECT rls_test.eq('admin: links one parent to two children, and a second parent to one',
  (SELECT count(*) FROM public.parent_children), 3);

SELECT rls_test.refused('admin: the same link twice is refused',
  $$INSERT INTO public.parent_children (tenant_id, parent_id, student_id) VALUES
    ('a3300000-0000-0000-0000-000000000000', 'a3300000-0000-0000-0000-000000000006', 'a3300000-0000-0000-0000-000000000003')$$);
SELECT rls_test.refused('admin: a teacher cannot be linked as a parent',
  $$INSERT INTO public.parent_children (tenant_id, parent_id, student_id) VALUES
    ('a3300000-0000-0000-0000-000000000000', 'a3300000-0000-0000-0000-000000000002', 'a3300000-0000-0000-0000-000000000005')$$);
SELECT rls_test.refused('admin: a parent cannot be linked to another parent',
  $$INSERT INTO public.parent_children (tenant_id, parent_id, student_id) VALUES
    ('a3300000-0000-0000-0000-000000000000', 'a3300000-0000-0000-0000-000000000006', 'a3300000-0000-0000-0000-000000000007')$$);
SELECT rls_test.refused('admin: another school''s child cannot be linked (across schools)',
  $$INSERT INTO public.parent_children (tenant_id, parent_id, student_id) VALUES
    ('a3300000-0000-0000-0000-000000000000', 'a3300000-0000-0000-0000-000000000006', 'b3300000-0000-0000-0000-000000000003')$$);
SELECT rls_test.refused('admin: cannot add a link inside another school',
  $$INSERT INTO public.parent_children (tenant_id, parent_id, student_id) VALUES
    ('b3300000-0000-0000-0000-000000000000', 'b3300000-0000-0000-0000-000000000006', 'b3300000-0000-0000-0000-000000000003')$$);
RESET ROLE;

-- ---------------------------------------------------------------------------
-- 2. A parent sees only their linked children (US-033 acceptance)
-- ---------------------------------------------------------------------------
SELECT rls_test.as_user('a3300000-0000-0000-0000-000000000006');
SELECT rls_test.eq('parent: sees their own two links only', (SELECT count(*) FROM public.parent_children), 2);
SELECT rls_test.eq('parent: reads both children''s profiles', (SELECT count(*) FROM public.profiles
  WHERE id IN ('a3300000-0000-0000-0000-000000000003', 'a3300000-0000-0000-0000-000000000004')), 2);
SELECT rls_test.eq('parent: cannot read a classmate who is not their child', (SELECT count(*) FROM public.profiles
  WHERE id = 'a3300000-0000-0000-0000-000000000005'), 0);
SELECT rls_test.eq('parent: sees only their children''s enrolments', (SELECT count(*) FROM public.enrollments), 2);
SELECT rls_test.refused('parent: cannot link themselves to another child',
  $$INSERT INTO public.parent_children (tenant_id, parent_id, student_id) VALUES
    ('a3300000-0000-0000-0000-000000000000', 'a3300000-0000-0000-0000-000000000006', 'a3300000-0000-0000-0000-000000000005')$$);
SELECT rls_test.refused('parent: cannot remove their own link',
  $$DELETE FROM public.parent_children WHERE parent_id = 'a3300000-0000-0000-0000-000000000006'$$);
RESET ROLE;

SELECT rls_test.as_user('a3300000-0000-0000-0000-000000000007');
SELECT rls_test.eq('second parent: sees only Stud 1''s enrolment', (SELECT count(*) FROM public.enrollments), 1);
RESET ROLE;

SELECT rls_test.as_user('a3300000-0000-0000-0000-000000000002');
SELECT rls_test.refused('teacher: cannot link a parent',
  $$INSERT INTO public.parent_children (tenant_id, parent_id, student_id) VALUES
    ('a3300000-0000-0000-0000-000000000000', 'a3300000-0000-0000-0000-000000000007', 'a3300000-0000-0000-0000-000000000005')$$);
RESET ROLE;

SELECT rls_test.as_user('b3300000-0000-0000-0000-000000000001');
SELECT rls_test.eq('other school''s admin: sees none of school A''s links', (SELECT count(*) FROM public.parent_children), 0);
SELECT rls_test.refused('other school''s admin: cannot remove school A''s link',
  $$DELETE FROM public.parent_children WHERE parent_id = 'a3300000-0000-0000-0000-000000000006'$$);
RESET ROLE;

-- unlinkParentChild: the admin removes Stud 2 from Parent. Parent loses sight of Stud 2.
SELECT rls_test.as_user('a3300000-0000-0000-0000-000000000001');
DELETE FROM public.parent_children
WHERE parent_id = 'a3300000-0000-0000-0000-000000000006' AND student_id = 'a3300000-0000-0000-0000-000000000004';
SELECT rls_test.eq('admin: removes one link, the others stay', (SELECT count(*) FROM public.parent_children), 2);
RESET ROLE;

SELECT rls_test.as_user('a3300000-0000-0000-0000-000000000006');
SELECT rls_test.eq('parent: after the link is removed, Stud 2''s profile is hidden', (SELECT count(*) FROM public.profiles
  WHERE id = 'a3300000-0000-0000-0000-000000000004'), 0);
SELECT rls_test.eq('parent: and so is Stud 2''s enrolment', (SELECT count(*) FROM public.enrollments), 1);
RESET ROLE;

-- ---------------------------------------------------------------------------
-- 3. Inviting a parent (create_school_invitation, what inviteParent calls through the
--    service role). One invite per email; an existing parent gets none (US-033.3).
-- ---------------------------------------------------------------------------
SET LOCAL ROLE service_role;
SELECT rls_test.eq('invite: a new parent gets one invitation',
  (SELECT count(*) FROM public.create_school_invitation('a3300000-0000-0000-0000-000000000000', 'New.Mum@test.org', 'parent',
    'a3300000-0000-0000-0000-000000000001', repeat('a', 64))), 1);
SELECT rls_test.eq('invite: saved as a pending parent invite in this school', (SELECT count(*) FROM public.invitations
  WHERE tenant_id = 'a3300000-0000-0000-0000-000000000000' AND email = 'new.mum@test.org'
    AND role = 'parent' AND status = 'pending'), 1);
SELECT rls_test.refused_with('invite: the same email again is refused (no duplicate invites)',
  $$SELECT public.create_school_invitation('a3300000-0000-0000-0000-000000000000', 'new.mum@TEST.org', 'parent',
    'a3300000-0000-0000-0000-000000000001', repeat('b', 64))$$, 'already_invited');
SELECT rls_test.refused_with('invite: a parent already in this school gets no new invite',
  $$SELECT public.create_school_invitation('a3300000-0000-0000-0000-000000000000', 'parent33@test.org', 'parent',
    'a3300000-0000-0000-0000-000000000001', repeat('c', 64))$$, 'already_member');
SELECT rls_test.refused_with('invite: a teacher cannot invite a parent',
  $$SELECT public.create_school_invitation('a3300000-0000-0000-0000-000000000000', 'x@test.org', 'parent',
    'a3300000-0000-0000-0000-000000000002', repeat('d', 64))$$, 'not_school_admin');
SELECT rls_test.refused_with('invite: another school''s admin cannot invite into this school',
  $$SELECT public.create_school_invitation('a3300000-0000-0000-0000-000000000000', 'x@test.org', 'parent',
    'b3300000-0000-0000-0000-000000000001', repeat('e', 64))$$, 'not_school_admin');
SELECT rls_test.eq('invite: still exactly one invitation for that parent', (SELECT count(*) FROM public.invitations
  WHERE email = 'new.mum@test.org'), 1);
RESET ROLE;

\echo 'All US-033 tests passed. Rolling back.'
ROLLBACK;
