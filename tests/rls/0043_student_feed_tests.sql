-- Tests for 0043 (US-061a): the student's feed.
-- Run on a database with 0001-0043 applied; rolled back at the end.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f tests/rls/0043_student_feed_tests.sql
-- Each check prints "ok - ..."; the first failure stops the script with "FAIL - ...".
--
-- What is checked, by task:
--   US-061a.1  published lessons of the student's own classes, newest first, a page at a time (NF-13);
--              assignments due in the next 14 days or overdue by up to 7 days, soonest first, on page 1 only
--   US-061a.2  only the student's classes (not another class, another year or another school);
--              drafts are never shown; only an active student of the school may call it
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

SELECT rls_test.is(
  'student_feed has the named RPC arguments and types used by the app',
  (
    SELECT (
      count(*) = 2
      AND bool_or(parameter_name = 'p_page_size' AND data_type = 'integer')
      AND bool_or(parameter_name = 'p_cursor' AND data_type = 'text')
    )::text
    FROM information_schema.parameters
    WHERE specific_schema = 'public'
      AND specific_name = (
        SELECT specific_name
        FROM information_schema.routines
        WHERE specific_schema = 'public'
          AND routine_name = 'student_feed'
          AND routine_type = 'FUNCTION'
      )
  ),
  'true'
);

-- Names, in order, of one list of a feed answer ('lessons' or 'due_soon').
CREATE FUNCTION rls_test.names(answer jsonb, list text) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(coalesce(i.name, '?'), ',' ORDER BY e.ord), '')
  FROM jsonb_array_elements(answer -> list) WITH ORDINALITY AS e(x, ord)
  LEFT JOIN rls_test.ids i ON i.id = (e.x ->> 'id')::uuid
$$;

-- Walk every page of the feed; "<pages>:<lessons>:<distinct lessons>:<due_soon rows on later pages>".
CREATE FUNCTION rls_test.walk(size integer) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  cur text := NULL;
  ans jsonb;
  pages integer := 0;
  later_due integer := 0;
  ids uuid[] := '{}';
BEGIN
  LOOP
    ans := public.student_feed(p_page_size => size, p_cursor => cur);
    pages := pages + 1;
    IF pages > 1 THEN later_due := later_due + jsonb_array_length(ans -> 'due_soon'); END IF;
    ids := ids || ARRAY(SELECT (x ->> 'id')::uuid FROM jsonb_array_elements(ans -> 'lessons') x);
    cur := ans -> 'paging' ->> 'next_cursor';
    EXIT WHEN cur IS NULL OR pages > 200;
  END LOOP;
  RETURN pages || ':' || cardinality(ids) || ':' || (SELECT count(DISTINCT u) FROM unnest(ids) u) || ':' || later_due;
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

-- An assessment made by the owner, due a given time from now (NULL: no due date).
CREATE FUNCTION rls_test.task(n text, school text, course text, task_status text, task_type text, due interval) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM rls_test.name_it(n, rls_test.put('assessments', jsonb_build_object(
    'tenant_id', rls_test.id(school), 'course_id', rls_test.id(course), 'title', 'Task ' || n,
    'type', task_type, 'max_score', CASE WHEN task_type = 'assignment' THEN NULL ELSE 10 END,
    'status', task_status, 'created_by', rls_test.id(CASE school WHEN 'a' THEN 't1' ELSE 'bt1' END),
    'due_date', now() + due,
    'published_at', CASE WHEN task_status = 'published' THEN now() - interval '1 day' END)));
END $$;

GRANT USAGE ON SCHEMA rls_test TO service_role, authenticated, anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO service_role, authenticated, anon;
GRANT SELECT ON rls_test.ids TO service_role, authenticated, anon;

-- ---------------------------------------------------------------------------
-- Two schools, created the way the platform creates them
--   A: teacher t1; students s1 (Class 1), s2 (Class 2), s3 (no class), s4 (Class 1, removed from the school),
--      s5 (Class 1, enrollment withdrawn); parent p1 (child s1)
--   B: teacher bt1, student bs1, with a published lesson and an assignment due soon
-- Class-subjects CS1 = C1 Maths, CS2 = C2 Art. Courses: co1 = CS1 in T1, co2 = CS2 in T1,
-- co3 = CS1 in T2, a term of a later year (students are enrolled in the first year only).
-- ---------------------------------------------------------------------------

