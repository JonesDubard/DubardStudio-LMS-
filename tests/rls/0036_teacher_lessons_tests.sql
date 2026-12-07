-- Tests for 0036 (US-045): a teacher drafts, publishes, unpublishes, edits and lists lessons.
-- Run on a database with 0001-0036 applied; rolled back at the end.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f tests/rls/0036_teacher_lessons_tests.sql
-- Each check prints "ok - ..."; the first failure stops the script with "FAIL - ...".
--
-- What is checked, by task:
--   US-045.1  a new lesson is a draft, owned by its author; only a teacher assigned to the course can create one
--   US-045.2  a draft is seen by its author and nobody else
--   US-045.3  publishing sets published_at, unpublishing clears it; students of the class see it only while published
--   US-045.4  the author, or another teacher assigned to the course, can edit; nobody else can
--   US-045.5  my_lessons(): own lessons only, filters (class, subject, term, status), order, paging, who may call it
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


-- ---------------------------------------------------------------------------
-- Helpers for this file
-- ---------------------------------------------------------------------------

-- Names for things made in the test, so checks read "t1", "L2", "co1".
CREATE FUNCTION rls_test.name_it(n text, i uuid) RETURNS uuid LANGUAGE sql AS $$
  INSERT INTO rls_test.ids VALUES (n, i) RETURNING id
$$;

