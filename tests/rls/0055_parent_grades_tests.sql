-- Tests for 0055: a parent sees their child's released grades and feedback (US-078).
-- Run on a database with 0001-0055 applied; rolled back at the end.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f tests/rls/0055_parent_grades_tests.sql
-- Each check prints "ok - ..."; the first failure stops the script with "FAIL - ...".
--
-- What is checked, by task:
--   US-078.1  a parent gets their linked child's released grades and feedback, newest first, with the
--             class and subject of each, a page at a time (NF-13)
--   US-078.2  grades that are not released yet are hidden; another child's grades (this school or
--             another) are refused with not_found; only an active parent of the school may call it
--   Also: parents can't change any grade, and cursors can't be reused for another list or child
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

-- Names, in order, of the "items" (or "children") of an answer.
CREATE FUNCTION rls_test.names(answer jsonb, list text DEFAULT 'items') RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(coalesce(i.name, '?'), ',' ORDER BY e.ord), '')
  FROM jsonb_array_elements(answer -> list) WITH ORDINALITY AS e(x, ord)
  LEFT JOIN rls_test.ids i ON i.id = (e.x ->> 'id')::uuid
$$;

-- Run a write as the current caller: "refused", or the number of rows it changed.
CREATE FUNCTION rls_test.write(stmt text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  n integer;
BEGIN
  EXECUTE stmt;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n::text;
EXCEPTION WHEN OTHERS THEN
  RETURN 'refused';
END $$;
CREATE FUNCTION rls_test.no_write(label text, stmt text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
  got text := rls_test.write(stmt);
BEGIN
  IF got NOT IN ('refused', '0') THEN
    RAISE EXCEPTION 'FAIL - % (changed % rows)', label, got;
  END IF;
  RAISE NOTICE 'ok - % (%)', label, CASE got WHEN 'refused' THEN 'refused' ELSE 'changed nothing' END;
END $$;

-- A lesson made by the owner, published (or not) a given time ago.
CREATE FUNCTION rls_test.task(n text, school text, course text, task_status text, task_type text, due interval) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM rls_test.name_it(n, rls_test.put('assessments', jsonb_build_object(
    'tenant_id', rls_test.id(school), 'course_id', rls_test.id(course), 'title', 'Task ' || n,
    'type', task_type, 'max_score', CASE WHEN task_type = 'assignment' THEN NULL ELSE 10 END,
    'status', task_status, 'created_by', rls_test.id(CASE school WHEN 'a' THEN 't1' ELSE 'bt1' END),
    'due_date', now() + due,
    'published_at', CASE WHEN task_status = 'published' THEN now() - interval '30 days' END)));
END $$;


-- A grade made by the owner (triggers off, so the release time can be set): released some time ago,
-- or not released (NULL).
CREATE FUNCTION rls_test.grade(n text, school text, task text, student text, score numeric, feedback text, released_ago interval)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM rls_test.name_it(n, rls_test.put('grades', jsonb_build_object(
    'tenant_id', rls_test.id(school), 'assessment_id', rls_test.id(task), 'student_id', rls_test.id(student),
    'graded_by', rls_test.id(CASE school WHEN 'a' THEN 't1' ELSE 'bt1' END),
    'score', score, 'feedback', feedback, 'released_at', now() - released_ago)));
END $$;

-- Walk every page of one child's grades: "<pages>:<rows>:<distinct rows>".
CREATE FUNCTION rls_test.walk(child text, size integer) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  cur text := NULL;
  ans jsonb;
  pages integer := 0;
  ids uuid[] := '{}';
BEGIN
  LOOP
    ans := public.parent_child_grades(rls_test.id(child), size, cur);
    pages := pages + 1;
    ids := ids || ARRAY(SELECT (x ->> 'id')::uuid FROM jsonb_array_elements(ans -> 'items') x);
    cur := ans -> 'paging' ->> 'next_cursor';
    EXIT WHEN cur IS NULL OR pages > 300;
  END LOOP;
  RETURN pages || ':' || cardinality(ids) || ':' || (SELECT count(DISTINCT u) FROM unnest(ids) u);
END $$;

GRANT USAGE ON SCHEMA rls_test TO service_role, authenticated, anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO service_role, authenticated, anon;
GRANT SELECT ON rls_test.ids TO service_role, authenticated, anon;

SELECT rls_test.is('parent_child_grades has the named RPC arguments used by the app',
  (SELECT string_agg(p.parameter_name || ' ' || p.data_type, ', ' ORDER BY p.ordinal_position)
   FROM information_schema.routines r
   JOIN information_schema.parameters p ON p.specific_schema = r.specific_schema AND p.specific_name = r.specific_name
   WHERE r.specific_schema = 'public' AND r.routine_name = 'parent_child_grades' AND p.parameter_mode = 'IN'),
  'p_child_id uuid, p_page_size integer, p_cursor text');

-- ---------------------------------------------------------------------------
-- Two schools
--   A: teacher t1; students s1 (Class 1), s2 (Class 2), s3 (no class), s4 (Class 1, removed from the
--      school), s5 (Class 1, enrollment withdrawn), s6 (Class 1, nobody's child)
--      parents p1 (children s2 and s1), p2 (child s3), p3 (child s1, removed from the school),
--      p4 (child s4, the removed student), p5 (child s5), p6 (no children)
--   B: teacher bt1, student bs1, parent bp1 (child bs1)
-- Courses: co1 = Class 1 Maths this year, co2 = Class 2 Art this year, co3 = Class 1 Maths, a later year.
-- ---------------------------------------------------------------------------

INSERT INTO auth.users (id, email) VALUES
  ('f7500000-0a75-4a75-8a75-000000000001', 'pa75@test'),
  ('a7500000-0a75-4a75-8a75-000000000011', 't1-a75@test'),
  ('a7500000-0a75-4a75-8a75-000000000021', 's1-a75@test'),
  ('a7500000-0a75-4a75-8a75-000000000022', 's2-a75@test'),
  ('a7500000-0a75-4a75-8a75-000000000023', 's3-a75@test'),
  ('a7500000-0a75-4a75-8a75-000000000024', 's4-a75@test'),
  ('a7500000-0a75-4a75-8a75-000000000025', 's5-a75@test'),
  ('a7500000-0a75-4a75-8a75-000000000026', 's6-a75@test'),
  ('a7500000-0a75-4a75-8a75-000000000031', 'p1-a75@test'),
  ('a7500000-0a75-4a75-8a75-000000000032', 'p2-a75@test'),
  ('a7500000-0a75-4a75-8a75-000000000033', 'p3-a75@test'),
  ('a7500000-0a75-4a75-8a75-000000000034', 'p4-a75@test'),
  ('a7500000-0a75-4a75-8a75-000000000035', 'p5-a75@test'),
  ('a7500000-0a75-4a75-8a75-000000000036', 'p6-a75@test'),
  ('b7500000-0a75-4a75-8a75-000000000011', 'bt1-b75@test'),
  ('b7500000-0a75-4a75-8a75-000000000021', 'bs1-b75@test'),
  ('b7500000-0a75-4a75-8a75-000000000031', 'bp1-b75@test');
INSERT INTO public.platform_admins (id, full_name, email, is_active)
VALUES ('f7500000-0a75-4a75-8a75-000000000001', 'PA', 'pa75@test', true);

SET LOCAL ROLE service_role;
SELECT public.provision_tenant('School A', 't75-a', 'Ama', 'ama@t75a.test', 'f7500000-0a75-4a75-8a75-000000000001');
SELECT public.provision_tenant('School B', 't75-b', 'Bo',  'bo@t75b.test',  'f7500000-0a75-4a75-8a75-000000000001');
RESET ROLE;

INSERT INTO rls_test.ids SELECT 'a', id FROM public.tenants WHERE subdomain = 't75-a';
INSERT INTO rls_test.ids SELECT 'b', id FROM public.tenants WHERE subdomain = 't75-b';
INSERT INTO rls_test.ids
SELECT split_part(split_part(u.email, '@', 1), '-', 1), u.id
FROM auth.users u WHERE u.id::text ~ '^[ab]7500000-0a75-4a75-8a75-';

INSERT INTO public.profiles (id, tenant_id, full_name, email)
SELECT u.id, CASE WHEN u.id::text LIKE 'a%' THEN rls_test.id('a') ELSE rls_test.id('b') END,
       CASE split_part(split_part(u.email, '@', 1), '-', 1) WHEN 's1' THEN 'Zara' WHEN 's2' THEN 'Abel' ELSE u.email END,
       u.email
FROM auth.users u WHERE u.id::text ~ '^[ab]7500000-0a75-4a75-8a75-'
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.memberships (tenant_id, profile_id, role, status)
SELECT CASE WHEN i.name LIKE 'b%' THEN rls_test.id('b') ELSE rls_test.id('a') END, i.id,
       (CASE substr(regexp_replace(i.name, '^b', ''), 1, 1) WHEN 't' THEN 'teacher' WHEN 's' THEN 'student' ELSE 'parent' END)::public.user_role,
       'active'
FROM rls_test.ids i WHERE i.name ~ '^b?[tsp][0-9]$';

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

SELECT rls_test.put('enrollments', jsonb_build_object('tenant_id', rls_test.id('a'), 'student_id', rls_test.id(s), 'class_id', rls_test.id(c), 'academic_year_id', rls_test.id('Y1'), 'status', st))
FROM (VALUES ('s1', 'C1', 'active'), ('s2', 'C2', 'active'), ('s4', 'C1', 'active'), ('s5', 'C1', 'withdrawn'), ('s6', 'C1', 'active')) v(s, c, st);

INSERT INTO public.parent_children (tenant_id, parent_id, student_id)
SELECT rls_test.id('a'), rls_test.id(p), rls_test.id(s)
FROM (VALUES ('p1', 's1'), ('p1', 's2'), ('p2', 's3'), ('p3', 's1'), ('p4', 's4'), ('p5', 's5')) v(p, s);
-- p3 and s4 are removed from the school after being set up (their tokens still say parent / student).
UPDATE public.memberships SET status = 'removed' WHERE profile_id IN (rls_test.id('p3'), rls_test.id('s4'));

SELECT rls_test.name_it('cl_b', rls_test.put('classes',  jsonb_build_object('tenant_id', rls_test.id('b'), 'name', 'B class')));
SELECT rls_test.name_it('su_b', rls_test.put('subjects', jsonb_build_object('tenant_id', rls_test.id('b'), 'name', 'B subject')));
SELECT rls_test.name_it('cs_b', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('b'), 'class_id', rls_test.id('cl_b'), 'subject_id', rls_test.id('su_b'))));
SELECT rls_test.name_it('co_b', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('b'), 'class_subject_id', rls_test.id('cs_b'),
         'term_id', (SELECT id FROM public.terms WHERE tenant_id = rls_test.id('b') ORDER BY start_date, sequence LIMIT 1))));
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('b'), 'teacher_id', rls_test.id('bt1'), 'class_subject_id', rls_test.id('cs_b')));
SELECT rls_test.put('enrollments', jsonb_build_object('tenant_id', rls_test.id('b'), 'student_id', rls_test.id('bs1'), 'class_id', rls_test.id('cl_b'),
         'academic_year_id', (SELECT academic_year_id FROM public.terms WHERE tenant_id = rls_test.id('b') ORDER BY start_date, sequence LIMIT 1)));