INSERT INTO auth.users (id, email) VALUES
  ('f6100000-0a61-4a61-8a61-000000000001', 'pa61@test'),
  ('a6100000-0a61-4a61-8a61-000000000011', 't1-a61@test'),
  ('a6100000-0a61-4a61-8a61-000000000021', 's1-a61@test'),
  ('a6100000-0a61-4a61-8a61-000000000022', 's2-a61@test'),
  ('a6100000-0a61-4a61-8a61-000000000023', 's3-a61@test'),
  ('a6100000-0a61-4a61-8a61-000000000024', 's4-a61@test'),
  ('a6100000-0a61-4a61-8a61-000000000025', 's5-a61@test'),
  ('a6100000-0a61-4a61-8a61-000000000031', 'p1-a61@test'),
  ('b6100000-0a61-4a61-8a61-000000000011', 'bt1-b61@test'),
  ('b6100000-0a61-4a61-8a61-000000000021', 'bs1-b61@test');
INSERT INTO public.platform_admins (id, full_name, email, is_active)
VALUES ('f6100000-0a61-4a61-8a61-000000000001', 'PA', 'pa61@test', true);

SET LOCAL ROLE service_role;
SELECT public.provision_tenant('School A', 't61-a', 'Ama', 'ama@t61a.test', 'f6100000-0a61-4a61-8a61-000000000001');
SELECT public.provision_tenant('School B', 't61-b', 'Bo',  'bo@t61b.test',  'f6100000-0a61-4a61-8a61-000000000001');
RESET ROLE;

INSERT INTO rls_test.ids SELECT 'a', id FROM public.tenants WHERE subdomain = 't61-a';
INSERT INTO rls_test.ids SELECT 'b', id FROM public.tenants WHERE subdomain = 't61-b';
INSERT INTO rls_test.ids VALUES
  ('t1', 'a6100000-0a61-4a61-8a61-000000000011'),
  ('s1', 'a6100000-0a61-4a61-8a61-000000000021'), ('s2', 'a6100000-0a61-4a61-8a61-000000000022'),
  ('s3', 'a6100000-0a61-4a61-8a61-000000000023'), ('s4', 'a6100000-0a61-4a61-8a61-000000000024'),
  ('s5', 'a6100000-0a61-4a61-8a61-000000000025'), ('p1', 'a6100000-0a61-4a61-8a61-000000000031'),
  ('bt1', 'b6100000-0a61-4a61-8a61-000000000011'), ('bs1', 'b6100000-0a61-4a61-8a61-000000000021');

INSERT INTO public.profiles (id, tenant_id, full_name, email)
SELECT u.id, CASE WHEN u.id::text LIKE 'a%' THEN rls_test.id('a') ELSE rls_test.id('b') END, u.email, u.email
FROM auth.users u WHERE u.id::text ~ '^[ab]6100000-0a61-4a61-8a61-'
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

-- Lessons. Class 1 Maths (co1): L1 (3 days ago), L2 (2 days ago), L3 (1 day ago), a draft LD, an archived LA.
-- Class 2 Art (co2): L4. Later year (co3): L5. School B: LB.
SELECT rls_test.lesson('L1', 'a', 'co1', 'published', interval '3 days');
SELECT rls_test.lesson('L2', 'a', 'co1', 'published', interval '2 days');
SELECT rls_test.lesson('L3', 'a', 'co1', 'published', interval '1 day');
SELECT rls_test.lesson('LD', 'a', 'co1', 'draft',     interval '1 hour');
SELECT rls_test.lesson('LA', 'a', 'co1', 'archived',  interval '2 hours');
SELECT rls_test.lesson('L4', 'a', 'co2', 'published', interval '1 hour');
SELECT rls_test.lesson('L5', 'a', 'co3', 'published', interval '1 hour');
SELECT rls_test.lesson('LB', 'b', 'co_b', 'published', interval '1 hour');

-- Assessments in Class 1 Maths, by due date:
--   A_over (2 days late), A_soon (in 3 days), A_edge (in 13 days)  -> due soon
--   A_old (10 days late), A_far (in 30 days), A_none (no due date)  -> outside the window
--   A_draft (draft, in 3 days), A_quiz (a quiz, in 3 days)          -> not shown
-- Class 2 Art: A_c2 (in 3 days). Later year: A_y2 (in 3 days). School B: A_b (in 3 days).
SELECT rls_test.task('A_over',  'a', 'co1', 'published', 'assignment', interval '-2 days');
SELECT rls_test.task('A_soon',  'a', 'co1', 'published', 'assignment', interval '3 days');
SELECT rls_test.task('A_edge',  'a', 'co1', 'published', 'assignment', interval '13 days');
SELECT rls_test.task('A_old',   'a', 'co1', 'published', 'assignment', interval '-10 days');
SELECT rls_test.task('A_far',   'a', 'co1', 'published', 'assignment', interval '30 days');
SELECT rls_test.task('A_none',  'a', 'co1', 'published', 'assignment', NULL);
SELECT rls_test.task('A_draft', 'a', 'co1', 'draft',     'assignment', interval '3 days');
SELECT rls_test.task('A_quiz',  'a', 'co1', 'published', 'quiz',       interval '3 days');
SELECT rls_test.task('A_c2',    'a', 'co2', 'published', 'assignment', interval '3 days');
SELECT rls_test.task('A_y2',    'a', 'co3', 'published', 'assignment', interval '3 days');
SELECT rls_test.task('A_b',     'b', 'co_b', 'published', 'assignment', interval '3 days');
\o