-- Act as a signed-in user of a school: set the token, then take the authenticated role.
CREATE FUNCTION rls_test.act(who text, school text, roles text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  RESET ROLE;
  PERFORM set_config('request.jwt.claims', rls_test.claims(rls_test.id(who), rls_test.id(school), roles), true);
  SET LOCAL ROLE authenticated;
END $$;

-- Back to the table owner with no signed-in user (what a migration or a job sees).
CREATE FUNCTION rls_test.owner() RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  RESET ROLE;
  PERFORM set_config('request.jwt.claims', '', true);
END $$;

-- Anonymous caller.
CREATE FUNCTION rls_test.anon_caller() RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  RESET ROLE;
  PERFORM set_config('request.jwt.claims', '{"role":"anon"}', true);
  SET LOCAL ROLE anon;
END $$;

-- Does the current user see this lesson? (RLS applies: this runs as the caller.)
CREATE FUNCTION rls_test.sees(lesson text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN EXISTS (SELECT 1 FROM public.lessons WHERE id = rls_test.id(lesson)) THEN 'yes' ELSE 'no' END
$$;

-- How many rows did this statement change? (as the caller)
CREATE FUNCTION rls_test.rows(stmt text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE n bigint;
BEGIN
  EXECUTE stmt;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n::text;
END $$;

-- The statement must not change anything: refused with an error, or it matches no row.
CREATE FUNCTION rls_test.blocked(label text, stmt text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE n bigint;
BEGIN
  BEGIN
    EXECUTE stmt;
    GET DIAGNOSTICS n = ROW_COUNT;
  EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'ok - % (refused: %)', label, SQLERRM; RETURN;
  END;
  IF n > 0 THEN RAISE EXCEPTION 'FAIL - % (changed % row(s))', label, n; END IF;
  RAISE NOTICE 'ok - % (no row matched)', label;
END $$;

-- One lesson field as the owner would see it, e.g. rls_test.field('L1', 'status').
CREATE FUNCTION rls_test.field(lesson text, col text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v text;
BEGIN
  EXECUTE format('SELECT %I::text FROM public.lessons WHERE id = $1', col) INTO v USING rls_test.id(lesson);
  RETURN v;
END $$;

-- A lesson made by the owner with a fixed age, so the order in the list is known.
CREATE FUNCTION rls_test.mk(n text, school text, course text, lesson_status text, author text, age interval) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM rls_test.name_it(n, rls_test.put('lessons', jsonb_build_object(
    'tenant_id', rls_test.id(school), 'course_id', rls_test.id(course), 'title', 'Lesson ' || n,
    'status', lesson_status, 'created_by', rls_test.id(author), 'created_at', now() - age)));
END $$;

-- What a signed-out caller gets from the lessons table: 'none' if it is empty or refused.
CREATE FUNCTION rls_test.anon_count() RETURNS text LANGUAGE plpgsql AS $$
DECLARE n bigint;
BEGIN
  SELECT count(*) INTO n FROM public.lessons;
  RETURN CASE WHEN n = 0 THEN 'none' ELSE n::text END;
EXCEPTION WHEN insufficient_privilege THEN RETURN 'none';
END $$;

-- Titles, in order, of one answer of my_lessons.
CREATE FUNCTION rls_test.names(answer jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(i.name, ',' ORDER BY e.ord), '')
  FROM jsonb_array_elements(answer -> 'lessons') WITH ORDINALITY AS e(l, ord)
  JOIN rls_test.ids i ON i.id = (e.l ->> 'id')::uuid
$$;

-- Walk every page of my_lessons with a page size; "<pages>:<names in order>".
CREATE FUNCTION rls_test.walk(size integer) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  cur text := NULL;
  ans jsonb;
  pages integer := 0;
  all_names text := '';
  chunk text;
BEGIN
  LOOP
    ans := public.my_lessons(p_page_size => size, p_cursor => cur);
    pages := pages + 1;
    chunk := rls_test.names(ans);
    all_names := all_names || CASE WHEN all_names = '' OR chunk = '' THEN '' ELSE ',' END || chunk;
    cur := ans -> 'paging' ->> 'next_cursor';
    EXIT WHEN cur IS NULL OR pages > 200;
  END LOOP;
  RETURN pages || ':' || all_names;
END $$;

-- A cursor with the same shape as the paging helper's, for the error checks.
CREATE FUNCTION rls_test.cursor_of(body text) RETURNS text LANGUAGE sql AS $$
  SELECT rtrim(translate(replace(encode(convert_to(body, 'UTF8'), 'base64'), E'\n', ''), '+/', '-_'), '=')
$$;

GRANT USAGE ON SCHEMA rls_test TO service_role, authenticated, anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO service_role, authenticated, anon;
GRANT SELECT ON rls_test.ids TO service_role, authenticated, anon;

-- ---------------------------------------------------------------------------
-- Two schools, created the way the platform creates them
--   A: admin adm; teachers t1 (the author), t2 (also teaches Class 1 Maths), t3 (teaches nothing), t4 (many lessons);
--      students s1 (Class 1), s2 (Class 2), s3 (not in any class)
--   B: teacher bt1, with one published lesson
-- Classes C1 and C2; subjects Maths and Art; class-subjects CS1 = C1 Maths, CS2 = C2 Art, CS3 = C1 Art, CS4 = C2 Maths.
-- Terms: T1 is the school's first term, T2 is a term of a later year (students are enrolled in the first year only).
-- Courses: co1 = CS1 in T1, co3 = CS1 in T2, co2 = CS2 in T1, co4 = CS3 in T1, co5 = CS4 in T1 (nobody teaches it).
-- t1 teaches CS1, CS2, CS3. t2 teaches CS1. t4 teaches CS1.
-- ---------------------------------------------------------------------------

INSERT INTO auth.users (id, email) VALUES
  ('f4500000-0a45-4a45-8a45-000000000001', 'pa45@test'),
  ('a4500000-0a45-4a45-8a45-000000000001', 'adm-a@test'),
  ('a4500000-0a45-4a45-8a45-000000000011', 't1-a@test'),
  ('a4500000-0a45-4a45-8a45-000000000012', 't2-a@test'),
  ('a4500000-0a45-4a45-8a45-000000000013', 't3-a@test'),
  ('a4500000-0a45-4a45-8a45-000000000014', 't4-a@test'),
  ('a4500000-0a45-4a45-8a45-000000000021', 's1-a@test'),
  ('a4500000-0a45-4a45-8a45-000000000022', 's2-a@test'),
  ('a4500000-0a45-4a45-8a45-000000000023', 's3-a@test'),
  ('b4500000-0a45-4a45-8a45-000000000002', 'bt1-b@test');
INSERT INTO public.platform_admins (id, full_name, email, is_active)
VALUES ('f4500000-0a45-4a45-8a45-000000000001', 'PA', 'pa45@test', true);

SET LOCAL ROLE service_role;
SELECT public.provision_tenant('School A', 't45-a', 'Ama', 'ama@t45a.test', 'f4500000-0a45-4a45-8a45-000000000001');
SELECT public.provision_tenant('School B', 't45-b', 'Bo',  'bo@t45b.test',  'f4500000-0a45-4a45-8a45-000000000001');
RESET ROLE;

INSERT INTO rls_test.ids SELECT 'a', id FROM public.tenants WHERE subdomain = 't45-a';
INSERT INTO rls_test.ids SELECT 'b', id FROM public.tenants WHERE subdomain = 't45-b';

INSERT INTO rls_test.ids VALUES
  ('adm', 'a4500000-0a45-4a45-8a45-000000000001'), ('t1', 'a4500000-0a45-4a45-8a45-000000000011'),
  ('t2', 'a4500000-0a45-4a45-8a45-000000000012'),  ('t3', 'a4500000-0a45-4a45-8a45-000000000013'),
  ('t4', 'a4500000-0a45-4a45-8a45-000000000014'),
  ('s1', 'a4500000-0a45-4a45-8a45-000000000021'),  ('s2', 'a4500000-0a45-4a45-8a45-000000000022'),
  ('s3', 'a4500000-0a45-4a45-8a45-000000000023'),  ('bt1', 'b4500000-0a45-4a45-8a45-000000000002');

INSERT INTO public.profiles (id, tenant_id, full_name, email)
SELECT u.id, CASE WHEN u.id::text LIKE 'a%' THEN rls_test.id('a') ELSE rls_test.id('b') END, u.email, u.email
FROM auth.users u WHERE u.id::text ~ '^[ab]4500000-0a45-4a45-8a45-'
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.memberships (tenant_id, profile_id, role) VALUES
  (rls_test.id('a'), rls_test.id('adm'), 'school_admin'),
  (rls_test.id('a'), rls_test.id('t1'), 'teacher'),
  (rls_test.id('a'), rls_test.id('t2'), 'teacher'),
  (rls_test.id('a'), rls_test.id('t3'), 'teacher'),
  (rls_test.id('a'), rls_test.id('t4'), 'teacher'),
  (rls_test.id('a'), rls_test.id('s1'), 'student'),
  (rls_test.id('a'), rls_test.id('s2'), 'student'),
  (rls_test.id('a'), rls_test.id('s3'), 'student'),
  (rls_test.id('b'), rls_test.id('bt1'), 'teacher');

\o /dev/null
SELECT rls_test.name_it('C1',     rls_test.put('classes',  jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Class 1')));
SELECT rls_test.name_it('C2',     rls_test.put('classes',  jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Class 2')));
SELECT rls_test.name_it('Maths',  rls_test.put('subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Maths')));
SELECT rls_test.name_it('Art',    rls_test.put('subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Art')));
SELECT rls_test.name_it('CS1', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'class_id', rls_test.id('C1'), 'subject_id', rls_test.id('Maths'))));
SELECT rls_test.name_it('CS2', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'class_id', rls_test.id('C2'), 'subject_id', rls_test.id('Art'))));
SELECT rls_test.name_it('CS3', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'class_id', rls_test.id('C1'), 'subject_id', rls_test.id('Art'))));
SELECT rls_test.name_it('CS4', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'class_id', rls_test.id('C2'), 'subject_id', rls_test.id('Maths'))));

SELECT rls_test.name_it('T1', (SELECT id FROM public.terms WHERE tenant_id = rls_test.id('a') ORDER BY start_date, sequence LIMIT 1));
SELECT rls_test.name_it('Y1', (SELECT academic_year_id FROM public.terms WHERE id = rls_test.id('T1')));
SELECT rls_test.name_it('Y2', rls_test.put('academic_years', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Later year',
         'start_date', '2090-09-01', 'end_date', '2091-07-31')));
SELECT rls_test.name_it('T2', rls_test.put('terms', jsonb_build_object('tenant_id', rls_test.id('a'), 'academic_year_id', rls_test.id('Y2'),
         'name', 'Later term', 'start_date', '2090-09-01', 'end_date', '2090-12-20', 'sequence', 1)));

