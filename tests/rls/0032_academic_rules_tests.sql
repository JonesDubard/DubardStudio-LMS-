-- Tests for 0032 (US-026): the rules on years, terms, classes, subjects, class links and courses,
-- and who may read or change them. Run on a database with 0001-0032 applied. Inserts its own two
-- schools and is rolled back at the end.
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -v ON_ERROR_STOP=1 -f tests/rls/0032_academic_rules_tests.sql
-- Each check prints "ok - ..."; the first failure stops the script with "FAIL - ...".

\pset tuples_only on
\pset format unaligned

BEGIN;

CREATE SCHEMA rls_test;

CREATE FUNCTION rls_test.is(label text, got text, want text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  IF got IS DISTINCT FROM want THEN
    RAISE EXCEPTION 'FAIL - % (got %, want %)', label, got, want;
  END IF;
  RAISE NOTICE 'ok - %', label;
END $$;

-- Runs a statement and checks how many rows it touched (RLS hides rows silently).
CREATE FUNCTION rls_test.rows(label text, stmt text, want bigint) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE n bigint;
BEGIN
  EXECUTE stmt;
  GET DIAGNOSTICS n = ROW_COUNT;
  IF n IS DISTINCT FROM want THEN
    RAISE EXCEPTION 'FAIL - % (got %, want %)', label, n, want;
  END IF;
  RAISE NOTICE 'ok - %', label;
END $$;

-- The statement must fail, and its error must contain want_text.
CREATE FUNCTION rls_test.refused(label text, stmt text, want_text text DEFAULT '') RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE stmt;
  EXCEPTION WHEN OTHERS THEN
    IF position(want_text IN SQLERRM) = 0 THEN
      RAISE EXCEPTION 'FAIL - % (refused, but with "%", expected "%")', label, SQLERRM, want_text;
    END IF;
    RAISE NOTICE 'ok - % (refused: %)', label, SQLERRM;
    RETURN;
  END;
  RAISE EXCEPTION 'FAIL - % (was allowed)', label;
END $$;

-- Sign in as a user: claims come from the real login hook.
CREATE FUNCTION rls_test.login(uid uuid) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  PERFORM set_config('request.jwt.claims',
    (public.custom_access_token_hook(jsonb_build_object(
      'user_id', uid, 'claims', jsonb_build_object('sub', uid, 'role', 'authenticated')
    )) -> 'claims')::text, true);
END $$;

-- The signed-in user sees rows of their own school in all six tables, and none of the other school.
CREATE FUNCTION rls_test.reads_own_school_only(who text, own uuid, other uuid) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
  t text;
  n_own bigint;
  n_other bigint;
BEGIN
  FOREACH t IN ARRAY ARRAY['academic_years', 'terms', 'classes', 'subjects', 'class_subjects', 'courses'] LOOP
    EXECUTE format('SELECT count(*) FROM public.%I WHERE tenant_id = %L', t, own) INTO n_own;
    EXECUTE format('SELECT count(*) FROM public.%I WHERE tenant_id = %L', t, other) INTO n_other;
    IF n_own = 0 OR n_other <> 0 THEN
      RAISE EXCEPTION 'FAIL - % reads % (own school rows: %, other school rows: %)', who, t, n_own, n_other;
    END IF;
  END LOOP;
  RAISE NOTICE 'ok - % reads all six tables of their own school and nothing of the other school', who;
END $$;

-- The signed-in user cannot create, change or delete anything in school A.
CREATE FUNCTION rls_test.cannot_write_school_a(who text) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
  stmt text;
  t text;
  n bigint;
BEGIN
  FOREACH stmt IN ARRAY ARRAY[
    $q$INSERT INTO public.academic_years (tenant_id, name, start_date, end_date) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'Nope', '2050-09-01', '2051-07-31')$q$,
    $q$INSERT INTO public.terms (tenant_id, academic_year_id, name, start_date, end_date) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'a5000000-0000-4000-8000-000000000001', 'Nope', '2026-10-01', '2026-10-30')$q$,
    $q$INSERT INTO public.classes (tenant_id, name) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'Nope')$q$,
    $q$INSERT INTO public.subjects (tenant_id, name) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'Nope')$q$,
    $q$INSERT INTO public.class_subjects (tenant_id, class_id, subject_id) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'a7000000-0000-4000-8000-00000000000a', 'a8000000-0000-4000-8000-000000000003')$q$,
    $q$INSERT INTO public.courses (tenant_id, class_subject_id, term_id, name) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'a9000000-0000-4000-8000-00000000000a', 'a6000000-0000-4000-8000-000000000003', 'Nope')$q$
  ] LOOP
    BEGIN
      EXECUTE stmt;
    EXCEPTION WHEN insufficient_privilege THEN
      CONTINUE;  -- refused by row-level security: what we want
    END;
    RAISE EXCEPTION 'FAIL - % was allowed to run: %', who, left(stmt, 60);
  END LOOP;

  FOREACH t IN ARRAY ARRAY['academic_years', 'terms', 'classes', 'subjects', 'class_subjects', 'courses'] LOOP
    EXECUTE format('UPDATE public.%I SET tenant_id = tenant_id WHERE tenant_id = %L', t, 'a0000000-0000-4000-8000-000000000a0a');
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n <> 0 THEN RAISE EXCEPTION 'FAIL - % changed % row(s) in %', who, n, t; END IF;
    EXECUTE format('DELETE FROM public.%I WHERE tenant_id = %L', t, 'a0000000-0000-4000-8000-000000000a0a');
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n <> 0 THEN RAISE EXCEPTION 'FAIL - % deleted % row(s) in %', who, n, t; END IF;
  END LOOP;
  RAISE NOTICE 'ok - % cannot create, change or delete years, terms, classes, subjects, links or courses of school A', who;
