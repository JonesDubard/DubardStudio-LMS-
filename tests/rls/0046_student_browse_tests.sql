-- Tests for 0046 (US-062): a student browses their classes, subjects and courses, and the
-- published lessons of a course.
-- Run on a database with 0001-0046 applied; rolled back at the end.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f tests/rls/0046_student_browse_tests.sql
-- Each check prints "ok - ..."; the first failure stops the script with "FAIL - ...".
--
-- What is checked, by task:
--   US-062.1  student_courses(): the student's courses with class, subject, term and lesson count, paged
--             by course id (a rename between pages can't skip or repeat one); student_course_lessons(): published lessons of one of
--             those courses in the teacher's order, paged
--   US-062.2  only classes the student is in (not another class, another year or another school);
--             drafts and archived lessons are hidden; another course's id answers not_found;
--             only an active student of the school may call them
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
CREATE FUNCTION rls_test.name_it(n text, i uuid) RETURNS uuid LANGUAGE sql AS $$
  INSERT INTO rls_test.ids VALUES (n, i) RETURNING id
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
CREATE FUNCTION rls_test.anon_caller() RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  RESET ROLE;
  PERFORM set_config('request.jwt.claims', '{"role":"anon"}', true);
  SET LOCAL ROLE anon;
END $$;
CREATE FUNCTION rls_test.cursor_of(body text) RETURNS text LANGUAGE sql AS $$
  SELECT rtrim(translate(replace(encode(convert_to(body, 'UTF8'), 'base64'), E'\n', ''), '+/', '-_'), '=')
$$;


-- Names, in order, of the rows of one list of an answer, matched on the given id field.
CREATE FUNCTION rls_test.names(answer jsonb, list text, idf text DEFAULT 'id') RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(coalesce(i.name, '?'), ',' ORDER BY e.ord), '')
  FROM jsonb_array_elements(answer -> list) WITH ORDINALITY AS e(x, ord)
  LEFT JOIN rls_test.ids i ON i.id = (e.x ->> idf)::uuid
$$;

-- The same names, sorted, for lists whose order is not part of the check.
CREATE FUNCTION rls_test.sorted(names text) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(x, ',' ORDER BY x), '') FROM unnest(string_to_array(nullif(names, ''), ',')) AS x
$$;

-- Walk every page of a course's lessons; "<pages>:<lessons>:<distinct lessons>".
CREATE FUNCTION rls_test.walk_lessons(course text, size integer) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  cur text := NULL;
  ans jsonb;
  pages integer := 0;
  ids uuid[] := '{}';
BEGIN
  LOOP
    ans := public.student_course_lessons(rls_test.id(course), size, cur);
    pages := pages + 1;
    ids := ids || ARRAY(SELECT (x ->> 'id')::uuid FROM jsonb_array_elements(ans -> 'lessons') x);
    cur := ans -> 'paging' ->> 'next_cursor';
    EXIT WHEN cur IS NULL OR pages > 200;
  END LOOP;
  RETURN pages || ':' || cardinality(ids) || ':' || (SELECT count(DISTINCT u) FROM unnest(ids) u);
END $$;

-- Walk every page of the student's courses; "<pages>:<course names, sorted>".
CREATE FUNCTION rls_test.walk_courses(size integer) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  cur text := NULL;
  ans jsonb;
  pages integer := 0;
  all_names text := '';
BEGIN
  LOOP
    ans := public.student_courses(size, cur);
    pages := pages + 1;
    all_names := all_names || CASE WHEN all_names = '' THEN '' ELSE ',' END || rls_test.names(ans, 'courses', 'course_id');
    cur := ans -> 'paging' ->> 'next_cursor';
    EXIT WHEN cur IS NULL OR pages > 200;
  END LOOP;
  RETURN pages || ':' || rls_test.sorted(all_names);
END $$;

