-- Tests for 0043 (US-044): a teacher's classes, with their students, subjects and courses.
-- Run on a database with 0001-0043 applied. Inserts its own two schools and is rolled back at the end.
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -v ON_ERROR_STOP=1 -f tests/rls/0043_teacher_classes_tests.sql
-- Each check prints "ok - ..."; the first failure stops the script with "FAIL - ...".
--
-- School A has three classes (10A, 10B, 10C) and a big one (10E). Teacher t1 teaches Maths in 10A and 10B,
-- t2 teaches Art in 10A, t3 teaches nothing, t4 teaches Maths in 10E (105 students).
-- School B has one class with its own teacher bt1.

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

-- One field of every element of a JSON list, in order: list_of(answer, 'classes', 'name') -> '10B,10A'
CREATE FUNCTION rls_test.list_of(answer jsonb, arr text, key text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT coalesce(string_agg(t.e ->> key, ',' ORDER BY t.ord), '')
  FROM jsonb_array_elements(answer -> arr) WITH ORDINALITY AS t(e, ord)
$$;

-- '10B:1/1/1,10A:1/2/2' = name:subjects/courses/students for each class in the answer
CREATE FUNCTION rls_test.class_counts(answer jsonb) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT coalesce(string_agg((t.e ->> 'name') || ':' || (t.e ->> 'subject_count') || '/' || (t.e ->> 'course_count')
                             || '/' || (t.e ->> 'student_count'), ',' ORDER BY t.ord), '')
  FROM jsonb_array_elements(answer -> 'classes') WITH ORDINALITY AS t(e, ord)
$$;

-- The keys of a JSON object, sorted
CREATE FUNCTION rls_test.keys(obj jsonb) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT string_agg(k, ',' ORDER BY k) FROM jsonb_object_keys(obj) k
$$;

-- Follow next_cursor to the end: "<number of pages>:<names in order>"
CREATE FUNCTION rls_test.walk_classes(size integer) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  cur text;
  ans jsonb;
  pages integer := 0;
  acc text := '';
BEGIN
  LOOP
    ans := public.my_classes(p_page_size => size, p_cursor => cur);
    pages := pages + 1;
    acc := acc || CASE WHEN acc = '' THEN '' ELSE ',' END || rls_test.list_of(ans, 'classes', 'name');
    cur := ans -> 'paging' ->> 'next_cursor';
    EXIT WHEN cur IS NULL OR pages > 50;
  END LOOP;
  RETURN pages || ':' || acc;
END $$;

CREATE FUNCTION rls_test.walk_students(class_id uuid, size integer) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  cur text;
  ans jsonb;
  pages integer := 0;
  acc text := '';
BEGIN
  LOOP
    ans := public.my_class_students(class_id, p_page_size => size, p_cursor => cur);
    pages := pages + 1;
    acc := acc || CASE WHEN acc = '' THEN '' ELSE ',' END || rls_test.list_of(ans, 'students', 'full_name');
    cur := ans -> 'paging' ->> 'next_cursor';
    EXIT WHEN cur IS NULL OR pages > 50;
  END LOOP;
  RETURN pages || ':' || acc;
END $$;

-- A cursor with the same shape as the paging helper's, for the error checks.
CREATE FUNCTION rls_test.cursor_of(body text) RETURNS text LANGUAGE sql AS $$
  SELECT rtrim(translate(replace(encode(convert_to(body, 'UTF8'), 'base64'), E'\n', ''), '+/', '-_'), '=')
$$;

GRANT USAGE ON SCHEMA rls_test TO authenticated, anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO authenticated, anon;

-- ---------------------------------------------------------------------------
-- Data
-- ---------------------------------------------------------------------------

INSERT INTO public.tenants (id, name, subdomain) VALUES
  ('a0000000-0000-4000-8000-000000000a0a', 'School A 0043', 'school-a-0043'),
  ('b0000000-0000-4000-8000-000000000b0b', 'School B 0043', 'school-b-0043');

INSERT INTO auth.users (id, email) VALUES
  ('c1000000-0000-4000-8000-000000000001', 'adm-0043@test'),
  ('c2000000-0000-4000-8000-000000000001', 't1-0043@test'),
  ('c2000000-0000-4000-8000-000000000002', 't2-0043@test'),
  ('c2000000-0000-4000-8000-000000000003', 't3-0043@test'),
  ('c2000000-0000-4000-8000-000000000004', 't4-0043@test'),
  ('c3000000-0000-4000-8000-000000000001', 's1-0043@test'),
  ('a3000000-0000-4000-8000-000000000002', 's2-0043@test'),
  ('a3000000-0000-4000-8000-000000000003', 's3-0043@test'),
  ('a3000000-0000-4000-8000-000000000004', 's4-0043@test'),
  ('a3000000-0000-4000-8000-000000000005', 's5-0043@test'),
  ('a3000000-0000-4000-8000-000000000006', 's6-0043@test'),
  ('b2000000-0000-4000-8000-000000000001', 'bt1-0043@test'),
  ('b3000000-0000-4000-8000-000000000001', 'sb-0043@test');

INSERT INTO public.profiles (id, tenant_id, full_name, email)
SELECT
  u.id,
  CASE
    WHEN u.email LIKE 'bt1-%' OR u.email LIKE 'sb-%'
      THEN 'b0000000-0000-4000-8000-000000000b0b'::uuid
    ELSE 'a0000000-0000-4000-8000-000000000a0a'::uuid
  END,
  CASE
    WHEN u.email ~ '^s[1-6]-0043@test$'
      THEN 'S' || substring(u.email FROM 2 FOR 1)
    ELSE split_part(u.email, '@', 1)
  END,
  u.email
FROM auth.users u
WHERE u.email LIKE '%-0043@test';

INSERT INTO public.memberships (tenant_id, profile_id, role)
SELECT
  p.tenant_id,
  p.id,
  CASE
    WHEN p.email LIKE 'adm-%' THEN 'school_admin'
    WHEN p.email LIKE 't%-%' OR p.email LIKE 'bt1-%' THEN 'teacher'
    ELSE 'student'
  END::public.user_role
FROM public.profiles p
WHERE p.email LIKE '%-0043@test';

INSERT INTO public.academic_years (id, tenant_id, name, start_date, end_date, is_current) VALUES
  ('a5000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000a0a', 'Year 1', '2026-09-01', '2027-07-31', true),
  ('a5000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000a0a', 'Year 2', '2027-09-01', '2028-07-31', false),
  ('b5000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000b0b', 'B year', '2026-09-01', '2027-07-31', true);

INSERT INTO public.terms (id, tenant_id, academic_year_id, name, start_date, end_date, is_current) VALUES
  ('a6000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000a0a', 'a5000000-0000-4000-8000-000000000001', 'Term 1', '2026-09-01', '2026-12-20', true),
  ('a6000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000a0a', 'a5000000-0000-4000-8000-000000000001', 'Term 2', '2027-01-04', '2027-04-09', false),
  ('a6000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000a0a', 'a5000000-0000-4000-8000-000000000002', 'Term 3', '2027-09-01', '2027-12-20', false),
  ('b6000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000b0b', 'b5000000-0000-4000-8000-000000000001', 'B term', '2026-09-01', '2026-12-20', true);

-- created_at fixes the order: 10C is the newest class, then 10B, then 10A (10E is the newest of all)
INSERT INTO public.classes (id, tenant_id, name, created_at) VALUES
  ('c7000000-0000-4000-8000-00000000000a', 'a0000000-0000-4000-8000-000000000a0a', '10A', now() - interval '3 days'),
  ('a7000000-0000-4000-8000-00000000000b', 'a0000000-0000-4000-8000-000000000a0a', '10B', now() - interval '2 days'),
  ('a7000000-0000-4000-8000-00000000000c', 'a0000000-0000-4000-8000-000000000a0a', '10C', now() - interval '1 day'),
  ('a7000000-0000-4000-8000-00000000000e', 'a0000000-0000-4000-8000-000000000a0a', '10E', now() - interval '1 hour'),
  ('b7000000-0000-4000-8000-00000000000a', 'b0000000-0000-4000-8000-000000000b0b', 'B class', now());

INSERT INTO public.subjects (id, tenant_id, name) VALUES
  ('a8000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000a0a', 'Maths'),
  ('a8000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000a0a', 'Art'),
  ('a8000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000a0a', 'Science'),
  ('b8000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000b0b', 'B subject');

-- CS1 = 10A Maths, CS2 = 10A Art, CS3 = 10B Maths, CS4 = 10C Science, CS5 = 10E Maths
INSERT INTO public.class_subjects (id, tenant_id, class_id, subject_id) VALUES
  ('a9000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000a0a', 'c7000000-0000-4000-8000-00000000000a', 'a8000000-0000-4000-8000-000000000001'),
  ('a9000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000a0a', 'c7000000-0000-4000-8000-00000000000a', 'a8000000-0000-4000-8000-000000000002'),
  ('a9000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000a0a', 'a7000000-0000-4000-8000-00000000000b', 'a8000000-0000-4000-8000-000000000001'),
  ('a9000000-0000-4000-8000-000000000004', 'a0000000-0000-4000-8000-000000000a0a', 'a7000000-0000-4000-8000-00000000000c', 'a8000000-0000-4000-8000-000000000003'),
  ('a9000000-0000-4000-8000-000000000005', 'a0000000-0000-4000-8000-000000000a0a', 'a7000000-0000-4000-8000-00000000000e', 'a8000000-0000-4000-8000-000000000001'),
  ('b9000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000b0b', 'b7000000-0000-4000-8000-00000000000a', 'b8000000-0000-4000-8000-000000000001');

INSERT INTO public.courses (id, tenant_id, class_subject_id, term_id, name) VALUES
  ('aa000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000a0a', 'a9000000-0000-4000-8000-000000000001', 'a6000000-0000-4000-8000-000000000001', 'Maths 10A T1'),
  ('aa000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000a0a', 'a9000000-0000-4000-8000-000000000001', 'a6000000-0000-4000-8000-000000000002', 'Maths 10A T2'),
  ('aa000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000a0a', 'a9000000-0000-4000-8000-000000000002', 'a6000000-0000-4000-8000-000000000001', 'Art 10A T1'),
  ('aa000000-0000-4000-8000-000000000004', 'a0000000-0000-4000-8000-000000000a0a', 'a9000000-0000-4000-8000-000000000003', 'a6000000-0000-4000-8000-000000000001', 'Maths 10B T1'),
  ('aa000000-0000-4000-8000-000000000005', 'a0000000-0000-4000-8000-000000000a0a', 'a9000000-0000-4000-8000-000000000004', 'a6000000-0000-4000-8000-000000000001', 'Science 10C T1'),
  ('aa000000-0000-4000-8000-000000000006', 'a0000000-0000-4000-8000-000000000a0a', 'a9000000-0000-4000-8000-000000000001', 'a6000000-0000-4000-8000-000000000003', 'Maths 10A T3'),
  ('aa000000-0000-4000-8000-000000000007', 'a0000000-0000-4000-8000-000000000a0a', 'a9000000-0000-4000-8000-000000000005', 'a6000000-0000-4000-8000-000000000001', 'Maths 10E T1'),
  ('ba000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000b0b', 'b9000000-0000-4000-8000-000000000001', 'b6000000-0000-4000-8000-000000000001', 'B course');

INSERT INTO public.teacher_assignments (tenant_id, teacher_id, class_subject_id) VALUES
  ('a0000000-0000-4000-8000-000000000a0a', 'c2000000-0000-4000-8000-000000000001', 'a9000000-0000-4000-8000-000000000001'),
  ('a0000000-0000-4000-8000-000000000a0a', 'c2000000-0000-4000-8000-000000000001', 'a9000000-0000-4000-8000-000000000003'),
  ('a0000000-0000-4000-8000-000000000a0a', 'c2000000-0000-4000-8000-000000000002', 'a9000000-0000-4000-8000-000000000002'),
  ('a0000000-0000-4000-8000-000000000a0a', 'c2000000-0000-4000-8000-000000000004', 'a9000000-0000-4000-8000-000000000005'),
  ('b0000000-0000-4000-8000-000000000b0b', 'b2000000-0000-4000-8000-000000000001', 'b9000000-0000-4000-8000-000000000001');

-- Students: S1 and S2 in 10A (this year), S3 in 10B, S4 left 10A (withdrawn), S5 is in 10A next year only, S6 in 10C
INSERT INTO public.enrollments (tenant_id, student_id, class_id, academic_year_id, status, enrolled_at) VALUES
  ('a0000000-0000-4000-8000-000000000a0a', 'c3000000-0000-4000-8000-000000000001', 'c7000000-0000-4000-8000-00000000000a', 'a5000000-0000-4000-8000-000000000001', 'active',    now() - interval '3 days'),
  ('a0000000-0000-4000-8000-000000000a0a', 'a3000000-0000-4000-8000-000000000002', 'c7000000-0000-4000-8000-00000000000a', 'a5000000-0000-4000-8000-000000000001', 'active',    now() - interval '2 days'),
  ('a0000000-0000-4000-8000-000000000a0a', 'a3000000-0000-4000-8000-000000000003', 'a7000000-0000-4000-8000-00000000000b', 'a5000000-0000-4000-8000-000000000001', 'active',    now() - interval '1 day'),
  ('a0000000-0000-4000-8000-000000000a0a', 'a3000000-0000-4000-8000-000000000004', 'c7000000-0000-4000-8000-00000000000a', 'a5000000-0000-4000-8000-000000000001', 'withdrawn', now() - interval '1 day'),
  ('a0000000-0000-4000-8000-000000000a0a', 'a3000000-0000-4000-8000-000000000005', 'c7000000-0000-4000-8000-00000000000a', 'a5000000-0000-4000-8000-000000000002', 'active',    now() - interval '1 hour'),
  ('a0000000-0000-4000-8000-000000000a0a', 'a3000000-0000-4000-8000-000000000006', 'a7000000-0000-4000-8000-00000000000c', 'a5000000-0000-4000-8000-000000000001', 'active',    now()),
  ('b0000000-0000-4000-8000-000000000b0b', 'b3000000-0000-4000-8000-000000000001', 'b7000000-0000-4000-8000-00000000000a', 'b5000000-0000-4000-8000-000000000001', 'active',    now());

-- 105 more students in 10E, for the 100-row limit
CREATE TABLE rls_test.bulk AS SELECT gen_random_uuid() AS id, g FROM generate_series(1, 105) g;
INSERT INTO auth.users (id, email) SELECT id, 'bulk' || g || '-0043@test' FROM rls_test.bulk;
INSERT INTO public.profiles (id, tenant_id, full_name, email)
SELECT id, 'a0000000-0000-4000-8000-000000000a0a', 'Bulk ' || lpad(g::text, 3, '0'), 'bulk' || g || '-0043@test' FROM rls_test.bulk;
INSERT INTO public.memberships (tenant_id, profile_id, role)
SELECT 'a0000000-0000-4000-8000-000000000a0a', id, 'student' FROM rls_test.bulk;
INSERT INTO public.enrollments (tenant_id, student_id, class_id, academic_year_id, enrolled_at)
SELECT 'a0000000-0000-4000-8000-000000000a0a', id, 'a7000000-0000-4000-8000-00000000000e',
       'a5000000-0000-4000-8000-000000000001', now() - (g || ' minutes')::interval FROM rls_test.bulk;

-- ---------------------------------------------------------------------------
-- 1. my_classes: teacher t1 (Maths in 10A and 10B)
-- ---------------------------------------------------------------------------

SELECT rls_test.login('c2000000-0000-4000-8000-000000000001');
SET LOCAL ROLE authenticated;

SELECT rls_test.is('t1 sees only the classes they are assigned to, newest first (not 10C, not 10E, not school B)',
  rls_test.list_of(public.my_classes(), 'classes', 'name'), '10B,10A');
SELECT rls_test.is('the answer has the year, the classes and the paging, nothing else',
  rls_test.keys(public.my_classes()), 'classes,paging,year');
SELECT rls_test.is('each class has what a list needs',
  rls_test.keys(public.my_classes() -> 'classes' -> 0), 'course_count,created_at,grade_level,id,name,student_count,subject_count');
SELECT rls_test.is('the year is the current academic year', public.my_classes() -> 'year' ->> 'name', 'Year 1');
SELECT rls_test.is('counts per class: subjects they teach / their courses this year / active students',
  rls_test.class_counts(public.my_classes()), '10B:1/1/1,10A:1/2/2');
SELECT rls_test.is('a class where they teach nothing does not appear even though it exists in the school',
  (rls_test.list_of(public.my_classes(), 'classes', 'name') LIKE '%10C%')::text, 'false');

SELECT rls_test.is('another academic year: its courses and its students',
  rls_test.class_counts(public.my_classes(p_year_id => 'a5000000-0000-4000-8000-000000000002')), '10B:1/0/0,10A:1/1/1');
SELECT rls_test.is('...and the answer names that year',
  public.my_classes(p_year_id => 'a5000000-0000-4000-8000-000000000002') -> 'year' ->> 'name', 'Year 2');
SELECT rls_test.refused('an academic year that does not exist is refused',
  $$SELECT public.my_classes(p_year_id => '99999999-9999-4999-8999-999999999999')$$, 'year_not_found');
SELECT rls_test.refused('an academic year of another school is refused',
  $$SELECT public.my_classes(p_year_id => 'b5000000-0000-4000-8000-000000000001')$$, 'year_not_found');

-- paging
SELECT rls_test.is('the default page size is 20', public.my_classes() -> 'paging' ->> 'page_size', '20');
SELECT rls_test.is('everything fits on one page: no next cursor', coalesce(public.my_classes() -> 'paging' ->> 'next_cursor', 'none'), 'none');
SELECT rls_test.is('a full page has a next cursor',
  (public.my_classes(p_page_size => 1) -> 'paging' ->> 'next_cursor' IS NOT NULL)::text, 'true');
SELECT rls_test.is('a page that ends exactly at the last class has no next cursor',
  coalesce(public.my_classes(p_page_size => 2) -> 'paging' ->> 'next_cursor', 'none'), 'none');
SELECT rls_test.is('walking in pages of 1 gives every class once, in order', rls_test.walk_classes(1), '2:10B,10A');
SELECT rls_test.is('walking in pages of 2 gives every class once, in order', rls_test.walk_classes(2), '1:10B,10A');
SELECT rls_test.is('a page size over 100 is cut to 100', public.my_classes(p_page_size => 100000) -> 'paging' ->> 'page_size', '100');
SELECT rls_test.is('a page size of 1 is allowed', public.my_classes(p_page_size => 1) -> 'paging' ->> 'page_size', '1');
SELECT rls_test.refused('a cursor that is not a cursor is refused', $$SELECT public.my_classes(p_cursor => 'garbage')$$, 'invalid_cursor');
SELECT rls_test.refused('a cursor with a bad id is refused',
  format('SELECT public.my_classes(p_cursor => %L)', rls_test.cursor_of('{"c":"2026-01-01T00:00:00.000000Z","i":"nope","d":"newest"}')), 'invalid_cursor');
SELECT rls_test.refused('a cursor with a bad time is refused',
  format('SELECT public.my_classes(p_cursor => %L)', rls_test.cursor_of('{"c":"yesterday","i":"c7000000-0000-4000-8000-00000000000a","d":"newest"}')), 'invalid_cursor');
SELECT rls_test.refused('a cursor for the other direction is refused',
  format('SELECT public.my_classes(p_cursor => %L)', rls_test.cursor_of('{"c":"2026-01-01T00:00:00.000000Z","i":"c7000000-0000-4000-8000-00000000000a","d":"oldest"}')), 'invalid_cursor');
SELECT rls_test.refused('a cursor that is JSON but not an object is refused',
  format('SELECT public.my_classes(p_cursor => %L)', rls_test.cursor_of('[1,2]')), 'invalid_cursor');
RESET ROLE;

-- No current year: classes still show, with no courses and no students
UPDATE public.academic_years SET is_current = false WHERE id = 'a5000000-0000-4000-8000-000000000001';
SELECT rls_test.login('c2000000-0000-4000-8000-000000000001');
SET LOCAL ROLE authenticated;
SELECT rls_test.is('with no current year the classes still show, without courses or students',
  rls_test.class_counts(public.my_classes()), '10B:1/0/0,10A:1/0/0');
SELECT rls_test.is('...and the year is null', jsonb_typeof(public.my_classes() -> 'year'), 'null');
RESET ROLE;
UPDATE public.academic_years SET is_current = true WHERE id = 'a5000000-0000-4000-8000-000000000001';

-- ---------------------------------------------------------------------------
-- 2. my_classes: other teachers, and who may ask
-- ---------------------------------------------------------------------------

SELECT rls_test.login('c2000000-0000-4000-8000-000000000002');
SET LOCAL ROLE authenticated;
SELECT rls_test.is('t2 (Art in 10A) sees only 10A, with their own subject and course counts',
  rls_test.class_counts(public.my_classes()), '10A:1/1/2');
RESET ROLE;

SELECT rls_test.login('c2000000-0000-4000-8000-000000000003');
SET LOCAL ROLE authenticated;
SELECT rls_test.is('a teacher with no assignments gets an empty list',
  jsonb_array_length(public.my_classes() -> 'classes')::text || '|' || coalesce(public.my_classes() -> 'paging' ->> 'next_cursor', 'none'), '0|none');
RESET ROLE;

SELECT rls_test.login('b2000000-0000-4000-8000-000000000001');
SET LOCAL ROLE authenticated;
SELECT rls_test.is('a teacher of another school sees only their own school''s class',
  rls_test.list_of(public.my_classes(), 'classes', 'name'), 'B class');
RESET ROLE;

SELECT rls_test.login('c3000000-0000-4000-8000-000000000001');
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('a student cannot list teacher classes', $$SELECT public.my_classes()$$, 'not_teacher');
SELECT rls_test.refused('a student cannot open a class', $$SELECT public.my_class('c7000000-0000-4000-8000-00000000000a')$$, 'not_teacher');
SELECT rls_test.refused('a student cannot list a class''s students', $$SELECT public.my_class_students('c7000000-0000-4000-8000-00000000000a')$$, 'not_teacher');
RESET ROLE;

SELECT rls_test.login('c1000000-0000-4000-8000-000000000001');
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('a school admin who is not a teacher cannot list teacher classes', $$SELECT public.my_classes()$$, 'not_teacher');
RESET ROLE;

SET LOCAL ROLE anon;
SELECT rls_test.refused('a signed-out caller cannot list classes', $$SELECT public.my_classes()$$, 'permission denied');
SELECT rls_test.refused('a signed-out caller cannot open a class', $$SELECT public.my_class('c7000000-0000-4000-8000-00000000000a')$$, 'permission denied');
SELECT rls_test.refused('a signed-out caller cannot list students', $$SELECT public.my_class_students('c7000000-0000-4000-8000-00000000000a')$$, 'permission denied');
RESET ROLE;

-- A teacher who was removed after their token was issued is refused, even though the token still says teacher
SELECT rls_test.login('c2000000-0000-4000-8000-000000000002');
UPDATE public.memberships SET status = 'removed' WHERE profile_id = 'c2000000-0000-4000-8000-000000000002' AND role = 'teacher';
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('a removed teacher is refused with a token that still says teacher', $$SELECT public.my_classes()$$, 'not_teacher');
RESET ROLE;
UPDATE public.memberships SET status = 'active' WHERE profile_id = 'c2000000-0000-4000-8000-000000000002' AND role = 'teacher';

-- ---------------------------------------------------------------------------
-- 3. my_class: the subjects the teacher teaches in one class, and their courses
-- ---------------------------------------------------------------------------

SELECT rls_test.login('c2000000-0000-4000-8000-000000000001');
SET LOCAL ROLE authenticated;

SELECT rls_test.is('opening 10A: the answer has the class, year, student count, subjects and courses',
  rls_test.keys(public.my_class('c7000000-0000-4000-8000-00000000000a')), 'class,courses,student_count,subjects,year');
SELECT rls_test.is('the class is named', public.my_class('c7000000-0000-4000-8000-00000000000a') -> 'class' ->> 'name', '10A');
SELECT rls_test.is('t1 sees only the subject they teach in 10A (Maths, not Art)',
  rls_test.list_of(public.my_class('c7000000-0000-4000-8000-00000000000a'), 'subjects', 'subject_name'), 'Maths');
SELECT rls_test.is('each subject has what a screen needs',
  rls_test.keys(public.my_class('c7000000-0000-4000-8000-00000000000a') -> 'subjects' -> 0), 'class_subject_id,role,subject_id,subject_name');
SELECT rls_test.is('t1 sees the Maths courses of this year, in term order (not the Art course, not next year''s)',
  rls_test.list_of(public.my_class('c7000000-0000-4000-8000-00000000000a'), 'courses', 'course_name'), 'Maths 10A T1,Maths 10A T2');
SELECT rls_test.is('each course has what a screen needs',
  rls_test.keys(public.my_class('c7000000-0000-4000-8000-00000000000a') -> 'courses' -> 0),
  'class_subject_id,course_id,course_name,status,subject_name,term_id,term_is_current,term_name,term_start');
SELECT rls_test.is('a course shows its term',
  public.my_class('c7000000-0000-4000-8000-00000000000a') -> 'courses' -> 0 ->> 'term_name', 'Term 1');
SELECT rls_test.is('the student count is the active students of this year',
  public.my_class('c7000000-0000-4000-8000-00000000000a') ->> 'student_count', '2');
SELECT rls_test.is('next year''s course and student count',
  rls_test.list_of(public.my_class('c7000000-0000-4000-8000-00000000000a', 'a5000000-0000-4000-8000-000000000002'), 'courses', 'course_name')
  || '|' || (public.my_class('c7000000-0000-4000-8000-00000000000a', 'a5000000-0000-4000-8000-000000000002') ->> 'student_count'),
  'Maths 10A T3|1');
SELECT rls_test.is('10B shows its own Maths course',
  rls_test.list_of(public.my_class('a7000000-0000-4000-8000-00000000000b'), 'courses', 'course_name'), 'Maths 10B T1');

SELECT rls_test.refused('a class where the teacher teaches nothing is "not found"',
  $$SELECT public.my_class('a7000000-0000-4000-8000-00000000000c')$$, 'class_not_found');
SELECT rls_test.refused('a class of another school is "not found"',
  $$SELECT public.my_class('b7000000-0000-4000-8000-00000000000a')$$, 'class_not_found');
SELECT rls_test.refused('a class that does not exist is "not found"',
  $$SELECT public.my_class('99999999-9999-4999-8999-999999999999')$$, 'class_not_found');
SELECT rls_test.refused('an academic year of another school is refused',
  $$SELECT public.my_class('c7000000-0000-4000-8000-00000000000a', 'b5000000-0000-4000-8000-000000000001')$$, 'year_not_found');
RESET ROLE;

SELECT rls_test.login('c2000000-0000-4000-8000-000000000002');
SET LOCAL ROLE authenticated;
SELECT rls_test.is('t2 opening 10A sees only Art and its course',
  rls_test.list_of(public.my_class('c7000000-0000-4000-8000-00000000000a'), 'subjects', 'subject_name') || '|' ||
  rls_test.list_of(public.my_class('c7000000-0000-4000-8000-00000000000a'), 'courses', 'course_name'), 'Art|Art 10A T1');
SELECT rls_test.refused('t2 cannot open 10B', $$SELECT public.my_class('a7000000-0000-4000-8000-00000000000b')$$, 'class_not_found');
RESET ROLE;

SELECT rls_test.login('c2000000-0000-4000-8000-000000000003');
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('an unassigned teacher cannot open 10A', $$SELECT public.my_class('c7000000-0000-4000-8000-00000000000a')$$, 'class_not_found');
RESET ROLE;

SELECT rls_test.login('b2000000-0000-4000-8000-000000000001');
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('a teacher of another school cannot open 10A', $$SELECT public.my_class('c7000000-0000-4000-8000-00000000000a')$$, 'class_not_found');
RESET ROLE;

-- ---------------------------------------------------------------------------
-- 4. my_class_students: who is in the class, paged
-- ---------------------------------------------------------------------------

SELECT rls_test.login('c2000000-0000-4000-8000-000000000001');
SET LOCAL ROLE authenticated;

SELECT rls_test.is('the answer has the year, the students and the paging',
  rls_test.keys(public.my_class_students('c7000000-0000-4000-8000-00000000000a')), 'paging,students,year');
SELECT rls_test.is('10A: the active students of this year, most recently enrolled first (not the withdrawn one, not next year''s)',
  rls_test.list_of(public.my_class_students('c7000000-0000-4000-8000-00000000000a'), 'students', 'full_name'), 'S2,S1');
SELECT rls_test.is('each student has name, email and student number, nothing else',
  rls_test.keys(public.my_class_students('c7000000-0000-4000-8000-00000000000a') -> 'students' -> 0), 'email,enrolled_at,full_name,id,student_number');
SELECT rls_test.is('next year''s students of 10A',
  rls_test.list_of(public.my_class_students('c7000000-0000-4000-8000-00000000000a', 'a5000000-0000-4000-8000-000000000002'), 'students', 'full_name'), 'S5');
SELECT rls_test.is('10B has its own student', rls_test.list_of(public.my_class_students('a7000000-0000-4000-8000-00000000000b'), 'students', 'full_name'), 'S3');
SELECT rls_test.is('walking 10A in pages of 1 gives every student once, in order', rls_test.walk_students('c7000000-0000-4000-8000-00000000000a', 1), '2:S2,S1');
SELECT rls_test.is('a page that ends exactly at the last student has no next cursor',
  coalesce(public.my_class_students('c7000000-0000-4000-8000-00000000000a', p_page_size => 2) -> 'paging' ->> 'next_cursor', 'none'), 'none');
SELECT rls_test.refused('a cursor that is not a cursor is refused',
  $$SELECT public.my_class_students('c7000000-0000-4000-8000-00000000000a', p_cursor => 'garbage')$$, 'invalid_cursor');

SELECT rls_test.refused('students of a class where the teacher teaches nothing are not shown',
  $$SELECT public.my_class_students('a7000000-0000-4000-8000-00000000000c')$$, 'class_not_found');
SELECT rls_test.refused('students of another school''s class are not shown',
  $$SELECT public.my_class_students('b7000000-0000-4000-8000-00000000000a')$$, 'class_not_found');
RESET ROLE;

SELECT rls_test.login('c2000000-0000-4000-8000-000000000002');
SET LOCAL ROLE authenticated;
SELECT rls_test.is('t2 teaches Art in 10A, so they see all of 10A''s students',
  rls_test.list_of(public.my_class_students('c7000000-0000-4000-8000-00000000000a'), 'students', 'full_name'), 'S2,S1');
SELECT rls_test.refused('...but not 10B''s', $$SELECT public.my_class_students('a7000000-0000-4000-8000-00000000000b')$$, 'class_not_found');
RESET ROLE;

SELECT rls_test.login('c2000000-0000-4000-8000-000000000003');
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('an unassigned teacher sees no students', $$SELECT public.my_class_students('c7000000-0000-4000-8000-00000000000a')$$, 'class_not_found');
RESET ROLE;

SELECT rls_test.login('b2000000-0000-4000-8000-000000000001');
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('a teacher of another school sees no students of school A', $$SELECT public.my_class_students('c7000000-0000-4000-8000-00000000000a')$$, 'class_not_found');
SELECT rls_test.is('...but sees their own', rls_test.list_of(public.my_class_students('b7000000-0000-4000-8000-00000000000a'), 'students', 'full_name'), 'sb-0043');
RESET ROLE;

-- ---------------------------------------------------------------------------
-- 5. The 100-row limit: teacher t4 and a class of 105 students
-- ---------------------------------------------------------------------------

SELECT rls_test.login('c2000000-0000-4000-8000-000000000004');
SET LOCAL ROLE authenticated;
SELECT rls_test.is('the class count is exact even above 100', rls_test.class_counts(public.my_classes()), '10E:1/1/105');
SELECT rls_test.is('a huge page size gives 100 students and a next cursor',
  jsonb_array_length(public.my_class_students('a7000000-0000-4000-8000-00000000000e', p_page_size => 100000) -> 'students')::text || '|' ||
  (public.my_class_students('a7000000-0000-4000-8000-00000000000e', p_page_size => 100000) -> 'paging' ->> 'next_cursor' IS NOT NULL)::text, '100|true');
SELECT public.my_class_students('a7000000-0000-4000-8000-00000000000e', p_page_size => 100000) -> 'paging' ->> 'next_cursor' AS cur100 \gset
SELECT rls_test.is('...and the last 5 on the second page, with no next cursor',
  jsonb_array_length(public.my_class_students('a7000000-0000-4000-8000-00000000000e', p_page_size => 100000, p_cursor => :'cur100') -> 'students')::text || '|' ||
  coalesce(public.my_class_students('a7000000-0000-4000-8000-00000000000e', p_page_size => 100000, p_cursor => :'cur100') -> 'paging' ->> 'next_cursor', 'none'), '5|none');
SELECT rls_test.is('with the default page size, 20 students per page',
  jsonb_array_length(public.my_class_students('a7000000-0000-4000-8000-00000000000e') -> 'students')::text, '20');
SELECT rls_test.is('walking all 105 students in pages of 50 gives every student once',
  (SELECT (string_to_array(rls_test.walk_students('a7000000-0000-4000-8000-00000000000e', 50), ':'))[1]), '3');
RESET ROLE;

\echo 'All 0043 tests passed. Rolling back.'
ROLLBACK;