END $$;

GRANT USAGE ON SCHEMA rls_test TO authenticated;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO authenticated;

-- ---------------------------------------------------------------------------
-- Data. School A: admin aA, teacher tA, student sA (in 10A), parent pA. School B: admin aB.
--   A years  2026 (current) with Term 1 (current, has course cA with a lesson), Term 2 (course cB with a
--            gradebook category, no lessons), Term 3 (empty); and 2027 (empty of terms).
--   A classes 10A (student, link, lessons), 10B (empty). A subjects Maths (linked to 10A), Art, Spare (unlinked).
-- ---------------------------------------------------------------------------

INSERT INTO public.tenants (id, name, subdomain) VALUES
  ('a0000000-0000-4000-8000-000000000a0a', 'School A 0032', 'school-a-0032'),
  ('b0000000-0000-4000-8000-000000000b0b', 'School B 0032', 'school-b-0032');

INSERT INTO auth.users (id, email) VALUES
  ('e1000000-0000-4000-8000-000000000001', 'aa-0032@test'),
  ('e2000000-0000-4000-8000-000000000001', 'ta-0032@test'),
  ('e3000000-0000-4000-8000-000000000001', 'sa-0032@test'),
  ('e4000000-0000-4000-8000-000000000001', 'pa-0032@test'),
  ('e5000000-0000-4000-8000-000000000001', 'ab-0032@test');

INSERT INTO public.profiles (id, tenant_id, full_name, email) VALUES
  ('e1000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000a0a', 'aA', 'aa-0032@test'),
  ('e2000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000a0a', 'tA', 'ta-0032@test'),
  ('e3000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000a0a', 'sA', 'sa-0032@test'),
  ('e4000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000a0a', 'pA', 'pa-0032@test'),
  ('e5000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000b0b', 'aB', 'ab-0032@test');

INSERT INTO public.memberships (tenant_id, profile_id, role) VALUES
  ('a0000000-0000-4000-8000-000000000a0a', 'e1000000-0000-4000-8000-000000000001', 'school_admin'),
  ('a0000000-0000-4000-8000-000000000a0a', 'e2000000-0000-4000-8000-000000000001', 'teacher'),
  ('a0000000-0000-4000-8000-000000000a0a', 'e3000000-0000-4000-8000-000000000001', 'student'),
  ('a0000000-0000-4000-8000-000000000a0a', 'e4000000-0000-4000-8000-000000000001', 'parent'),
  ('b0000000-0000-4000-8000-000000000b0b', 'e5000000-0000-4000-8000-000000000001', 'school_admin');

INSERT INTO public.academic_years (id, tenant_id, name, start_date, end_date, is_current) VALUES
  ('a5000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000a0a', '2026', '2026-09-01', '2027-07-31', true),
  ('a5000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000a0a', '2027', '2027-09-01', '2028-07-31', false),
  ('b5000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000b0b', '2026', '2026-09-01', '2027-07-31', true);