INSERT INTO public.parent_children (tenant_id, parent_id, student_id) VALUES (rls_test.id('b'), rls_test.id('bp1'), rls_test.id('bs1'));

-- Assessments, all published. Class 1 Maths (co1): Q1 (quiz), X1 (test), H1 (assignment), E1 (exam),
-- B1 (quiz). Class 2 Art (co2): A1. Later year Maths (co3): Y1Q. School B: BQ.
SELECT rls_test.task(n, s, c, 'published', ty, interval '-10 days')
FROM (VALUES ('Q1', 'a', 'co1', 'quiz'), ('X1', 'a', 'co1', 'test'), ('H1', 'a', 'co1', 'assignment'),
             ('E1', 'a', 'co1', 'exam'), ('B1', 'a', 'co1', 'quiz'), ('A1', 'a', 'co2', 'test'),
             ('Y1Q', 'a', 'co3', 'quiz'), ('BQ', 'b', 'co_b', 'quiz')) v(n, s, c, ty);

-- Grades of s1 (child of p1):
--   g_q1  quiz 8/10 with feedback, released 3 days ago      g_x1  test 6/10, no feedback, released 1 day ago
--   g_h1  assignment, feedback only, released 2 days ago     g_y1  later-year quiz 5/10, released 4 days ago
--   g_e1  exam 9/10 with feedback, NOT released              g_b1  released, but no score and blank feedback
-- s2 (also p1's child): g_a1 released. s6 (same class, not p1's): g_s6. School B, bs1: g_bs.
ALTER TABLE public.grades DISABLE TRIGGER USER;
SELECT rls_test.grade('g_q1', 'a', 'Q1',  's1', 8,    'Good work', interval '3 days');
SELECT rls_test.grade('g_x1', 'a', 'X1',  's1', 6,    NULL,        interval '1 day');
SELECT rls_test.grade('g_h1', 'a', 'H1',  's1', NULL, 'Please redo question 2', interval '2 days');
SELECT rls_test.grade('g_y1', 'a', 'Y1Q', 's1', 5,    NULL,        interval '4 days');
SELECT rls_test.grade('g_e1', 'a', 'E1',  's1', 9,    'Hidden until released', NULL);
SELECT rls_test.grade('g_b1', 'a', 'B1',  's1', NULL, '   ',       interval '5 hours');
SELECT rls_test.grade('g_a1', 'a', 'A1',  's2', 7,    'Nice colours', interval '1 day');
SELECT rls_test.grade('g_s6', 'a', 'Q1',  's6', 10,   'Not your child', interval '1 day');
SELECT rls_test.grade('g_bs', 'b', 'BQ',  'bs1', 4,   NULL,        interval '1 day');
ALTER TABLE public.grades ENABLE TRIGGER USER;
\o