SELECT rls_test.name_it('co1', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Maths C1 T1', 'class_subject_id', rls_test.id('CS1'), 'term_id', rls_test.id('T1'))));
SELECT rls_test.name_it('co3', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Maths C1 T2', 'class_subject_id', rls_test.id('CS1'), 'term_id', rls_test.id('T2'))));
SELECT rls_test.name_it('co2', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Art C2 T1',   'class_subject_id', rls_test.id('CS2'), 'term_id', rls_test.id('T1'))));
SELECT rls_test.name_it('co4', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Art C1 T1',   'class_subject_id', rls_test.id('CS3'), 'term_id', rls_test.id('T1'))));
SELECT rls_test.name_it('co5', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Maths C2 T1', 'class_subject_id', rls_test.id('CS4'), 'term_id', rls_test.id('T1'))));

SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('a'), 'teacher_id', rls_test.id('t1'), 'class_subject_id', rls_test.id('CS1')));
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('a'), 'teacher_id', rls_test.id('t1'), 'class_subject_id', rls_test.id('CS2')));
SELECT rls_test.name_it('t1_cs3', rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('a'), 'teacher_id', rls_test.id('t1'), 'class_subject_id', rls_test.id('CS3'))));
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('a'), 'teacher_id', rls_test.id('t2'), 'class_subject_id', rls_test.id('CS1')));
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('a'), 'teacher_id', rls_test.id('t4'), 'class_subject_id', rls_test.id('CS1')));

SELECT rls_test.put('enrollments', jsonb_build_object('tenant_id', rls_test.id('a'), 'student_id', rls_test.id('s1'), 'class_id', rls_test.id('C1'), 'academic_year_id', rls_test.id('Y1')));
SELECT rls_test.put('enrollments', jsonb_build_object('tenant_id', rls_test.id('a'), 'student_id', rls_test.id('s2'), 'class_id', rls_test.id('C2'), 'academic_year_id', rls_test.id('Y1')));

SELECT rls_test.name_it('cl_b', rls_test.put('classes',  jsonb_build_object('tenant_id', rls_test.id('b'), 'name', 'B class')));
SELECT rls_test.name_it('su_b', rls_test.put('subjects', jsonb_build_object('tenant_id', rls_test.id('b'), 'name', 'B subject')));
SELECT rls_test.name_it('cs_b', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('b'), 'class_id', rls_test.id('cl_b'), 'subject_id', rls_test.id('su_b'))));
SELECT rls_test.name_it('co_b', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('b'), 'class_subject_id', rls_test.id('cs_b'),
         'term_id', (SELECT id FROM public.terms WHERE tenant_id = rls_test.id('b') ORDER BY start_date, sequence LIMIT 1))));
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('b'), 'teacher_id', rls_test.id('bt1'), 'class_subject_id', rls_test.id('cs_b')));

-- t1's lessons, oldest first: L6 (-6d) L1 (-5d) L2 (-4d) L3 and L3b (-3d, the same moment) L4 (-2d) L5 (-1d)
SELECT rls_test.mk('L6',  'a', 'co4', 'published', 't1', interval '6 days');
SELECT rls_test.mk('L1',  'a', 'co1', 'draft',     't1', interval '5 days');
SELECT rls_test.mk('L2',  'a', 'co1', 'published', 't1', interval '4 days');
SELECT rls_test.mk('L3',  'a', 'co3', 'published', 't1', interval '3 days');
SELECT rls_test.mk('L3b', 'a', 'co1', 'published', 't1', interval '3 days');
SELECT rls_test.mk('L4',  'a', 'co1', 'archived',  't1', interval '2 days');
SELECT rls_test.mk('L5',  'a', 'co2', 'draft',     't1', interval '1 day');
-- Fixed ids for the two lessons made at the same moment, so the expected order is always L3b before L3
-- (the higher id comes first), the opposite of the order they were made in.
UPDATE public.lessons SET id = 'cccccccc-0a45-4a45-8a45-000000000001' WHERE id = rls_test.id('L3');
UPDATE public.lessons SET id = 'cccccccc-0a45-4a45-8a45-000000000002' WHERE id = rls_test.id('L3b');
UPDATE rls_test.ids SET id = 'cccccccc-0a45-4a45-8a45-000000000001' WHERE name = 'L3';
UPDATE rls_test.ids SET id = 'cccccccc-0a45-4a45-8a45-000000000002' WHERE name = 'L3b';
-- t2's own lessons in the same course as t1's
SELECT rls_test.mk('T2P', 'a', 'co1', 'published', 't2', interval '1 hour');
SELECT rls_test.mk('T2D', 'a', 'co1', 'draft',     't2', interval '2 hours');
-- School B
SELECT rls_test.mk('LB',  'b', 'co_b', 'published', 'bt1', interval '1 day');
\o

SELECT rls_test.is('setup: a draft made by the owner has no published_at, a published one has it',
  coalesce(rls_test.field('L1', 'published_at'), '') || '|' || (rls_test.field('L2', 'published_at') IS NOT NULL)::text, '|true');

-- ---------------------------------------------------------------------------
-- US-045.1  A teacher creates a lesson as a draft
-- ---------------------------------------------------------------------------

SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
INSERT INTO public.lessons (tenant_id, course_id, title, description, created_by)
VALUES (rls_test.id('a'), rls_test.id('co1'), 'Fractions', 'Halves and quarters', rls_test.id('t1'))
RETURNING id AS new_lesson \gset
SELECT rls_test.owner() \gset
INSERT INTO rls_test.ids VALUES ('NEW', :'new_lesson');
SELECT rls_test.act('t1', 'a', '["teacher"]') \gset

SELECT rls_test.is('a new lesson is a draft', rls_test.field('NEW', 'status'), 'draft');
SELECT rls_test.is('a new lesson has no published_at', coalesce(rls_test.field('NEW', 'published_at'), 'none'), 'none');
SELECT rls_test.is('a new lesson belongs to the teacher who made it', rls_test.field('NEW', 'created_by'), rls_test.id('t1')::text);
SELECT rls_test.is('a new lesson keeps its course, title and description',
  rls_test.field('NEW', 'course_id') || '|' || rls_test.field('NEW', 'title') || '|' || rls_test.field('NEW', 'description'),
  rls_test.id('co1')::text || '|Fractions|Halves and quarters');