INSERT INTO public.terms (id, tenant_id, academic_year_id, name, start_date, end_date, is_current) VALUES
  ('a6000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000a0a', 'a5000000-0000-4000-8000-000000000001', 'Term 1', '2026-09-01', '2026-12-20', true),
  ('a6000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000a0a', 'a5000000-0000-4000-8000-000000000001', 'Term 2', '2027-01-04', '2027-04-09', false),
  ('a6000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000a0a', 'a5000000-0000-4000-8000-000000000001', 'Term 3', '2027-04-26', '2027-07-31', false),
  ('b6000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000b0b', 'b5000000-0000-4000-8000-000000000001', 'Term 1', '2026-09-01', '2026-12-20', true);

INSERT INTO public.classes (id, tenant_id, name) VALUES
  ('a7000000-0000-4000-8000-00000000000a', 'a0000000-0000-4000-8000-000000000a0a', '10A'),
  ('a7000000-0000-4000-8000-00000000000b', 'a0000000-0000-4000-8000-000000000a0a', '10B'),
  ('b7000000-0000-4000-8000-00000000000a', 'b0000000-0000-4000-8000-000000000b0b', '10A');

INSERT INTO public.subjects (id, tenant_id, name) VALUES
  ('a8000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000a0a', 'Maths'),
  ('a8000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000a0a', 'Art'),
  ('a8000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000a0a', 'Spare'),
  ('b8000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000b0b', 'Maths');

INSERT INTO public.class_subjects (id, tenant_id, class_id, subject_id) VALUES
  ('a9000000-0000-4000-8000-00000000000a', 'a0000000-0000-4000-8000-000000000a0a', 'a7000000-0000-4000-8000-00000000000a', 'a8000000-0000-4000-8000-000000000001'),
  ('b9000000-0000-4000-8000-00000000000a', 'b0000000-0000-4000-8000-000000000b0b', 'b7000000-0000-4000-8000-00000000000a', 'b8000000-0000-4000-8000-000000000001');

INSERT INTO public.courses (id, tenant_id, class_subject_id, term_id, name) VALUES
  ('aa000000-0000-4000-8000-00000000000a', 'a0000000-0000-4000-8000-000000000a0a', 'a9000000-0000-4000-8000-00000000000a', 'a6000000-0000-4000-8000-000000000001', '10A Maths T1'),
  ('aa000000-0000-4000-8000-00000000000b', 'a0000000-0000-4000-8000-000000000a0a', 'a9000000-0000-4000-8000-00000000000a', 'a6000000-0000-4000-8000-000000000002', '10A Maths T2'),
  ('ba000000-0000-4000-8000-00000000000a', 'b0000000-0000-4000-8000-000000000b0b', 'b9000000-0000-4000-8000-00000000000a', 'b6000000-0000-4000-8000-000000000001', 'B Maths T1');

INSERT INTO public.gradebook_categories (tenant_id, course_id, name, weight) VALUES
  ('a0000000-0000-4000-8000-000000000a0a', 'aa000000-0000-4000-8000-00000000000b', 'Quizzes', 20);

INSERT INTO public.lessons (id, tenant_id, course_id, title, created_by) VALUES
  ('ab000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000a0a', 'aa000000-0000-4000-8000-00000000000a', 'L1', 'e2000000-0000-4000-8000-000000000001');

INSERT INTO public.enrollments (tenant_id, student_id, class_id, academic_year_id) VALUES
  ('a0000000-0000-4000-8000-000000000a0a', 'e3000000-0000-4000-8000-000000000001', 'a7000000-0000-4000-8000-00000000000a', 'a5000000-0000-4000-8000-000000000001');

-- ---------------------------------------------------------------------------
-- 1. The rules (as the database owner: they hold for everyone)
-- ---------------------------------------------------------------------------

-- Missing fields (US-026.5)
SELECT rls_test.refused('a class without a name is refused',
  $$INSERT INTO public.classes (tenant_id) VALUES ('a0000000-0000-4000-8000-000000000a0a')$$, 'null value in column "name"');
SELECT rls_test.refused('a subject without a name is refused',
  $$INSERT INTO public.subjects (tenant_id) VALUES ('a0000000-0000-4000-8000-000000000a0a')$$, 'null value in column "name"');