-- ---------------------------------------------------------------------------
-- US-078.1  My child's released grades and feedback
-- ---------------------------------------------------------------------------

SELECT rls_test.act('p1', 'a', '["parent"]') \gset
SELECT rls_test.is('a parent sees their child''s released grades, newest first (any class or year)',
  rls_test.names(public.parent_child_grades(rls_test.id('s1'))), 'g_x1,g_h1,g_q1,g_y1');
SELECT rls_test.is('a grade row has its assessment, type, score, maximum, feedback, class and subject',
  (SELECT x ->> 'title' || '|' || (x ->> 'type') || '|' || (x ->> 'score') || '/' || (x ->> 'max_score') || '|'
          || (x ->> 'feedback') || '|' || (x ->> 'class_name') || '|' || (x ->> 'subject_name') || '|'
          || ((x ->> 'assessment_id')::uuid = rls_test.id('Q1'))::text || '|' || ((x ->> 'released_at') IS NOT NULL)::text
   FROM jsonb_array_elements(public.parent_child_grades(rls_test.id('s1')) -> 'items') x
   WHERE (x ->> 'id')::uuid = rls_test.id('g_q1')),
  'Task Q1|quiz|8/10|Good work|Class 1|Maths|true|true');
SELECT rls_test.is('feedback without a score is shown, with no score',
  (SELECT coalesce(x ->> 'score', 'none') || '|' || (x ->> 'feedback')
   FROM jsonb_array_elements(public.parent_child_grades(rls_test.id('s1')) -> 'items') x
   WHERE (x ->> 'id')::uuid = rls_test.id('g_h1')),
  'none|Please redo question 2');