-- A lesson made by the owner, published (or not) a given time ago.
CREATE FUNCTION rls_test.lesson(n text, school text, course text, lesson_status text, age interval) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM rls_test.name_it(n, rls_test.put('lessons', jsonb_build_object(
    'tenant_id', rls_test.id(school), 'course_id', rls_test.id(course), 'title', 'Lesson ' || n,
    'status', lesson_status, 'created_by', rls_test.id(CASE school WHEN 'a' THEN 't1' ELSE 'bt1' END),
    'created_at', now() - age,
    'published_at', CASE WHEN lesson_status = 'published' THEN now() - age END)));
END $$;


GRANT USAGE ON SCHEMA rls_test TO service_role, authenticated, anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO service_role, authenticated, anon;
GRANT SELECT ON rls_test.ids TO service_role, authenticated, anon;

-- ---------------------------------------------------------------------------
-- Two schools, created the way the platform creates them
--   A: teacher t1; students s1 (Class 1), s2 (Class 2), s3 (no class), s4 (Class 1, removed from the school),
--      s5 (Class 1, enrollment withdrawn); parent p1 (child s1)
--   B: teacher bt1, student bs1, with one course and a published lesson
-- Class-subjects CS1 = C1 Maths, CS2 = C2 Art, CS3 = C1 Art.
-- Courses: co1 = CS1 in T1, co5 = CS1 in Tb (a later term of the same year), co4 = CS3 in T1,
-- co2 = CS2 in T1, co3 = CS1 in T2, a term of a later year (students are enrolled in the first year only).
-- ---------------------------------------------------------------------------

INSERT INTO auth.users (id, email) VALUES
  ('f6200000-0a62-4a62-8a62-000000000001', 'pa62@test'),
  ('a6200000-0a62-4a62-8a62-000000000011', 't1-a62@test'),
  ('a6200000-0a62-4a62-8a62-000000000021', 's1-a62@test'),
  ('a6200000-0a62-4a62-8a62-000000000022', 's2-a62@test'),
  ('a6200000-0a62-4a62-8a62-000000000023', 's3-a62@test'),
  ('a6200000-0a62-4a62-8a62-000000000024', 's4-a62@test'),
  ('a6200000-0a62-4a62-8a62-000000000025', 's5-a62@test'),
  ('a6200000-0a62-4a62-8a62-000000000031', 'p1-a62@test'),
  ('b6200000-0a62-4a62-8a62-000000000011', 'bt1-b62@test'),
  ('b6200000-0a62-4a62-8a62-000000000021', 'bs1-b62@test');
INSERT INTO public.platform_admins (id, full_name, email, is_active)
VALUES ('f6200000-0a62-4a62-8a62-000000000001', 'PA', 'pa62@test', true);

SET LOCAL ROLE service_role;
SELECT public.provision_tenant('School A', 't62-a', 'Ama', 'ama@t62a.test', 'f6200000-0a62-4a62-8a62-000000000001');
SELECT public.provision_tenant('School B', 't62-b', 'Bo',  'bo@t62b.test',  'f6200000-0a62-4a62-8a62-000000000001');
RESET ROLE;

INSERT INTO rls_test.ids SELECT 'a', id FROM public.tenants WHERE subdomain = 't62-a';
INSERT INTO rls_test.ids SELECT 'b', id FROM public.tenants WHERE subdomain = 't62-b';
INSERT INTO rls_test.ids VALUES
  ('t1', 'a6200000-0a62-4a62-8a62-000000000011'),
  ('s1', 'a6200000-0a62-4a62-8a62-000000000021'), ('s2', 'a6200000-0a62-4a62-8a62-000000000022'),
  ('s3', 'a6200000-0a62-4a62-8a62-000000000023'), ('s4', 'a6200000-0a62-4a62-8a62-000000000024'),
  ('s5', 'a6200000-0a62-4a62-8a62-000000000025'), ('p1', 'a6200000-0a62-4a62-8a62-000000000031'),
  ('bt1', 'b6200000-0a62-4a62-8a62-000000000011'), ('bs1', 'b6200000-0a62-4a62-8a62-000000000021');