SELECT rls_test.is('the new draft is the first thing in the author''s list',
  rls_test.names(public.my_lessons(p_page_size => 1)), 'NEW');

SELECT rls_test.refused('a teacher cannot create a lesson as someone else',
  format('INSERT INTO public.lessons (tenant_id, course_id, title, created_by) VALUES (%L, %L, %L, %L)',
         rls_test.id('a'), rls_test.id('co1'), 'Forged', rls_test.id('t2')), 'created_by must be the signed-in user');
SELECT rls_test.refused('a teacher cannot create a lesson with a publish date',
  format('INSERT INTO public.lessons (tenant_id, course_id, title, created_by, published_at) VALUES (%L, %L, %L, %L, now())',
         rls_test.id('a'), rls_test.id('co1'), 'Early', rls_test.id('t1')), 'database-controlled');
SELECT rls_test.refused('a teacher cannot create a lesson in a course they are not assigned to',
  format('INSERT INTO public.lessons (tenant_id, course_id, title, created_by) VALUES (%L, %L, %L, %L)',
         rls_test.id('a'), rls_test.id('co5'), 'Not mine', rls_test.id('t1')), 'row-level security');
SELECT rls_test.refused('a teacher cannot create a lesson in another school''s course',
  format('INSERT INTO public.lessons (tenant_id, course_id, title, created_by) VALUES (%L, %L, %L, %L)',
         rls_test.id('a'), rls_test.id('co_b'), 'Other school', rls_test.id('t1')), 'row-level security');

SELECT rls_test.act('t3', 'a', '["teacher"]') \gset
SELECT rls_test.refused('an unassigned teacher cannot create a lesson',
  format('INSERT INTO public.lessons (tenant_id, course_id, title, created_by) VALUES (%L, %L, %L, %L)',
         rls_test.id('a'), rls_test.id('co1'), 'Sneaky', rls_test.id('t3')), 'row-level security');

SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.refused('a student cannot create a lesson',
  format('INSERT INTO public.lessons (tenant_id, course_id, title, created_by) VALUES (%L, %L, %L, %L)',
         rls_test.id('a'), rls_test.id('co1'), 'Student lesson', rls_test.id('s1')));

-- ---------------------------------------------------------------------------
-- US-045.2  A draft is visible only to its author
-- ---------------------------------------------------------------------------

SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.is('the author sees their draft', rls_test.sees('NEW'), 'yes');
SELECT rls_test.is('the author sees their draft in a course of another class', rls_test.sees('L5'), 'yes');

SELECT rls_test.act('t2', 'a', '["teacher"]') \gset
SELECT rls_test.is('another teacher of the same course does not see the draft', rls_test.sees('NEW'), 'no');
SELECT rls_test.is('...nor the other draft in that course', rls_test.sees('L1'), 'no');
SELECT rls_test.is('...but does see the author''s published lesson', rls_test.sees('L2'), 'yes');
SELECT rls_test.is('...and the archived one', rls_test.sees('L4'), 'yes');

SELECT rls_test.act('t3', 'a', '["teacher"]') \gset
SELECT rls_test.is('an unassigned teacher does not see the draft', rls_test.sees('NEW'), 'no');
SELECT rls_test.is('an unassigned teacher does not see a published lesson of a course they do not teach', rls_test.sees('L2'), 'no');

SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.is('an enrolled student does not see the draft', rls_test.sees('NEW'), 'no');
SELECT rls_test.is('...nor an older draft in their class', rls_test.sees('L1'), 'no');
SELECT rls_test.is('...nor an archived lesson in their class', rls_test.sees('L4'), 'no');

SELECT rls_test.act('bt1', 'b', '["teacher"]') \gset
SELECT rls_test.is('a teacher of another school does not see the draft', rls_test.sees('NEW'), 'no');
SELECT rls_test.is('...nor a published lesson of this school', rls_test.sees('L2'), 'no');

SELECT rls_test.anon_caller() \gset
SELECT rls_test.is('a signed-out caller sees no lessons', rls_test.anon_count(), 'none');

-- ---------------------------------------------------------------------------
-- US-045.3  Publish sets published_at, unpublish clears it; students of the class see it while it is published
-- ---------------------------------------------------------------------------

SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.is('before: the enrolled student does not see the draft L1', rls_test.sees('L1'), 'no');
SELECT rls_test.is('a published lesson of their class is visible to the enrolled student', rls_test.sees('L2'), 'yes');
SELECT rls_test.is('...but not when the course belongs to a later year they are not enrolled in', rls_test.sees('L3'), 'no');
SELECT rls_test.is('...and so is a published lesson of another subject in their class', rls_test.sees('L6'), 'yes');

SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.is('publishing: the author changes the status', rls_test.rows(format('UPDATE public.lessons SET status = ''published'' WHERE id = %L', rls_test.id('L1'))), '1');
SELECT rls_test.is('publishing sets published_at', (rls_test.field('L1', 'published_at') IS NOT NULL)::text, 'true');
SELECT rls_test.is('the status is published', rls_test.field('L1', 'status'), 'published');

SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.is('after publishing: the student of that class sees it', rls_test.sees('L1'), 'yes');
SELECT rls_test.act('s2', 'a', '["student"]') \gset
SELECT rls_test.is('...a student of another class does not', rls_test.sees('L1'), 'no');
SELECT rls_test.act('s3', 'a', '["student"]') \gset
SELECT rls_test.is('...a student who is in no class does not', rls_test.sees('L1'), 'no');
SELECT rls_test.act('t2', 'a', '["teacher"]') \gset
SELECT rls_test.is('...another teacher of the course now sees it', rls_test.sees('L1'), 'yes');
SELECT rls_test.act('t3', 'a', '["teacher"]') \gset
SELECT rls_test.is('...an unassigned teacher does not', rls_test.sees('L1'), 'no');
SELECT rls_test.act('bt1', 'b', '["teacher"]') \gset
SELECT rls_test.is('...a teacher of another school does not', rls_test.sees('L1'), 'no');

SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.refused('the author cannot choose the publish date',
  format('UPDATE public.lessons SET published_at = now() - interval ''1 year'' WHERE id = %L', rls_test.id('L1')), 'database-controlled');
SELECT rls_test.refused('the author cannot clear published_at without unpublishing',
  format('UPDATE public.lessons SET published_at = NULL WHERE id = %L', rls_test.id('L1')), 'database-controlled');
SELECT rls_test.refused('the author cannot give a draft a publish date',
  format('UPDATE public.lessons SET published_at = now() WHERE id = %L', rls_test.id('L5')), 'database-controlled');

SELECT rls_test.is('unpublishing: the author sets the lesson back to draft',
  rls_test.rows(format('UPDATE public.lessons SET status = ''draft'' WHERE id = %L', rls_test.id('L1'))), '1');
SELECT rls_test.is('unpublishing clears published_at', coalesce(rls_test.field('L1', 'published_at'), 'none'), 'none');
SELECT rls_test.is('the status is draft again', rls_test.field('L1', 'status'), 'draft');

SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.is('after unpublishing: the student no longer sees it', rls_test.sees('L1'), 'no');
SELECT rls_test.act('t2', 'a', '["teacher"]') \gset
SELECT rls_test.is('...nor does the other teacher', rls_test.sees('L1'), 'no');
SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.is('...the author still does', rls_test.sees('L1'), 'yes');

SELECT rls_test.is('publishing again works',
  rls_test.rows(format('UPDATE public.lessons SET status = ''published'' WHERE id = %L', rls_test.id('L1'))), '1');
SELECT rls_test.is('...and sets published_at again', (rls_test.field('L1', 'published_at') IS NOT NULL)::text, 'true');
SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.is('...and the student sees it again', rls_test.sees('L1'), 'yes');

SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.field('L1', 'published_at') AS before_pub \gset
SELECT rls_test.is('editing a published lesson changes the title',
  rls_test.rows(format('UPDATE public.lessons SET title = ''Edited'' WHERE id = %L', rls_test.id('L1'))), '1');
SELECT rls_test.is('...and keeps its published_at', rls_test.field('L1', 'published_at'), :'before_pub');

SELECT rls_test.is('archiving a lesson keeps when it was published',
  rls_test.rows(format('UPDATE public.lessons SET status = ''archived'' WHERE id = %L', rls_test.id('L2'))) || '|' || (rls_test.field('L2', 'published_at') IS NOT NULL)::text, '1|true');
SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.is('...and an archived lesson is hidden from students', rls_test.sees('L2'), 'no');
SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.is('...restoring it publishes it again',
  rls_test.rows(format('UPDATE public.lessons SET status = ''published'' WHERE id = %L', rls_test.id('L2'))), '1');

-- Back to the starting state for the list checks: L1 is a draft again.
SELECT rls_test.is('back to draft for the list checks', rls_test.rows(format('UPDATE public.lessons SET status = ''draft'' WHERE id = %L', rls_test.id('L1'))), '1');

-- The database, not the app, keeps published_at in step with the status.
SELECT rls_test.owner() \gset
UPDATE public.lessons SET published_at = now() WHERE id = rls_test.id('L5');
SELECT rls_test.is('a job cannot leave a draft with a publish date', coalesce(rls_test.field('L5', 'published_at'), 'none'), 'none');
UPDATE public.lessons SET status = 'published', published_at = NULL WHERE id = rls_test.id('L5');
SELECT rls_test.is('a lesson published by a job gets published_at', (rls_test.field('L5', 'published_at') IS NOT NULL)::text, 'true');
UPDATE public.lessons SET status = 'draft' WHERE id = rls_test.id('L5');
SELECT rls_test.is('...and loses it when it goes back to draft', coalesce(rls_test.field('L5', 'published_at'), 'none'), 'none');

-- ---------------------------------------------------------------------------
-- US-045.4  Only the author, or another teacher assigned to the course, can edit
-- ---------------------------------------------------------------------------

SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.is('the author edits their draft',
  rls_test.rows(format('UPDATE public.lessons SET title = ''New title'', description = ''New text'' WHERE id = %L', rls_test.id('L5'))), '1');
SELECT rls_test.is('...and the change is saved', rls_test.field('L5', 'title') || '|' || rls_test.field('L5', 'description'), 'New title|New text');
SELECT rls_test.is('the author edits their published lesson',
  rls_test.rows(format('UPDATE public.lessons SET description = ''Updated'' WHERE id = %L', rls_test.id('L3b'))), '1');

SELECT rls_test.act('t2', 'a', '["teacher"]') \gset
SELECT rls_test.is('another teacher of the course edits a published lesson',
  rls_test.rows(format('UPDATE public.lessons SET title = ''Fixed by t2'' WHERE id = %L', rls_test.id('L2'))), '1');
SELECT rls_test.is('...and the change is saved', rls_test.field('L2', 'title'), 'Fixed by t2');
SELECT rls_test.is('...the lesson still belongs to its author', rls_test.field('L2', 'created_by'), rls_test.id('t1')::text);
SELECT rls_test.blocked('another teacher cannot edit someone''s draft',
  format('UPDATE public.lessons SET title = ''Hijack'' WHERE id = %L', rls_test.id('L5')));
SELECT rls_test.refused('another teacher cannot unpublish the author''s lesson',
  format('UPDATE public.lessons SET status = ''draft'' WHERE id = %L', rls_test.id('L3b')), 'row-level security');
SELECT rls_test.refused('another teacher cannot take over a lesson',
  format('UPDATE public.lessons SET created_by = %L WHERE id = %L', rls_test.id('t2'), rls_test.id('L2')), 'created_by cannot be changed');
SELECT rls_test.blocked('another teacher cannot delete the author''s lesson',
  format('DELETE FROM public.lessons WHERE id = %L', rls_test.id('L2')));
SELECT rls_test.blocked('another teacher cannot move a lesson into a course they do not teach',
  format('UPDATE public.lessons SET course_id = %L WHERE id = %L', rls_test.id('co2'), rls_test.id('L2')));