SELECT rls_test.refused('a year without dates is refused',
  $$INSERT INTO public.academic_years (tenant_id, name) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'No dates')$$, 'null value in column "start_date"');
SELECT rls_test.refused('a term without a year is refused',
  $$INSERT INTO public.terms (tenant_id, name, start_date, end_date) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'No year', '2026-10-01', '2026-10-30')$$, 'null value in column "academic_year_id"');
SELECT rls_test.refused('a course without a term is refused',
  $$INSERT INTO public.courses (tenant_id, class_subject_id) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'a9000000-0000-4000-8000-00000000000a')$$, 'null value in column "term_id"');

-- Duplicate names in the same school (US-026.5)
SELECT rls_test.refused('a second year with the same name in a school is refused',
  $$INSERT INTO public.academic_years (tenant_id, name, start_date, end_date) VALUES ('a0000000-0000-4000-8000-000000000a0a', '2026', '2030-09-01', '2031-07-31')$$, 'academic_years_tenant_name_key');
SELECT rls_test.rows('the same year name in another school is fine',
  $$INSERT INTO public.academic_years (tenant_id, name, start_date, end_date) VALUES ('b0000000-0000-4000-8000-000000000b0b', '2027', '2027-09-01', '2028-07-31')$$, 1);
SELECT rls_test.refused('a second term with the same name in a year is refused',
  $$INSERT INTO public.terms (tenant_id, academic_year_id, name, start_date, end_date) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'a5000000-0000-4000-8000-000000000001', 'Term 1', '2026-10-01', '2026-10-30')$$, 'terms_year_name_key');
SELECT rls_test.rows('the same term name in another year is fine',
  $$INSERT INTO public.terms (tenant_id, academic_year_id, name, start_date, end_date) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'a5000000-0000-4000-8000-000000000002', 'Term 1', '2027-09-01', '2027-12-20')$$, 1);
-- Class names are NOT unique on purpose: migration 0013_class_name_not_unique.sql dropped that rule
-- (two classes can share a name, for example two streams of Grade 5). If the team decides otherwise,
-- put the unique index back and turn this check into a "refused" check again.
SELECT rls_test.rows('two classes may share a name in a school (migration 0013 allows it)',
  $$INSERT INTO public.classes (tenant_id, name) VALUES ('a0000000-0000-4000-8000-000000000a0a', '10A')$$, 1);
SELECT rls_test.rows('...and the empty extra class can be deleted again',
  $$DELETE FROM public.classes WHERE name = '10A' AND id <> 'a7000000-0000-4000-8000-00000000000a' AND tenant_id = 'a0000000-0000-4000-8000-000000000a0a'$$, 1);
SELECT rls_test.refused('a second subject with the same name is refused',
  $$INSERT INTO public.subjects (tenant_id, name) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'Maths')$$, 'subjects_tenant_name_key');
SELECT rls_test.refused('linking the same subject to the same class twice is refused',
  $$INSERT INTO public.class_subjects (tenant_id, class_id, subject_id) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'a7000000-0000-4000-8000-00000000000a', 'a8000000-0000-4000-8000-000000000001')$$, 'class_subjects_class_id_subject_id_key');
SELECT rls_test.refused('a second course for the same class, subject and term is refused',
  $$INSERT INTO public.courses (tenant_id, class_subject_id, term_id, name) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'a9000000-0000-4000-8000-00000000000a', 'a6000000-0000-4000-8000-000000000001', 'Again')$$, 'courses_class_subject_term_key');

-- Term dates (US-026.5)
SELECT rls_test.refused('a term that ends before it starts is refused',
  $$INSERT INTO public.terms (tenant_id, academic_year_id, name, start_date, end_date) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'a5000000-0000-4000-8000-000000000001', 'Backwards', '2026-10-10', '2026-10-01')$$, 'terms_valid_date_range');
SELECT rls_test.refused('a term that starts before its year is refused',
  $$INSERT INTO public.terms (tenant_id, academic_year_id, name, start_date, end_date) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'a5000000-0000-4000-8000-000000000001', 'Early', '2026-08-31', '2026-09-30')$$, 'term_outside_year: Early (31 Aug 2026 to 30 Sep 2026) must be inside 2026 (1 Sep 2026 to 31 Jul 2027)');