SELECT rls_test.is('a score without feedback has no feedback',
  (SELECT coalesce(x ->> 'feedback', 'none')
   FROM jsonb_array_elements(public.parent_child_grades(rls_test.id('s1')) -> 'items') x
   WHERE (x ->> 'id')::uuid = rls_test.id('g_x1')),
  'none');
SELECT rls_test.is('the second child has their own grades', rls_test.names(public.parent_child_grades(rls_test.id('s2'))), 'g_a1');
SELECT rls_test.is('page size defaults to 20 and there is no next page',
  (public.parent_child_grades(rls_test.id('s1')) -> 'paging')::text, '{"page_size": 20, "next_cursor": null}');
SELECT rls_test.act('p2', 'a', '["parent"]') \gset
SELECT rls_test.is('a child with no grades has an empty list, not an error',
  jsonb_array_length(public.parent_child_grades(rls_test.id('s3')) -> 'items')::text, '0');
SELECT rls_test.act('bp1', 'b', '["parent"]') \gset
SELECT rls_test.is('a parent of school B sees only school B', rls_test.names(public.parent_child_grades(rls_test.id('bs1'))), 'g_bs');

-- ---------------------------------------------------------------------------
-- US-078.2  Grades before release are hidden
-- ---------------------------------------------------------------------------