SELECT rls_test.act('t3', 'a', '["teacher"]') \gset
SELECT rls_test.blocked('an unassigned teacher cannot edit a published lesson',
  format('UPDATE public.lessons SET title = ''Hijack'' WHERE id = %L', rls_test.id('L2')));
SELECT rls_test.blocked('an unassigned teacher cannot edit a draft',
  format('UPDATE public.lessons SET title = ''Hijack'' WHERE id = %L', rls_test.id('L5')));
SELECT rls_test.blocked('an unassigned teacher cannot delete a lesson',
  format('DELETE FROM public.lessons WHERE id = %L', rls_test.id('L2')));

SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.blocked('a student cannot edit a lesson of their class',
  format('UPDATE public.lessons SET title = ''Hijack'' WHERE id = %L', rls_test.id('L2')));

SELECT rls_test.act('bt1', 'b', '["teacher"]') \gset
SELECT rls_test.blocked('a teacher of another school cannot edit a lesson',
  format('UPDATE public.lessons SET title = ''Hijack'' WHERE id = %L', rls_test.id('L2')));

SELECT rls_test.owner() \gset
SELECT rls_test.is('none of the refused edits changed anything', rls_test.field('L2', 'title') || '|' || rls_test.field('L5', 'title'), 'Fixed by t2|New title');

SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.is('the author deletes their own lesson', rls_test.rows(format('DELETE FROM public.lessons WHERE id = %L', rls_test.id('NEW'))), '1');
SELECT rls_test.owner() \gset
DELETE FROM rls_test.ids WHERE name = 'NEW';
DELETE FROM public.teacher_assignments WHERE id = rls_test.id('t1_cs3');
SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.is('an author who is no longer assigned to the course still sees their lesson', rls_test.sees('L6'), 'yes');
SELECT rls_test.blocked('...but cannot edit it until they are assigned again',
  format('UPDATE public.lessons SET title = ''Edit'' WHERE id = %L', rls_test.id('L6')));
SELECT rls_test.owner() \gset
INSERT INTO rls_test.ids VALUES ('t1_cs3b', rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('a'), 'teacher_id', rls_test.id('t1'), 'class_subject_id', rls_test.id('CS3'))));

-- ---------------------------------------------------------------------------
-- US-045.5  List my lessons: filters, order, paging
--   t1 has 7 lessons: drafts L1 L5; published L2 L3 L3b L6; archived L4.
--   By class: C1 has L1 L2 L3 L3b L4 L6, C2 has L5. By subject: Maths has L1 L2 L3 L3b L4, Art has L5 L6.
--   By term: T1 has L1 L2 L3b L4 L5 L6, T2 has L3.
-- ---------------------------------------------------------------------------

SELECT rls_test.act('t1', 'a', '["teacher"]') \gset

SELECT rls_test.is('the answer has the lessons and the paging, nothing else',
  (SELECT string_agg(k, ',' ORDER BY k) FROM jsonb_object_keys(public.my_lessons()) k), 'lessons,paging');
SELECT rls_test.is('the paging has the page size and the next cursor, nothing else',
  (SELECT string_agg(k, ',' ORDER BY k) FROM jsonb_object_keys(public.my_lessons() -> 'paging') k), 'next_cursor,page_size');
SELECT rls_test.is('each lesson has the fields a list needs',
  (SELECT string_agg(k, ',' ORDER BY k) FROM jsonb_object_keys(public.my_lessons(p_page_size => 1) -> 'lessons' -> 0) k),
  'class_id,class_name,course_id,course_name,created_at,description,id,is_reusable,published_at,status,subject_id,subject_name,term_id,term_name,title,updated_at');

SELECT rls_test.is('without filters: my lessons only, newest first, equal times in a fixed order',
  rls_test.names(public.my_lessons()),
  'L5,L4,' || CASE WHEN rls_test.id('L3') > rls_test.id('L3b') THEN 'L3,L3b' ELSE 'L3b,L3' END || ',L2,L1,L6');
SELECT rls_test.is('the first lesson comes with its class, subject, course and term names',
  (SELECT concat_ws('|', e ->> 'class_name', e ->> 'subject_name', e ->> 'course_name', e ->> 'term_name')
   FROM (SELECT public.my_lessons(p_page_size => 1) -> 'lessons' -> 0 AS e) x),
  'Class 2|Art|Art C2 T1|' || (SELECT name FROM public.terms WHERE id = rls_test.id('T1')));
SELECT rls_test.is('a lesson of a later term shows that term and its course',
  (SELECT concat_ws('|', e ->> 'term_id', e ->> 'term_name', e ->> 'course_name', e ->> 'class_name', e ->> 'subject_name')
   FROM (SELECT public.my_lessons(p_term_id => rls_test.id('T2')) -> 'lessons' -> 0 AS e) x),
  rls_test.id('T2')::text || '|Later term|Maths C1 T2|Class 1|Maths');
SELECT rls_test.is('a draft shows no published_at, a published lesson shows one',
  ((public.my_lessons(p_status => 'draft') -> 'lessons' -> 0) ->> 'published_at' IS NULL)::text || '|' ||
  ((public.my_lessons(p_status => 'published') -> 'lessons' -> 0) ->> 'published_at' IS NOT NULL)::text, 'true|true');

SELECT rls_test.is('filter by class C1', rls_test.names(public.my_lessons(p_class_id => rls_test.id('C1'))),
  'L4,' || CASE WHEN rls_test.id('L3') > rls_test.id('L3b') THEN 'L3,L3b' ELSE 'L3b,L3' END || ',L2,L1,L6');
SELECT rls_test.is('filter by class C2', rls_test.names(public.my_lessons(p_class_id => rls_test.id('C2'))), 'L5');
SELECT rls_test.is('filter by subject Maths', rls_test.names(public.my_lessons(p_subject_id => rls_test.id('Maths'))),
  'L4,' || CASE WHEN rls_test.id('L3') > rls_test.id('L3b') THEN 'L3,L3b' ELSE 'L3b,L3' END || ',L2,L1');