INSERT INTO public.profiles (id, tenant_id, full_name, email)
SELECT u.id, CASE WHEN u.id::text LIKE 'a%' THEN rls_test.id('a') ELSE rls_test.id('b') END, u.email, u.email
FROM auth.users u WHERE u.id::text ~ '^[ab]6200000-0a62-4a62-8a62-'
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.memberships (tenant_id, profile_id, role, status) VALUES
  (rls_test.id('a'), rls_test.id('t1'), 'teacher', 'active'),
  (rls_test.id('a'), rls_test.id('s1'), 'student', 'active'),
  (rls_test.id('a'), rls_test.id('s2'), 'student', 'active'),
  (rls_test.id('a'), rls_test.id('s3'), 'student', 'active'),
  (rls_test.id('a'), rls_test.id('s4'), 'student', 'active'),
  (rls_test.id('a'), rls_test.id('s5'), 'student', 'active'),
  (rls_test.id('a'), rls_test.id('p1'), 'parent', 'active'),
  (rls_test.id('b'), rls_test.id('bt1'), 'teacher', 'active'),
  (rls_test.id('b'), rls_test.id('bs1'), 'student', 'active');

\o /dev/null
SELECT rls_test.name_it('C1',    rls_test.put('classes',  jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Class 1')));
SELECT rls_test.name_it('C2',    rls_test.put('classes',  jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Class 2')));
SELECT rls_test.name_it('Maths', rls_test.put('subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Maths')));
SELECT rls_test.name_it('Art',   rls_test.put('subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Art')));
SELECT rls_test.name_it('CS1', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'class_id', rls_test.id('C1'), 'subject_id', rls_test.id('Maths'))));
SELECT rls_test.name_it('CS2', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'class_id', rls_test.id('C2'), 'subject_id', rls_test.id('Art'))));

SELECT rls_test.name_it('T1', (SELECT id FROM public.terms WHERE tenant_id = rls_test.id('a') ORDER BY start_date, sequence LIMIT 1));
SELECT rls_test.name_it('Y1', (SELECT academic_year_id FROM public.terms WHERE id = rls_test.id('T1')));
SELECT rls_test.name_it('Y2', rls_test.put('academic_years', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Later year',
         'start_date', '2090-09-01', 'end_date', '2091-07-31')));
SELECT rls_test.name_it('T2', rls_test.put('terms', jsonb_build_object('tenant_id', rls_test.id('a'), 'academic_year_id', rls_test.id('Y2'),
         'name', 'Later term', 'start_date', '2090-09-01', 'end_date', '2090-12-20', 'sequence', 1)));

SELECT rls_test.name_it('co1', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Maths C1 T1', 'class_subject_id', rls_test.id('CS1'), 'term_id', rls_test.id('T1'))));
SELECT rls_test.name_it('co2', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Art C2 T1',   'class_subject_id', rls_test.id('CS2'), 'term_id', rls_test.id('T1'))));
SELECT rls_test.name_it('co3', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Maths C1 T2', 'class_subject_id', rls_test.id('CS1'), 'term_id', rls_test.id('T2'))));

SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('a'), 'teacher_id', rls_test.id('t1'), 'class_subject_id', rls_test.id('CS1')));
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('a'), 'teacher_id', rls_test.id('t1'), 'class_subject_id', rls_test.id('CS2')));