SELECT rls_test.refused('a term that ends after its year is refused',
  $$INSERT INTO public.terms (tenant_id, academic_year_id, name, start_date, end_date) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'a5000000-0000-4000-8000-000000000001', 'Late', '2027-07-01', '2027-08-01')$$, 'term_outside_year');
SELECT rls_test.rows('a term that covers the whole year exactly is accepted',
  $$INSERT INTO public.terms (tenant_id, academic_year_id, name, start_date, end_date) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'a5000000-0000-4000-8000-000000000001', 'Whole year', '2026-09-01', '2027-07-31')$$, 1);
SELECT rls_test.refused('moving a term''s dates outside its year is refused',
  $$UPDATE public.terms SET end_date = '2027-08-15' WHERE id = 'a6000000-0000-4000-8000-000000000003'$$, 'term_outside_year');
SELECT rls_test.refused('moving a term into a year whose dates do not hold it is refused',
  $$UPDATE public.terms SET academic_year_id = 'a5000000-0000-4000-8000-000000000002' WHERE id = 'a6000000-0000-4000-8000-000000000003'$$, 'term_outside_year');
SELECT rls_test.refused('a term in another school''s year is refused, without showing that year''s dates',
  $$INSERT INTO public.terms (tenant_id, academic_year_id, name, start_date, end_date) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'b5000000-0000-4000-8000-000000000001', 'Sneaky', '2026-10-01', '2026-10-30')$$, 'foreign key');
SELECT rls_test.refused('shrinking a year so that a term falls outside it is refused (end date)',
  $$UPDATE public.academic_years SET end_date = '2027-06-30' WHERE id = 'a5000000-0000-4000-8000-000000000001'$$, 'year_excludes_terms');
SELECT rls_test.refused('shrinking a year so that a term falls outside it is refused (start date)',
  $$UPDATE public.academic_years SET start_date = '2026-09-15' WHERE id = 'a5000000-0000-4000-8000-000000000001'$$, 'year_excludes_terms');
SELECT rls_test.rows('stretching a year is fine',
  $$UPDATE public.academic_years SET end_date = '2027-08-31' WHERE id = 'a5000000-0000-4000-8000-000000000001'$$, 1);

-- Deletes that would orphan data (US-026.7)
SELECT rls_test.refused('a year with terms and students cannot be deleted, and the message says why',
  $$DELETE FROM public.academic_years WHERE id = 'a5000000-0000-4000-8000-000000000001'$$, 'year_in_use: 2026 still has');
SELECT rls_test.refused('a term with courses and lessons cannot be deleted, with counts',
  $$DELETE FROM public.terms WHERE id = 'a6000000-0000-4000-8000-000000000001'$$, 'term_in_use: Term 1 still has 1 course and 1 lesson');
SELECT rls_test.refused('a class with a student, a lesson and a linked subject cannot be deleted, with counts',
  $$DELETE FROM public.classes WHERE id = 'a7000000-0000-4000-8000-00000000000a'$$, 'class_in_use: 10A still has 1 student, 1 lesson and 1 linked subject');
SELECT rls_test.refused('a subject with a linked class and a lesson cannot be deleted, with counts',
  $$DELETE FROM public.subjects WHERE id = 'a8000000-0000-4000-8000-000000000001'$$, 'subject_in_use: Maths still has 1 linked class and 1 lesson');
SELECT rls_test.refused('a class link used by courses cannot be removed',
  $$DELETE FROM public.class_subjects WHERE id = 'a9000000-0000-4000-8000-00000000000a'$$, 'class_subject_in_use: This subject is taught in this class through 2 courses and 1 lesson');
SELECT rls_test.refused('a course with a lesson cannot be deleted',
  $$DELETE FROM public.courses WHERE id = 'aa000000-0000-4000-8000-00000000000a'$$, 'course_in_use: This course still has 1 lesson');
SELECT rls_test.rows('a course with no lessons is deleted, and its gradebook categories go with it',
  $$DELETE FROM public.courses WHERE id = 'aa000000-0000-4000-8000-00000000000b'$$, 1);
SELECT rls_test.is('...the categories are gone',
  (SELECT count(*)::text FROM public.gradebook_categories WHERE course_id = 'aa000000-0000-4000-8000-00000000000b'), '0');

-- ---------------------------------------------------------------------------
-- 2. School Admin A: create, edit, list and delete all six, in their own school only
-- ---------------------------------------------------------------------------