-- ---------------------------------------------------------------------------
-- US-061a.1 / .2  What s1 (Class 1) sees
-- ---------------------------------------------------------------------------

SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT public.student_feed() AS f1 \gset

SELECT rls_test.is('lessons: only Class 1 published lessons of this year, newest first',
  rls_test.names(:'f1'::jsonb, 'lessons'), 'L3,L2,L1');
SELECT rls_test.is('due soon: overdue up to 7 days and due within 14 days, soonest first',
  rls_test.names(:'f1'::jsonb, 'due_soon'), 'A_over,A_soon,A_edge');
SELECT rls_test.is('a lesson row has its class and subject names',
  (:'f1'::jsonb -> 'lessons' -> 0 ->> 'class_name') || '|' || (:'f1'::jsonb -> 'lessons' -> 0 ->> 'subject_name'), 'Class 1|Maths');
SELECT rls_test.is('an assignment row has its due date, class and subject',
  ((:'f1'::jsonb -> 'due_soon' -> 0 ->> 'due_date') IS NOT NULL)::text || '|' || (:'f1'::jsonb -> 'due_soon' -> 0 ->> 'class_name')
    || '|' || (:'f1'::jsonb -> 'due_soon' -> 0 ->> 'subject_name'), 'true|Class 1|Maths');
SELECT rls_test.is('page size defaults to 20 and there is no next page',
  (:'f1'::jsonb -> 'paging' ->> 'page_size') || '|' || coalesce(:'f1'::jsonb -> 'paging' ->> 'next_cursor', 'none'), '20|none');

SELECT rls_test.is('drafts are never shown (lesson LD, assignment A_draft)',
  (position(rls_test.id('LD')::text IN :'f1') = 0 AND position(rls_test.id('A_draft')::text IN :'f1') = 0)::text, 'true');
SELECT rls_test.is('archived lessons are not shown', (position(rls_test.id('LA')::text IN :'f1') = 0)::text, 'true');
SELECT rls_test.is('quizzes, tests and exams are not in due soon', (position(rls_test.id('A_quiz')::text IN :'f1') = 0)::text, 'true');
SELECT rls_test.is('assignments with no due date are not in due soon', (position(rls_test.id('A_none')::text IN :'f1') = 0)::text, 'true');
SELECT rls_test.is('another class (L4, A_c2) is not shown',
  (position(rls_test.id('L4')::text IN :'f1') = 0 AND position(rls_test.id('A_c2')::text IN :'f1') = 0)::text, 'true');
SELECT rls_test.is('a course of another school year (L5, A_y2) is not shown',
  (position(rls_test.id('L5')::text IN :'f1') = 0 AND position(rls_test.id('A_y2')::text IN :'f1') = 0)::text, 'true');
SELECT rls_test.is('another school (LB, A_b) is not shown',
  (position(rls_test.id('LB')::text IN :'f1') = 0 AND position(rls_test.id('A_b')::text IN :'f1') = 0)::text, 'true');

-- An unpublished lesson leaves the feed.
SELECT rls_test.owner() \gset
UPDATE public.lessons SET status = 'draft', published_at = NULL WHERE id = rls_test.id('L2');
SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.is('a lesson moved back to draft leaves the feed',
  rls_test.names(public.student_feed(), 'lessons'), 'L3,L1');
SELECT rls_test.owner() \gset
UPDATE public.lessons SET status = 'published', published_at = now() - interval '2 days' WHERE id = rls_test.id('L2');

-- ---------------------------------------------------------------------------
-- Other students
-- ---------------------------------------------------------------------------

SELECT rls_test.act('s2', 'a', '["student"]') \gset
SELECT rls_test.is('s2 (Class 2) sees only Class 2', rls_test.names(public.student_feed(), 'lessons') || '|' || rls_test.names(public.student_feed(), 'due_soon'), 'L4|A_c2');

SELECT rls_test.act('s3', 'a', '["student"]') \gset
SELECT rls_test.is('a student in no class gets empty lists, not an error',
  public.student_feed()::text, '{"paging": {"page_size": 20, "next_cursor": null}, "lessons": [], "due_soon": []}');