SELECT rls_test.is('filter by subject Art', rls_test.names(public.my_lessons(p_subject_id => rls_test.id('Art'))), 'L5,L6');
SELECT rls_test.is('filter by term T1', rls_test.names(public.my_lessons(p_term_id => rls_test.id('T1'))), 'L5,L4,L3b,L2,L1,L6');
SELECT rls_test.is('filter by term T2', rls_test.names(public.my_lessons(p_term_id => rls_test.id('T2'))), 'L3');
SELECT rls_test.is('filter by status draft', rls_test.names(public.my_lessons(p_status => 'draft')), 'L5,L1');
SELECT rls_test.is('filter by status published', rls_test.names(public.my_lessons(p_status => 'published')),
  CASE WHEN rls_test.id('L3') > rls_test.id('L3b') THEN 'L3,L3b' ELSE 'L3b,L3' END || ',L2,L6');
SELECT rls_test.is('filter by status archived', rls_test.names(public.my_lessons(p_status => 'archived')), 'L4');
SELECT rls_test.is('an empty status means no filter', rls_test.names(public.my_lessons(p_status => '')),
  'L5,L4,' || CASE WHEN rls_test.id('L3') > rls_test.id('L3b') THEN 'L3,L3b' ELSE 'L3b,L3' END || ',L2,L1,L6');

SELECT rls_test.is('class and status together', rls_test.names(public.my_lessons(p_class_id => rls_test.id('C1'), p_status => 'published')),
  CASE WHEN rls_test.id('L3') > rls_test.id('L3b') THEN 'L3,L3b' ELSE 'L3b,L3' END || ',L2,L6');
SELECT rls_test.is('class and term together', rls_test.names(public.my_lessons(p_class_id => rls_test.id('C1'), p_term_id => rls_test.id('T1'))), 'L4,L3b,L2,L1,L6');
SELECT rls_test.is('class and subject together', rls_test.names(public.my_lessons(p_class_id => rls_test.id('C1'), p_subject_id => rls_test.id('Art'))), 'L6');
SELECT rls_test.is('term and status together', rls_test.names(public.my_lessons(p_term_id => rls_test.id('T1'), p_status => 'published')), 'L3b,L2,L6');
SELECT rls_test.is('all four filters together',
  rls_test.names(public.my_lessons(rls_test.id('C1'), rls_test.id('Maths'), rls_test.id('T1'), 'draft')), 'L1');
SELECT rls_test.is('filters that match nothing give an empty list, not an error',
  rls_test.names(public.my_lessons(p_class_id => rls_test.id('C2'), p_status => 'archived')) || '|' ||
  jsonb_array_length(public.my_lessons(p_class_id => rls_test.id('C2'), p_status => 'archived') -> 'lessons')::text, '|0');
SELECT rls_test.is('a class of another school finds nothing',
  jsonb_array_length(public.my_lessons(p_class_id => rls_test.id('cl_b')) -> 'lessons')::text, '0');
SELECT rls_test.is('a subject of another school finds nothing',
  jsonb_array_length(public.my_lessons(p_subject_id => rls_test.id('su_b')) -> 'lessons')::text, '0');

SELECT rls_test.refused('an unknown status is refused', $$SELECT public.my_lessons(p_status => 'finished')$$, 'invalid_status');
SELECT rls_test.refused('a status in capitals is refused', $$SELECT public.my_lessons(p_status => 'Draft')$$, 'invalid_status');

-- Paging
SELECT rls_test.is('the default page size is 20', public.my_lessons() -> 'paging' ->> 'page_size', '20');
SELECT rls_test.is('everything fits on one page: no next cursor', coalesce(public.my_lessons() -> 'paging' ->> 'next_cursor', 'none'), 'none');
SELECT rls_test.is('a page that is full has a next cursor',
  (public.my_lessons(p_page_size => 2) -> 'paging' ->> 'next_cursor' IS NOT NULL)::text || '|' || (public.my_lessons(p_page_size => 2) -> 'paging' ->> 'page_size'), 'true|2');
SELECT rls_test.is('a page that ends exactly at the last lesson has no next cursor',
  coalesce(public.my_lessons(p_page_size => 7) -> 'paging' ->> 'next_cursor', 'none'), 'none');

SELECT rls_test.names(public.my_lessons()) AS all_names \gset
SELECT rls_test.is('walking in pages of 1 gives every lesson once, in order', rls_test.walk(1), '7:' || :'all_names');
SELECT rls_test.is('walking in pages of 2 gives every lesson once, in order', rls_test.walk(2), '4:' || :'all_names');
SELECT rls_test.is('walking in pages of 3 gives every lesson once, in order (a page ends between the two lessons made at the same moment)', rls_test.walk(3), '3:' || :'all_names');
SELECT rls_test.is('walking in pages of 6 gives every lesson once, in order', rls_test.walk(6), '2:' || :'all_names');
SELECT rls_test.is('walking in pages of 4 gives every lesson once, in order', rls_test.walk(4), '2:' || :'all_names');

SELECT rls_test.is('paging keeps the filter: published lessons, first page of 2',
  rls_test.names(public.my_lessons(p_status => 'published', p_page_size => 2)),
  CASE WHEN rls_test.id('L3') > rls_test.id('L3b') THEN 'L3,L3b' ELSE 'L3b,L3' END);
SELECT public.my_lessons(p_status => 'published', p_page_size => 2) -> 'paging' ->> 'next_cursor' AS cur \gset
SELECT rls_test.is('...and the next page continues where it stopped',
  rls_test.names(public.my_lessons(p_status => 'published', p_page_size => 2, p_cursor => :'cur')), 'L2,L6');

SELECT rls_test.is('a page size over 100 is cut to 100', public.my_lessons(p_page_size => 100000) -> 'paging' ->> 'page_size', '100');
SELECT rls_test.is('a page size of 100 is allowed', public.my_lessons(p_page_size => 100) -> 'paging' ->> 'page_size', '100');
SELECT rls_test.is('a page size of 1 is allowed', public.my_lessons(p_page_size => 1) -> 'paging' ->> 'page_size', '1');