SELECT rls_test.act('p1', 'a', '["parent"]') \gset
SELECT rls_test.is('a grade that is not released yet is not shown (g_e1), nor an empty released one (g_b1)',
  (SELECT count(*) FROM jsonb_array_elements(public.parent_child_grades(rls_test.id('s1'), 100) -> 'items') x
   WHERE (x ->> 'id')::uuid IN (rls_test.id('g_e1'), rls_test.id('g_b1')))::text, '0');
SELECT rls_test.is('and its feedback appears nowhere in the answer',
  position('Hidden until released' IN public.parent_child_grades(rls_test.id('s1'), 100)::text)::text, '0');

-- ---------------------------------------------------------------------------
-- Parents can't change any grade (straight to the table, as the app's client could)
-- ---------------------------------------------------------------------------

SELECT rls_test.no_write('raise my child''s score', format($$UPDATE public.grades SET score = 10 WHERE id = %L$$, rls_test.id('g_x1')));
SELECT rls_test.no_write('release a grade early', format($$UPDATE public.grades SET released_at = now() WHERE id = %L$$, rls_test.id('g_e1')));
SELECT rls_test.no_write('change the feedback', format($$UPDATE public.grades SET feedback = 'x' WHERE id = %L$$, rls_test.id('g_q1')));
SELECT rls_test.no_write('delete a grade', format($$DELETE FROM public.grades WHERE id = %L$$, rls_test.id('g_x1')));
SELECT rls_test.no_write('add a grade', format($$INSERT INTO public.grades (tenant_id, assessment_id, student_id, graded_by, score, released_at)
  VALUES (%L, %L, %L, %L, 10, now())$$, rls_test.id('a'), rls_test.id('B1'), rls_test.id('s2'), rls_test.id('p1')));
SELECT rls_test.no_write('read an unreleased grade straight from the table',
  format($$SELECT 1 FROM public.grades WHERE id = %L$$, rls_test.id('g_e1')));
SELECT rls_test.owner() \gset
SELECT rls_test.is('and after all those tries, nothing changed',
  (SELECT score::int FROM public.grades WHERE id = rls_test.id('g_x1'))::text || '|'
  || ((SELECT released_at FROM public.grades WHERE id = rls_test.id('g_e1')) IS NULL)::text || '|'
  || (SELECT feedback FROM public.grades WHERE id = rls_test.id('g_q1')) || '|'
  || (SELECT count(*) FROM public.grades WHERE tenant_id = rls_test.id('a'))::text,
  '6|true|Good work|8');

-- Once the teacher releases it, it shows, first.
ALTER TABLE public.grades DISABLE TRIGGER USER;
UPDATE public.grades SET released_at = now() WHERE id = rls_test.id('g_e1');
ALTER TABLE public.grades ENABLE TRIGGER USER;
SELECT rls_test.act('p1', 'a', '["parent"]') \gset
SELECT rls_test.is('once released, the grade shows, newest first',
  rls_test.names(public.parent_child_grades(rls_test.id('s1'))), 'g_e1,g_x1,g_h1,g_q1,g_y1');

