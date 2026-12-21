-- Tests for 0052: claim codes are only for teachers, students and parents.
-- Run on a database with 0001-0052 applied; everything is rolled back at the end.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f tests/rls/0052_restrict_claim_roles_tests.sql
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
GRANT USAGE ON SCHEMA rls_test TO service_role, authenticated, anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO service_role, authenticated, anon;

-- Helpers: a fake token hash made of one repeated character, and "how many claim
-- invitations with this role" in the test school.
CREATE FUNCTION rls_test.h(c char) RETURNS text LANGUAGE sql AS $$ SELECT repeat(c::text, 64) $$;
CREATE FUNCTION rls_test.n(r text) RETURNS text LANGUAGE sql AS $$
  SELECT count(*)::text FROM public.invitations
  WHERE tenant_id = 'c5200000-0000-0000-0000-000000000000'
    AND delivery = 'claim_code' AND role::text = r $$;
GRANT EXECUTE ON FUNCTION rls_test.h(char), rls_test.n(text) TO service_role;

-- ---------------------------------------------------------------------------
-- Data
--   c52 Claim School (active): its School Admin (the inviter), one profile per claim target
-- ---------------------------------------------------------------------------
INSERT INTO auth.users (id, email) VALUES
  ('c5200000-0000-0000-0000-000000000001', 'admin52@test'),
  ('c5200000-0000-0000-0000-000000000002', 'teacher52@test'),
  ('c5200000-0000-0000-0000-000000000003', 'student52@test'),
  ('c5200000-0000-0000-0000-000000000004', 'parent52@test'),
  ('c5200000-0000-0000-0000-000000000005', 'admin52-claim@test'),
  ('c5200000-0000-0000-0000-000000000006', 'student52-regen@test');

INSERT INTO public.tenants (id, name, subdomain, subscription_status) VALUES
  ('c5200000-0000-0000-0000-000000000000', 'Claim School', 'claim-school-52', 'active');

INSERT INTO public.profiles (id, tenant_id, full_name, email, status) VALUES
  ('c5200000-0000-0000-0000-000000000001', 'c5200000-0000-0000-0000-000000000000', 'Admin 52',        'admin52@test',         'active'),
  ('c5200000-0000-0000-0000-000000000002', 'c5200000-0000-0000-0000-000000000000', 'Teacher 52',      'teacher52@test',       'invited'),
  ('c5200000-0000-0000-0000-000000000003', 'c5200000-0000-0000-0000-000000000000', 'Student 52',      'student52@test',       'invited'),
  ('c5200000-0000-0000-0000-000000000004', 'c5200000-0000-0000-0000-000000000000', 'Parent 52',       'parent52@test',        'invited'),
  ('c5200000-0000-0000-0000-000000000005', 'c5200000-0000-0000-0000-000000000000', 'Admin Claim 52',  'admin52-claim@test',   'invited'),
  ('c5200000-0000-0000-0000-000000000006', 'c5200000-0000-0000-0000-000000000000', 'Student Regen 52','student52-regen@test', 'invited');

INSERT INTO public.memberships (tenant_id, profile_id, role, status) VALUES
  ('c5200000-0000-0000-0000-000000000000', 'c5200000-0000-0000-0000-000000000001', 'school_admin', 'active');

-- Pending claim invitations written directly, as an older migration could have allowed:
-- one for a School Admin (must not be re-issued) and one for a student (still fine).
INSERT INTO public.invitations (id, tenant_id, email, role, invited_by, token_hash, status, delivery, login_handle, profile_id) VALUES
  ('c5200000-0000-0000-0000-0000000000a1', 'c5200000-0000-0000-0000-000000000000', NULL, 'school_admin',
   'c5200000-0000-0000-0000-000000000001', repeat('1', 64), 'pending', 'claim_code', 'claim-school-52-a-90',
   'c5200000-0000-0000-0000-000000000005'),
  ('c5200000-0000-0000-0000-0000000000a2', 'c5200000-0000-0000-0000-000000000000', NULL, 'student',
   'c5200000-0000-0000-0000-000000000001', repeat('2', 64), 'pending', 'claim_code', 'claim-school-52-s-91',
   'c5200000-0000-0000-0000-000000000006');

SET LOCAL ROLE service_role;

-- ---------------------------------------------------------------------------
-- 1. allocate_login_handle: no Login ID for a School Admin or an unknown role
-- ---------------------------------------------------------------------------
SELECT rls_test.refused('allocate_login_handle refuses school_admin',
  $q$SELECT public.allocate_login_handle('c5200000-0000-0000-0000-000000000000', 'school_admin')$q$,
  'invalid claim role');
SELECT rls_test.refused('allocate_login_handle refuses an unknown role',
  $q$SELECT public.allocate_login_handle('c5200000-0000-0000-0000-000000000000', 'principal')$q$,
  'invalid claim role');
SELECT rls_test.refused('allocate_login_handle refuses a missing role',
  $q$SELECT public.allocate_login_handle('c5200000-0000-0000-0000-000000000000', NULL)$q$,
  'invalid claim role');
SELECT rls_test.is('allocate_login_handle still works for a teacher',
  (public.allocate_login_handle('c5200000-0000-0000-0000-000000000000', 'teacher') LIKE 'claim-school-52-t-%')::text,
  'true');