SELECT rls_test.put('enrollments', jsonb_build_object('tenant_id', rls_test.id('a'), 'student_id', rls_test.id('s1'), 'class_id', rls_test.id('C1'), 'academic_year_id', rls_test.id('Y1')));
SELECT rls_test.put('enrollments', jsonb_build_object('tenant_id', rls_test.id('a'), 'student_id', rls_test.id('s2'), 'class_id', rls_test.id('C2'), 'academic_year_id', rls_test.id('Y1')));
SELECT rls_test.put('enrollments', jsonb_build_object('tenant_id', rls_test.id('a'), 'student_id', rls_test.id('s4'), 'class_id', rls_test.id('C1'), 'academic_year_id', rls_test.id('Y1')));
SELECT rls_test.put('enrollments', jsonb_build_object('tenant_id', rls_test.id('a'), 'student_id', rls_test.id('s5'), 'class_id', rls_test.id('C1'), 'academic_year_id', rls_test.id('Y1'), 'status', 'withdrawn'));
INSERT INTO public.parent_children (tenant_id, parent_id, student_id) VALUES (rls_test.id('a'), rls_test.id('p1'), rls_test.id('s1'));
-- s4 is removed from the school after being enrolled (their token still says student).
UPDATE public.memberships SET status = 'removed' WHERE profile_id = rls_test.id('s4');

SELECT rls_test.name_it('cl_b', rls_test.put('classes',  jsonb_build_object('tenant_id', rls_test.id('b'), 'name', 'B class')));
SELECT rls_test.name_it('su_b', rls_test.put('subjects', jsonb_build_object('tenant_id', rls_test.id('b'), 'name', 'B subject')));
SELECT rls_test.name_it('cs_b', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('b'), 'class_id', rls_test.id('cl_b'), 'subject_id', rls_test.id('su_b'))));
SELECT rls_test.name_it('co_b', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('b'), 'class_subject_id', rls_test.id('cs_b'),
         'term_id', (SELECT id FROM public.terms WHERE tenant_id = rls_test.id('b') ORDER BY start_date, sequence LIMIT 1))));
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('b'), 'teacher_id', rls_test.id('bt1'), 'class_subject_id', rls_test.id('cs_b')));
SELECT rls_test.put('enrollments', jsonb_build_object('tenant_id', rls_test.id('b'), 'student_id', rls_test.id('bs1'), 'class_id', rls_test.id('cl_b'),
         'academic_year_id', (SELECT academic_year_id FROM public.terms WHERE tenant_id = rls_test.id('b') ORDER BY start_date, sequence LIMIT 1)));