-- ---------------------------------------------------------------------------
-- US-078.2  Another child's grades are refused, the same way for every reason
-- ---------------------------------------------------------------------------

SELECT rls_test.refused('a child in the same class who is not mine (s6)', format('SELECT public.parent_child_grades(%L)', rls_test.id('s6')), 'not_found');
SELECT rls_test.refused('a child of another school (bs1)', format('SELECT public.parent_child_grades(%L)', rls_test.id('bs1')), 'not_found');
SELECT rls_test.refused('a teacher''s id', format('SELECT public.parent_child_grades(%L)', rls_test.id('t1')), 'not_found');
SELECT rls_test.refused('an id that does not exist', $$SELECT public.parent_child_grades(gen_random_uuid())$$, 'not_found');
SELECT rls_test.refused('no id at all', $$SELECT public.parent_child_grades(NULL)$$, 'not_found');
SELECT rls_test.act('p4', 'a', '["parent"]') \gset
SELECT rls_test.refused('my child who was removed from the school', format('SELECT public.parent_child_grades(%L)', rls_test.id('s4')), 'not_found');
SELECT rls_test.act('p1', 'b', '["parent"]') \gset
SELECT rls_test.refused('my own child, with a token for another school', format('SELECT public.parent_child_grades(%L)', rls_test.id('s1')), 'not_parent');

-- Who may call
SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.refused('a student is refused, even for their own grades', format('SELECT public.parent_child_grades(%L)', rls_test.id('s1')), 'not_parent');
SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.refused('a teacher is refused', format('SELECT public.parent_child_grades(%L)', rls_test.id('s1')), 'not_parent');
SELECT rls_test.act('t1', 'a', '["parent"]') \gset
SELECT rls_test.refused('a teacher whose token claims the parent role is refused', format('SELECT public.parent_child_grades(%L)', rls_test.id('s1')), 'not_parent');
SELECT rls_test.act('p3', 'a', '["parent"]') \gset
SELECT rls_test.refused('a removed parent with a token that is still valid is refused', format('SELECT public.parent_child_grades(%L)', rls_test.id('s1')), 'not_parent');
SELECT rls_test.act('p1', 'a', '["parent"]') \gset
SELECT rls_test.refused('a parent cannot call the shared inner query directly',
  format('SELECT * FROM public.released_grades_for(%L, %L, 10)', rls_test.id('a'), rls_test.id('s6')), 'permission denied');
SELECT rls_test.anon_caller() \gset
SELECT rls_test.refused('a signed-out caller is refused', format('SELECT public.parent_child_grades(%L)', rls_test.id('s1')), 'permission denied');
SELECT rls_test.owner() \gset
SELECT rls_test.is('signed-out callers cannot run it; signed-in users cannot run the inner query',
  (has_function_privilege('anon', 'public.parent_child_grades(uuid, integer, text)', 'EXECUTE')
   OR has_function_privilege('authenticated', 'public.released_grades_for(uuid, uuid, integer, timestamptz, uuid)', 'EXECUTE')
   OR has_function_privilege('anon', 'public.released_grades_for(uuid, uuid, integer, timestamptz, uuid)', 'EXECUTE'))::text, 'false');
SELECT rls_test.is('both functions are definer functions with an empty search path',
  (SELECT string_agg(p.proname || ':' || p.prosecdef || ':' || coalesce(array_to_string(p.proconfig, ','), ''), ' ' ORDER BY p.proname)
   FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('parent_child_grades', 'released_grades_for')),
  'parent_child_grades:true:search_path="" released_grades_for:true:search_path=""');

-- ---------------------------------------------------------------------------
-- Paging (NF-13): 45 more released grades for s1, 10 of them released at the same moment
-- ---------------------------------------------------------------------------