SELECT rls_test.act('s5', 'a', '["student"]') \gset
SELECT rls_test.is('a withdrawn enrollment shows nothing', rls_test.names(public.student_feed(), 'lessons') || '|' || rls_test.names(public.student_feed(), 'due_soon'), '|');

SELECT rls_test.act('bs1', 'b', '["student"]') \gset
SELECT rls_test.is('a student of school B sees only school B', rls_test.names(public.student_feed(), 'lessons') || '|' || rls_test.names(public.student_feed(), 'due_soon'), 'LB|A_b');

-- ---------------------------------------------------------------------------
-- Who may call it
-- ---------------------------------------------------------------------------

SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.refused('a teacher is refused', 'SELECT public.student_feed()', 'not_student');
SELECT rls_test.act('p1', 'a', '["parent"]') \gset
SELECT rls_test.refused('a parent is refused', 'SELECT public.student_feed()', 'not_student');
SELECT rls_test.act('s4', 'a', '["student"]') \gset
SELECT rls_test.refused('a removed student with a token that is still valid is refused', 'SELECT public.student_feed()', 'not_student');
SELECT rls_test.act('s1', 'b', '["student"]') \gset
SELECT rls_test.refused('a token for another school is refused', 'SELECT public.student_feed()', 'not_student');
SELECT rls_test.act('t1', 'a', '["student"]') \gset
SELECT rls_test.refused('a teacher whose token claims the student role is refused', 'SELECT public.student_feed()', 'not_student');
SELECT rls_test.anon_caller() \gset
SELECT rls_test.refused('a signed-out caller is refused', 'SELECT public.student_feed()', 'permission denied');
SELECT rls_test.owner() \gset

SELECT rls_test.is('signed-out callers cannot run it',
  has_function_privilege('anon', 'public.student_feed(integer, text)', 'EXECUTE')::text, 'false');
SELECT rls_test.is('signed-in users cannot call assert_active_student() directly',
  has_function_privilege('authenticated', 'public.assert_active_student()', 'EXECUTE')::text, 'false');

-- ---------------------------------------------------------------------------
-- Paging (NF-13): 150 more lessons in Class 1, 10 of them published at the same moment
-- ---------------------------------------------------------------------------

\o /dev/null
SELECT rls_test.lesson('P' || g, 'a', 'co1', 'published', make_interval(hours => 100 + g)) FROM generate_series(1, 140) g;
SELECT rls_test.lesson('Q' || g, 'a', 'co1', 'published', interval '50 hours') FROM generate_series(1, 10) g;
\o
UPDATE public.lessons SET published_at = (SELECT published_at FROM public.lessons WHERE id = rls_test.id('Q1'))
WHERE id IN (SELECT id FROM rls_test.ids WHERE name LIKE 'Q%');

SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT public.student_feed(p_page_size => 500) AS big \gset
SELECT rls_test.is('a page never holds more than 100 lessons, and says there is more',
  jsonb_array_length(:'big'::jsonb -> 'lessons') || '|' || (:'big'::jsonb -> 'paging' ->> 'page_size') || '|'
    || ((:'big'::jsonb -> 'paging' ->> 'next_cursor') IS NOT NULL)::text, '100|100|true');
SELECT rls_test.is('following the cursor with 100 a page: 2 pages, all 153 lessons once, due soon on page 1 only',
  rls_test.walk(100), '2:153:153:0');
SELECT rls_test.is('7 a page (cuts through the 10 published at the same moment): 22 pages, no repeats, none missed',
  rls_test.walk(7), '22:153:153:0');
SELECT rls_test.is('a page size below 1 counts as 1', jsonb_array_length(public.student_feed(p_page_size => 0) -> 'lessons')::text, '1');

SELECT rls_test.refused('a cursor that is not ours is refused', $$SELECT public.student_feed(p_cursor => 'not-a-cursor')$$, 'invalid_cursor');
SELECT rls_test.refused('a my_lessons cursor is refused',
  format('SELECT public.student_feed(p_cursor => %L)', rls_test.cursor_of(
    '{"c":"2026-01-01T00:00:00.000000Z","i":"00000000-0000-0000-0000-000000000000","d":"newest"}')), 'invalid_cursor');
SELECT rls_test.refused('a cursor with a bad date is refused',
  format('SELECT public.student_feed(p_cursor => %L)', rls_test.cursor_of(
    '{"c":"yesterday","i":"00000000-0000-0000-0000-000000000000","d":"feed"}')), 'invalid_cursor');

\echo 'All 0043 student feed tests passed. Rolling back.'
ROLLBACK;