SELECT rls_test.name_it('CS3', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'class_id', rls_test.id('C1'), 'subject_id', rls_test.id('Art'))));
SELECT rls_test.name_it('Tb', (SELECT id FROM public.terms WHERE academic_year_id = rls_test.id('Y1') AND id <> rls_test.id('T1') ORDER BY start_date, sequence LIMIT 1));
SELECT rls_test.name_it('co4', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Art C1 T1',   'class_subject_id', rls_test.id('CS3'), 'term_id', rls_test.id('T1'))));
SELECT rls_test.name_it('co5', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Maths C1 Tb', 'class_subject_id', rls_test.id('CS1'), 'term_id', rls_test.id('Tb'))));

-- Lessons. Class 1 Maths (co1): L1, L2, L3 published, arranged by the teacher as L3, L1, L2;
-- a draft LD and an archived LA. Class 1 Art (co4): L6. Class 2 Art (co2): L4. Later year (co3): L5. School B: LB.
SELECT rls_test.lesson('L1', 'a', 'co1', 'published', interval '3 days');
SELECT rls_test.lesson('L2', 'a', 'co1', 'published', interval '2 days');
SELECT rls_test.lesson('L3', 'a', 'co1', 'published', interval '1 day');
SELECT rls_test.lesson('LD', 'a', 'co1', 'draft',     interval '1 hour');
SELECT rls_test.lesson('LA', 'a', 'co1', 'archived',  interval '2 hours');
SELECT rls_test.lesson('L6', 'a', 'co4', 'published', interval '1 hour');
SELECT rls_test.lesson('L4', 'a', 'co2', 'published', interval '1 hour');
SELECT rls_test.lesson('L5', 'a', 'co3', 'published', interval '1 hour');
SELECT rls_test.lesson('LB', 'b', 'co_b', 'published', interval '1 hour');
UPDATE public.lessons SET sort_order = 1 WHERE id = rls_test.id('L3');
UPDATE public.lessons SET sort_order = 2 WHERE id = rls_test.id('L1');
UPDATE public.lessons SET sort_order = 3 WHERE id = rls_test.id('L2');
UPDATE public.lessons SET sort_order = 0 WHERE id IN (rls_test.id('LD'), rls_test.id('LA'));
\o

-- ---------------------------------------------------------------------------
-- US-062.1 / .2  What s1 (Class 1) sees
-- ---------------------------------------------------------------------------

SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT public.student_courses() AS c1 \gset

SELECT rls_test.is('courses: only Class 1 courses of this year',
  rls_test.sorted(rls_test.names(:'c1'::jsonb, 'courses', 'course_id')), 'co1,co4,co5');
SELECT rls_test.is('a course row has its class, subject, term and year',
  (SELECT x ->> 'class_name' || '|' || (x ->> 'subject_name') || '|' || ((x ->> 'term_name') IS NOT NULL)::text || '|' || ((x ->> 'year_name') IS NOT NULL)::text
   FROM jsonb_array_elements(:'c1'::jsonb -> 'courses') x WHERE x ->> 'course_id' = rls_test.id('co1')::text),
  'Class 1|Maths|true|true');
SELECT rls_test.is('lesson_count counts published lessons only (3 in Maths T1, not the draft or archived one)',
  (SELECT x ->> 'lesson_count' FROM jsonb_array_elements(:'c1'::jsonb -> 'courses') x WHERE x ->> 'course_id' = rls_test.id('co1')::text), '3');
SELECT rls_test.is('page size defaults to 20 and there is no next page',
  (:'c1'::jsonb -> 'paging' ->> 'page_size') || '|' || coalesce(:'c1'::jsonb -> 'paging' ->> 'next_cursor', 'none'), '20|none');
SELECT rls_test.is('courses one a page: 3 pages, each course once', rls_test.walk_courses(1), '3:co1,co4,co5');
SELECT rls_test.is('a page size below 1 counts as 1', jsonb_array_length(public.student_courses(0) -> 'courses')::text, '1');

-- Renaming the class and a subject between two pages neither skips nor repeats a course.
SELECT public.student_courses(1) AS cpage1 \gset
SELECT rls_test.owner() \gset
UPDATE public.classes SET name = 'AAA renamed' WHERE id = rls_test.id('C1');
UPDATE public.subjects SET name = 'ZZZ renamed' WHERE id = rls_test.id('Maths');
SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.is('a rename between pages: the other two courses still come, once each',
  rls_test.sorted(rls_test.names(:'cpage1'::jsonb, 'courses', 'course_id') || ',' ||
    rls_test.names(public.student_courses(5, :'cpage1'::jsonb -> 'paging' ->> 'next_cursor'), 'courses', 'course_id')),
  'co1,co4,co5');
SELECT rls_test.owner() \gset
UPDATE public.classes SET name = 'Class 1' WHERE id = rls_test.id('C1');
UPDATE public.subjects SET name = 'Maths' WHERE id = rls_test.id('Maths');
SELECT rls_test.act('s1', 'a', '["student"]') \gset

SELECT public.student_course_lessons(rls_test.id('co1')) AS l1 \gset
SELECT rls_test.is('lessons of a course: published only, in the teacher''s order',
  rls_test.names(:'l1'::jsonb, 'lessons'), 'L3,L1,L2');
SELECT rls_test.is('the answer names the course, class and subject',
  (:'l1'::jsonb -> 'course' ->> 'course_name') || '|' || (:'l1'::jsonb -> 'course' ->> 'class_name') || '|' || (:'l1'::jsonb -> 'course' ->> 'subject_name'),
  'Maths C1 T1|Class 1|Maths');
SELECT rls_test.is('another course of the student works too (Class 1 Art)',
  rls_test.names(public.student_course_lessons(rls_test.id('co4')), 'lessons'), 'L6');
SELECT rls_test.is('a course with no published lessons gives an empty list',
  rls_test.names(public.student_course_lessons(rls_test.id('co5')), 'lessons'), '');

SELECT rls_test.refused('another class''s course answers not_found',
  format('SELECT public.student_course_lessons(%L)', rls_test.id('co2')), 'not_found');
SELECT rls_test.refused('a course of another school year answers not_found',
  format('SELECT public.student_course_lessons(%L)', rls_test.id('co3')), 'not_found');
SELECT rls_test.refused('another school''s course answers not_found',
  format('SELECT public.student_course_lessons(%L)', rls_test.id('co_b')), 'not_found');
SELECT rls_test.refused('a course id that does not exist answers not_found',
  $$SELECT public.student_course_lessons('00000000-0000-4000-8000-000000000000')$$, 'not_found');
SELECT rls_test.refused('no course id answers not_found', 'SELECT public.student_course_lessons(NULL)', 'not_found');

-- ---------------------------------------------------------------------------
-- Other students
-- ---------------------------------------------------------------------------

SELECT rls_test.act('s2', 'a', '["student"]') \gset
SELECT rls_test.is('s2 (Class 2) sees only Class 2', rls_test.names(public.student_courses(), 'courses', 'course_id'), 'co2');
SELECT rls_test.is('s2 can open Class 2 Art', rls_test.names(public.student_course_lessons(rls_test.id('co2')), 'lessons'), 'L4');
SELECT rls_test.refused('s2 cannot open Class 1 Maths', format('SELECT public.student_course_lessons(%L)', rls_test.id('co1')), 'not_found');

SELECT rls_test.act('s3', 'a', '["student"]') \gset
SELECT rls_test.is('a student in no class gets an empty list, not an error',
  public.student_courses()::text, '{"paging": {"page_size": 20, "next_cursor": null}, "courses": []}');

SELECT rls_test.act('s5', 'a', '["student"]') \gset
SELECT rls_test.is('a withdrawn enrollment shows no courses', rls_test.names(public.student_courses(), 'courses', 'course_id'), '');
SELECT rls_test.refused('a withdrawn student cannot open their old course', format('SELECT public.student_course_lessons(%L)', rls_test.id('co1')), 'not_found');

SELECT rls_test.act('bs1', 'b', '["student"]') \gset
SELECT rls_test.is('a student of school B sees only school B', rls_test.names(public.student_courses(), 'courses', 'course_id'), 'co_b');
SELECT rls_test.refused('a student of school B cannot open a school A course', format('SELECT public.student_course_lessons(%L)', rls_test.id('co1')), 'not_found');

-- ---------------------------------------------------------------------------
-- Who may call them
-- ---------------------------------------------------------------------------

SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.refused('a teacher is refused (courses)', 'SELECT public.student_courses()', 'not_student');
SELECT rls_test.refused('a teacher is refused (lessons)', format('SELECT public.student_course_lessons(%L)', rls_test.id('co1')), 'not_student');
SELECT rls_test.act('p1', 'a', '["parent"]') \gset
SELECT rls_test.refused('a parent is refused (courses)', 'SELECT public.student_courses()', 'not_student');
SELECT rls_test.refused('a parent is refused (lessons)', format('SELECT public.student_course_lessons(%L)', rls_test.id('co1')), 'not_student');
SELECT rls_test.act('s4', 'a', '["student"]') \gset
SELECT rls_test.refused('a removed student with a token that is still valid is refused', 'SELECT public.student_courses()', 'not_student');
SELECT rls_test.refused('a removed student cannot open lessons', format('SELECT public.student_course_lessons(%L)', rls_test.id('co1')), 'not_student');
SELECT rls_test.act('s1', 'b', '["student"]') \gset
SELECT rls_test.refused('a token for another school is refused', 'SELECT public.student_courses()', 'not_student');
SELECT rls_test.anon_caller() \gset
SELECT rls_test.refused('a signed-out caller is refused (courses)', 'SELECT public.student_courses()', 'permission denied');
SELECT rls_test.refused('a signed-out caller is refused (lessons)', format('SELECT public.student_course_lessons(%L)', rls_test.id('co1')), 'permission denied');
SELECT rls_test.owner() \gset

SELECT rls_test.is('signed-out callers cannot run either function',
  (has_function_privilege('anon', 'public.student_courses(integer, text)', 'EXECUTE')
   OR has_function_privilege('anon', 'public.student_course_lessons(uuid, integer, text)', 'EXECUTE'))::text, 'false');

-- ---------------------------------------------------------------------------
-- Paging (NF-13): 150 more lessons in Class 1 Maths, in 10 groups with the same sort_order
-- ---------------------------------------------------------------------------

\o /dev/null
SELECT rls_test.lesson('P' || g, 'a', 'co1', 'published', make_interval(hours => g)) FROM generate_series(1, 150) g;
\o
UPDATE public.lessons SET sort_order = 10 + (substr(n.name, 2)::int % 10)
FROM rls_test.ids n WHERE n.name ~ '^P\d+$' AND lessons.id = n.id;

SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT public.student_course_lessons(rls_test.id('co1'), 500) AS big \gset
SELECT rls_test.is('a page never holds more than 100 lessons, and says there is more',
  jsonb_array_length(:'big'::jsonb -> 'lessons') || '|' || (:'big'::jsonb -> 'paging' ->> 'page_size') || '|'
    || ((:'big'::jsonb -> 'paging' ->> 'next_cursor') IS NOT NULL)::text, '100|100|true');
SELECT rls_test.is('the teacher''s first lessons still come first', rls_test.names(:'big'::jsonb, 'lessons'), (
  SELECT 'L3,L1,L2,' || string_agg(name, ',' ORDER BY (SELECT sort_order FROM public.lessons WHERE id = ids.id), id)
  FROM (SELECT * FROM rls_test.ids WHERE name ~ '^P\d+$' ORDER BY (SELECT sort_order FROM public.lessons WHERE id = ids.id), id LIMIT 97) ids));
SELECT rls_test.is('100 a page: 2 pages, all 153 lessons once', rls_test.walk_lessons('co1', 100), '2:153:153');
SELECT rls_test.is('7 a page (cuts through lessons with the same sort_order): 22 pages, no repeats, none missed',
  rls_test.walk_lessons('co1', 7), '22:153:153');

SELECT (public.student_course_lessons(rls_test.id('co1'), 2)) -> 'paging' ->> 'next_cursor' AS co1_cursor \gset
SELECT rls_test.refused('a cursor from another course is refused',
  format('SELECT public.student_course_lessons(%L, 2, %L)', rls_test.id('co4'), :'co1_cursor'), 'invalid_cursor');
SELECT public.student_courses(1) -> 'paging' ->> 'next_cursor' AS courses_cursor \gset
SELECT rls_test.refused('a courses cursor is refused by student_course_lessons()',
  format('SELECT public.student_course_lessons(%L, 2, %L)', rls_test.id('co1'), :'courses_cursor'), 'invalid_cursor');
SELECT rls_test.refused('a lessons cursor is refused by student_courses()',
  format('SELECT public.student_courses(2, %L)', :'co1_cursor'), 'invalid_cursor');
SELECT rls_test.refused('a cursor that is not ours is refused (lessons)',
  format('SELECT public.student_course_lessons(%L, 2, %L)', rls_test.id('co1'), 'not-a-cursor'), 'invalid_cursor');
SELECT rls_test.refused('a cursor that is not ours is refused (courses)', $$SELECT public.student_courses(2, 'not-a-cursor')$$, 'invalid_cursor');
SELECT rls_test.refused('a feed cursor is refused by student_courses()',
  format('SELECT public.student_courses(2, %L)', rls_test.cursor_of(
    '{"c":"2026-01-01T00:00:00.000000Z","i":"00000000-0000-0000-0000-000000000000","d":"feed"}')), 'invalid_cursor');

\echo 'All 0046 student browse tests passed. Rolling back.'
ROLLBACK;