SELECT rls_test.login('e1000000-0000-4000-8000-000000000001');
SET LOCAL ROLE authenticated;

-- academic years
SELECT rls_test.rows('admin A creates a year',
  $$INSERT INTO public.academic_years (tenant_id, name, start_date, end_date) VALUES ('a0000000-0000-4000-8000-000000000a0a', '2040', '2040-09-01', '2041-07-31')$$, 1);
SELECT rls_test.rows('admin A edits a year',
  $$UPDATE public.academic_years SET name = '2040b' WHERE name = '2040'$$, 1);
SELECT rls_test.is('admin A lists only school A''s years',
  (SELECT count(*)::text FROM public.academic_years), '3');
SELECT rls_test.rows('admin A deletes an empty year',
  $$DELETE FROM public.academic_years WHERE name = '2040b'$$, 1);

-- terms
SELECT rls_test.rows('admin A creates a term',
  $$INSERT INTO public.terms (tenant_id, academic_year_id, name, start_date, end_date) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'a5000000-0000-4000-8000-000000000001', 'Term X', '2026-09-02', '2026-09-30')$$, 1);
SELECT rls_test.rows('admin A edits a term',
  $$UPDATE public.terms SET end_date = '2026-10-30' WHERE name = 'Term X'$$, 1);
SELECT rls_test.refused('admin A cannot save a term outside its year',
  $$UPDATE public.terms SET end_date = '2028-01-01' WHERE name = 'Term X'$$, 'term_outside_year');
SELECT rls_test.rows('admin A deletes an empty term',
  $$DELETE FROM public.terms WHERE name = 'Term X'$$, 1);
SELECT rls_test.refused('admin A cannot delete a term that still has a course',
  $$DELETE FROM public.terms WHERE id = 'a6000000-0000-4000-8000-000000000001'$$, 'term_in_use');

-- classes
SELECT rls_test.rows('admin A creates a class',
  $$INSERT INTO public.classes (tenant_id, name, grade_level) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'Grade X', '7')$$, 1);
SELECT rls_test.rows('admin A edits a class',
  $$UPDATE public.classes SET name = 'Grade Y', grade_level = '8' WHERE name = 'Grade X'$$, 1);
SELECT rls_test.rows('admin A deletes an empty class',
  $$DELETE FROM public.classes WHERE name = 'Grade Y'$$, 1);
SELECT rls_test.rows('admin A deletes the empty class 10B',
  $$DELETE FROM public.classes WHERE id = 'a7000000-0000-4000-8000-00000000000b'$$, 1);
SELECT rls_test.refused('admin A cannot delete class 10A (student, lessons, subjects)',
  $$DELETE FROM public.classes WHERE id = 'a7000000-0000-4000-8000-00000000000a'$$, 'class_in_use');

-- subjects and class links
SELECT rls_test.rows('admin A creates a subject',
  $$INSERT INTO public.subjects (tenant_id, name) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'Science')$$, 1);
SELECT rls_test.rows('admin A edits a subject',
  $$UPDATE public.subjects SET name = 'Science 2' WHERE name = 'Science'$$, 1);
SELECT rls_test.rows('admin A deletes an unlinked subject',
  $$DELETE FROM public.subjects WHERE name = 'Science 2'$$, 1);
SELECT rls_test.rows('admin A links a subject to a class',
  $$INSERT INTO public.class_subjects (tenant_id, class_id, subject_id) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'a7000000-0000-4000-8000-00000000000a', 'a8000000-0000-4000-8000-000000000002')$$, 1);
SELECT rls_test.refused('admin A cannot delete a subject that is linked to a class',
  $$DELETE FROM public.subjects WHERE id = 'a8000000-0000-4000-8000-000000000002'$$, 'subject_in_use');
SELECT rls_test.rows('admin A unlinks a subject that has no courses',
  $$DELETE FROM public.class_subjects WHERE subject_id = 'a8000000-0000-4000-8000-000000000002'$$, 1);
SELECT rls_test.rows('admin A deletes the now unlinked subject Art',
  $$DELETE FROM public.subjects WHERE id = 'a8000000-0000-4000-8000-000000000002'$$, 1);
SELECT rls_test.refused('admin A cannot unlink a subject that has courses',
  $$DELETE FROM public.class_subjects WHERE id = 'a9000000-0000-4000-8000-00000000000a'$$, 'class_subject_in_use');