SELECT rls_test.refused('a cursor that is not a cursor is refused', $$SELECT public.my_lessons(p_cursor => 'garbage')$$, 'invalid_cursor');
SELECT rls_test.refused('a cursor with a bad id is refused',
  format('SELECT public.my_lessons(p_cursor => %L)', rls_test.cursor_of('{"c":"2026-01-01T00:00:00.000000Z","i":"nope","d":"newest"}')), 'invalid_cursor');
SELECT rls_test.refused('a cursor with a bad time is refused',
  format('SELECT public.my_lessons(p_cursor => %L)', rls_test.cursor_of(format('{"c":"yesterday","i":"%s","d":"newest"}', rls_test.id('L1')))), 'invalid_cursor');
SELECT rls_test.refused('a cursor for the other direction is refused',
  format('SELECT public.my_lessons(p_cursor => %L)', rls_test.cursor_of(format('{"c":"2026-01-01T00:00:00.000000Z","i":"%s","d":"oldest"}', rls_test.id('L1')))), 'invalid_cursor');
SELECT rls_test.refused('a cursor that is JSON but not an object is refused',
  format('SELECT public.my_lessons(p_cursor => %L)', rls_test.cursor_of('[1,2]')), 'invalid_cursor');

-- Who is in the list
SELECT rls_test.act('t2', 'a', '["teacher"]') \gset
SELECT rls_test.is('another teacher of the same course lists only their own lessons, though they can read some of t1''s',
  rls_test.names(public.my_lessons()), 'T2P,T2D');
SELECT rls_test.is('...and the draft of another author is not in it', rls_test.sees('L1'), 'no');

SELECT rls_test.act('t3', 'a', '["teacher"]') \gset
SELECT rls_test.is('a teacher with no lessons gets an empty list',
  jsonb_array_length(public.my_lessons() -> 'lessons')::text || '|' || coalesce(public.my_lessons() -> 'paging' ->> 'next_cursor', 'none'), '0|none');

SELECT rls_test.act('bt1', 'b', '["teacher"]') \gset
SELECT rls_test.is('a teacher of another school lists only their own school''s lesson', rls_test.names(public.my_lessons()), 'LB');

-- Who may ask
SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.refused('a student cannot list teacher lessons', $$SELECT public.my_lessons()$$, 'not_teacher');
SELECT rls_test.act('adm', 'a', '["school_admin"]') \gset
SELECT rls_test.refused('a school admin who is not a teacher cannot list teacher lessons', $$SELECT public.my_lessons()$$, 'not_teacher');
SELECT rls_test.act('t1', 'a', '["student"]') \gset
SELECT rls_test.refused('a token without the teacher role is refused', $$SELECT public.my_lessons()$$, 'not_teacher');
SELECT rls_test.act('t1', 'b', '["teacher"]') \gset
SELECT rls_test.refused('a token for a school where the user is not a teacher is refused', $$SELECT public.my_lessons()$$, 'not_teacher');
SELECT rls_test.anon_caller() \gset
SELECT rls_test.refused('a signed-out caller cannot list lessons', $$SELECT public.my_lessons()$$, 'permission denied');
SELECT rls_test.refused('a signed-out caller cannot call the teacher check either', $$SELECT public.assert_active_teacher()$$, 'permission denied');
SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.refused('a signed-in teacher cannot call the teacher check directly', $$SELECT public.assert_active_teacher()$$, 'permission denied');

SELECT rls_test.owner() \gset
UPDATE public.memberships SET status = 'removed' WHERE profile_id = rls_test.id('t2') AND role = 'teacher';
SELECT rls_test.act('t2', 'a', '["teacher"]') \gset
SELECT rls_test.refused('a teacher who was removed is refused even with a token that still says teacher', $$SELECT public.my_lessons()$$, 'not_teacher');
SELECT rls_test.owner() \gset
UPDATE public.memberships SET status = 'active' WHERE profile_id = rls_test.id('t2') AND role = 'teacher';
UPDATE public.profiles SET status = 'suspended' WHERE id = rls_test.id('t2');
SELECT rls_test.act('t2', 'a', '["teacher"]') \gset
SELECT rls_test.refused('a teacher whose profile is suspended is refused', $$SELECT public.my_lessons()$$, 'not_teacher');
SELECT rls_test.owner() \gset
UPDATE public.profiles SET status = 'active' WHERE id = rls_test.id('t2');
SELECT rls_test.act('t2', 'a', '["teacher"]') \gset
SELECT rls_test.is('...and is allowed again when reinstated', rls_test.names(public.my_lessons()), 'T2P,T2D');

-- The 100-row cap with a teacher who has more than 100 lessons
SELECT rls_test.owner() \gset
\o /dev/null
SELECT rls_test.put('lessons', jsonb_build_object('tenant_id', rls_test.id('a'), 'course_id', rls_test.id('co1'), 'title', 'Bulk ' || g,
         'status', 'draft', 'created_by', rls_test.id('t4'), 'created_at', now() - (g || ' minutes')::interval))
FROM generate_series(1, 105) g;
\o
SELECT rls_test.act('t4', 'a', '["teacher"]') \gset
SELECT rls_test.is('a teacher with 105 lessons gets 100 on the first page, with a next cursor',
  jsonb_array_length(public.my_lessons(p_page_size => 100000) -> 'lessons')::text || '|' ||
  (public.my_lessons(p_page_size => 100000) -> 'paging' ->> 'next_cursor' IS NOT NULL)::text, '100|true');
SELECT public.my_lessons(p_page_size => 100000) -> 'paging' ->> 'next_cursor' AS cur100 \gset
SELECT rls_test.is('...and the last 5 on the second page, with no next cursor',
  jsonb_array_length(public.my_lessons(p_page_size => 100000, p_cursor => :'cur100') -> 'lessons')::text || '|' ||
  coalesce(public.my_lessons(p_page_size => 100000, p_cursor => :'cur100') -> 'paging' ->> 'next_cursor', 'none'), '5|none');
SELECT rls_test.is('...with the default page size, 20 per page',
  jsonb_array_length(public.my_lessons() -> 'lessons')::text, '20');

SELECT rls_test.owner() \gset
\echo 'All 0036 tests passed. Rolling back.'
ROLLBACK;