SELECT rls_test.is('allocate_login_handle still works for a student',
  (public.allocate_login_handle('c5200000-0000-0000-0000-000000000000', 'student') LIKE 'claim-school-52-s-%')::text,
  'true');
SELECT rls_test.is('allocate_login_handle still works for a parent',
  (public.allocate_login_handle('c5200000-0000-0000-0000-000000000000', 'parent') LIKE 'claim-school-52-p-%')::text,
  'true');

-- ---------------------------------------------------------------------------
-- 2. create_claim_invitation: no claim code for a School Admin or an unknown role
-- ---------------------------------------------------------------------------
SELECT rls_test.refused('create_claim_invitation refuses school_admin',
  $q$SELECT public.create_claim_invitation('c5200000-0000-0000-0000-000000000000', 'school_admin',
     'claim-school-52-a-1', 'c5200000-0000-0000-0000-000000000005',
     'c5200000-0000-0000-0000-000000000001', repeat('a', 64))$q$,
  'invalid claim role');
SELECT rls_test.refused('create_claim_invitation refuses an unknown role',
  $q$SELECT public.create_claim_invitation('c5200000-0000-0000-0000-000000000000', 'principal',
     'claim-school-52-x-1', 'c5200000-0000-0000-0000-000000000005',
     'c5200000-0000-0000-0000-000000000001', repeat('b', 64))$q$,
  'invalid claim role');
SELECT rls_test.is('the refusals made no new School Admin claim invitation',
  rls_test.n('school_admin'), '1');

SELECT rls_test.is('create_claim_invitation still works for a teacher',
  (public.create_claim_invitation('c5200000-0000-0000-0000-000000000000', 'teacher',
     'claim-school-52-t-10', 'c5200000-0000-0000-0000-000000000002',
     'c5200000-0000-0000-0000-000000000001', rls_test.h('c')) IS NOT NULL)::text,
  'true');
SELECT rls_test.is('create_claim_invitation still works for a student',
  (public.create_claim_invitation('c5200000-0000-0000-0000-000000000000', 'student',
     'claim-school-52-s-11', 'c5200000-0000-0000-0000-000000000003',
     'c5200000-0000-0000-0000-000000000001', rls_test.h('d')) IS NOT NULL)::text,
  'true');
SELECT rls_test.is('create_claim_invitation still works for a parent',
  (public.create_claim_invitation('c5200000-0000-0000-0000-000000000000', 'parent',
     'claim-school-52-p-12', 'c5200000-0000-0000-0000-000000000004',
     'c5200000-0000-0000-0000-000000000001', rls_test.h('e')) IS NOT NULL)::text,
  'true');
SELECT rls_test.is('one claim invitation each for teacher and parent, two for students',
  rls_test.n('teacher') || '/' || rls_test.n('student') || '/' || rls_test.n('parent'),
  '1/2/1');

-- ---------------------------------------------------------------------------
-- 3. regenerate_claim_invitation: a School Admin claim cannot be re-issued
-- ---------------------------------------------------------------------------
SELECT rls_test.refused('regenerate_claim_invitation refuses a pending school_admin claim',
  $q$SELECT public.regenerate_claim_invitation('c5200000-0000-0000-0000-0000000000a1',
     'c5200000-0000-0000-0000-000000000001', repeat('f', 64))$q$,
  'invalid claim role');
SELECT rls_test.is('the School Admin claim kept its old code',
  (SELECT (token_hash = repeat('1', 64))::text FROM public.invitations
   WHERE id = 'c5200000-0000-0000-0000-0000000000a1'),
  'true');
SELECT rls_test.is('regenerate_claim_invitation still works for a pending student claim',
  public.regenerate_claim_invitation('c5200000-0000-0000-0000-0000000000a2',
    'c5200000-0000-0000-0000-000000000001', rls_test.h('9'))::text,
  'c5200000-0000-0000-0000-0000000000a2');
SELECT rls_test.is('the student claim has the new code',
  (SELECT (token_hash = repeat('9', 64))::text FROM public.invitations
   WHERE id = 'c5200000-0000-0000-0000-0000000000a2'),
  'true');
RESET ROLE;

-- ---------------------------------------------------------------------------
-- 4. Signed-in users cannot call these directly (only the server can)
-- ---------------------------------------------------------------------------
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('a signed-in user cannot call create_claim_invitation',
  $q$SELECT public.create_claim_invitation('c5200000-0000-0000-0000-000000000000', 'student',
     'claim-school-52-s-20', 'c5200000-0000-0000-0000-000000000003',
     'c5200000-0000-0000-0000-000000000001', repeat('7', 64))$q$,
  'permission denied');
SELECT rls_test.refused('a signed-in user cannot call allocate_login_handle',
  $q$SELECT public.allocate_login_handle('c5200000-0000-0000-0000-000000000000', 'student')$q$,
  'permission denied');
SELECT rls_test.refused('a signed-in user cannot call regenerate_claim_invitation',
  $q$SELECT public.regenerate_claim_invitation('c5200000-0000-0000-0000-0000000000a2',
     'c5200000-0000-0000-0000-000000000001', repeat('8', 64))$q$,
  'permission denied');
RESET ROLE;

\echo 'All 0052 tests passed. Rolling back.'
ROLLBACK;