-- courses
SELECT rls_test.rows('admin A creates a course (class, subject and term)',
  $$INSERT INTO public.courses (tenant_id, class_subject_id, term_id, name) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'a9000000-0000-4000-8000-00000000000a', 'a6000000-0000-4000-8000-000000000003', 'Maths T3')$$, 1);
SELECT rls_test.rows('admin A edits a course',
  $$UPDATE public.courses SET name = 'Maths Term 3' WHERE name = 'Maths T3'$$, 1);
SELECT rls_test.rows('admin A deletes a course with no lessons',
  $$DELETE FROM public.courses WHERE name = 'Maths Term 3'$$, 1);
SELECT rls_test.refused('admin A cannot delete a course that has lessons',
  $$DELETE FROM public.courses WHERE id = 'aa000000-0000-4000-8000-00000000000a'$$, 'course_in_use');

-- school B is out of reach
SELECT rls_test.refused('admin A cannot create a class in school B',
  $$INSERT INTO public.classes (tenant_id, name) VALUES ('b0000000-0000-4000-8000-000000000b0b', 'Hack')$$, 'row-level security');
SELECT rls_test.rows('admin A cannot rename school B''s class',
  $$UPDATE public.classes SET name = 'Hacked' WHERE id = 'b7000000-0000-4000-8000-00000000000a'$$, 0);
SELECT rls_test.rows('admin A cannot delete school B''s class',
  $$DELETE FROM public.classes WHERE id = 'b7000000-0000-4000-8000-00000000000a'$$, 0);
SELECT rls_test.refused('admin A cannot link school A''s class to school B''s subject',
  $$INSERT INTO public.class_subjects (tenant_id, class_id, subject_id) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'a7000000-0000-4000-8000-00000000000a', 'b8000000-0000-4000-8000-000000000001')$$, 'foreign key');
SELECT rls_test.refused('admin A cannot make a course in school B''s term',
  $$INSERT INTO public.courses (tenant_id, class_subject_id, term_id) VALUES ('a0000000-0000-4000-8000-000000000a0a', 'a9000000-0000-4000-8000-00000000000a', 'b6000000-0000-4000-8000-000000000001')$$, 'foreign key');
SELECT rls_test.reads_own_school_only('admin A', 'a0000000-0000-4000-8000-000000000a0a', 'b0000000-0000-4000-8000-000000000b0b');
RESET ROLE;

-- ---------------------------------------------------------------------------
-- 3. Teacher, student and parent: read what they need, change nothing (US-026.6)
-- ---------------------------------------------------------------------------

SELECT rls_test.login('e2000000-0000-4000-8000-000000000001');
SET LOCAL ROLE authenticated;
SELECT rls_test.reads_own_school_only('a teacher', 'a0000000-0000-4000-8000-000000000a0a', 'b0000000-0000-4000-8000-000000000b0b');
SELECT rls_test.cannot_write_school_a('a teacher');
RESET ROLE;

SELECT rls_test.login('e3000000-0000-4000-8000-000000000001');
SET LOCAL ROLE authenticated;
SELECT rls_test.reads_own_school_only('a student', 'a0000000-0000-4000-8000-000000000a0a', 'b0000000-0000-4000-8000-000000000b0b');
SELECT rls_test.cannot_write_school_a('a student');
RESET ROLE;

SELECT rls_test.login('e4000000-0000-4000-8000-000000000001');
SET LOCAL ROLE authenticated;
SELECT rls_test.reads_own_school_only('a parent', 'a0000000-0000-4000-8000-000000000a0a', 'b0000000-0000-4000-8000-000000000b0b');
SELECT rls_test.cannot_write_school_a('a parent');
RESET ROLE;

-- ---------------------------------------------------------------------------
-- 4. Another school's admin: sees and changes nothing of school A
-- ---------------------------------------------------------------------------

SELECT rls_test.login('e5000000-0000-4000-8000-000000000001');
SET LOCAL ROLE authenticated;
SELECT rls_test.reads_own_school_only('another school''s admin', 'b0000000-0000-4000-8000-000000000b0b', 'a0000000-0000-4000-8000-000000000a0a');
SELECT rls_test.cannot_write_school_a('another school''s admin');
RESET ROLE;

\echo 'All 0032 tests passed. Rolling back.'
ROLLBACK;