\o /dev/null
SELECT rls_test.task('PQ' || g, 'a', 'co1', 'published', 'quiz', interval '-10 days') FROM generate_series(1, 45) g;
ALTER TABLE public.grades DISABLE TRIGGER USER;
SELECT rls_test.grade('pg' || g, 'a', 'PQ' || g, 's1', g % 10, NULL, make_interval(days => 10 + g)) FROM generate_series(1, 35) g;
SELECT rls_test.grade('pg' || g, 'a', 'PQ' || g, 's1', 1, NULL, interval '20 days') FROM generate_series(36, 45) g;
UPDATE public.grades SET released_at = (SELECT released_at FROM public.grades WHERE id = rls_test.id('pg36'))
WHERE id IN (SELECT id FROM rls_test.ids WHERE name ~ '^pg(3[6-9]|4[0-5])$');
ALTER TABLE public.grades ENABLE TRIGGER USER;
\o

SELECT rls_test.act('p1', 'a', '["parent"]') \gset
SELECT public.parent_child_grades(rls_test.id('s1'), 500) AS big \gset
SELECT rls_test.is('a page never holds more than 100 (all 50 fit, so no next page)',
  jsonb_array_length(:'big'::jsonb -> 'items') || '|' || (:'big'::jsonb -> 'paging' ->> 'page_size') || '|'
    || ((:'big'::jsonb -> 'paging' ->> 'next_cursor') IS NULL)::text, '50|100|true');
SELECT rls_test.is('7 a page (cuts through 10 released at the same moment): all 50 once', rls_test.walk('s1', 7), '8:50:50');
SELECT rls_test.is('1 a page: all 50 once', rls_test.walk('s1', 1), '50:50:50');
SELECT rls_test.is('newest release first, all the way down',
  (SELECT bool_and(a >= b)::text FROM (
     SELECT (x ->> 'released_at')::timestamptz AS a,
            lead((x ->> 'released_at')::timestamptz) OVER (ORDER BY o) AS b
     FROM jsonb_array_elements(:'big'::jsonb -> 'items') WITH ORDINALITY e(x, o)) t WHERE b IS NOT NULL), 'true');
SELECT rls_test.is('a page size below 1 counts as 1', jsonb_array_length(public.parent_child_grades(rls_test.id('s1'), 0) -> 'items')::text, '1');

SELECT public.parent_child_grades(rls_test.id('s1'), 5) -> 'paging' ->> 'next_cursor' AS gcur \gset
SELECT public.parent_child_lessons(rls_test.id('s1'), 1) -> 'paging' ->> 'next_cursor' AS lcur \gset
SELECT rls_test.refused('a lessons cursor is refused for grades', format('SELECT public.parent_child_grades(%L, 5, %L)', rls_test.id('s1'),
    rls_test.cursor_of(format('{"t":"2026-01-01T00:00:00.000000Z","i":"00000000-0000-0000-0000-000000000000","ch":"%s","d":"parent_lessons"}', rls_test.id('s1')))), 'invalid_cursor');
SELECT rls_test.refused('a grades cursor of one child is refused for another', format('SELECT public.parent_child_grades(%L, 5, %L)', rls_test.id('s2'), :'gcur'), 'invalid_cursor');
SELECT rls_test.refused('a grades cursor is refused for lessons', format('SELECT public.parent_child_lessons(%L, 5, %L)', rls_test.id('s1'), :'gcur'), 'invalid_cursor');
SELECT rls_test.refused('a cursor that is not ours is refused', format('SELECT public.parent_child_grades(%L, 5, ''not-a-cursor'')', rls_test.id('s1')), 'invalid_cursor');
SELECT rls_test.refused('a cursor with no time is refused', format('SELECT public.parent_child_grades(%L, 5, %L)', rls_test.id('s1'),
    rls_test.cursor_of(format('{"i":"00000000-0000-0000-0000-000000000000","ch":"%s","d":"parent_grades"}', rls_test.id('s1')))), 'invalid_cursor');
SELECT rls_test.refused('a child that is not mine is refused before any cursor is read', format('SELECT public.parent_child_grades(%L, 5, %L)', rls_test.id('s6'), :'gcur'), 'not_found');

\echo 'All 0055 parent grades tests passed. Rolling back.'
ROLLBACK;
