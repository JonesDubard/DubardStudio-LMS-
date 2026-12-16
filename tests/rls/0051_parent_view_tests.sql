-- Tests for 0051: the parent view (US-075).
-- Run on a database with 0001-0051 applied; rolled back at the end.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f tests/rls/0051_parent_view_tests.sql
-- Each check prints "ok - ..."; the first failure stops the script with "FAIL - ...".
--
-- What is checked, by task:
--   US-075.1  a parent lists their own linked children, and only active students
--   US-075.2  per child: upcoming work (soonest first), overdue work (not handed in, no released grade,
--             most recently missed first) and published lessons (newest first), a page at a time (NF-13)
--   US-075.3  parents can't change anything: every write a parent tries is refused or changes nothing
--   US-075.4  another child's data (this school or another) is refused with not_found; only an active
--             parent of the school may call the functions; cursors can't be reused across lists or children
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

-- Walk every page of one list for one child: "<pages>:<rows>:<distinct rows>".
CREATE FUNCTION rls_test.walk(child text, list text, size integer) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  cur text := NULL;
  ans jsonb;
  pages integer := 0;
  ids uuid[] := '{}';
BEGIN
  LOOP
    IF list = 'lessons' THEN
      ans := public.parent_child_lessons(rls_test.id(child), size, cur);
    ELSE
      ans := public.parent_child_work(rls_test.id(child), list, size, cur);
    END IF;
    pages := pages + 1;
    ids := ids || ARRAY(SELECT (x ->> 'id')::uuid FROM jsonb_array_elements(ans -> 'items') x);
    cur := ans -> 'paging' ->> 'next_cursor';
    EXIT WHEN cur IS NULL OR pages > 300;
  END LOOP;
  RETURN pages || ':' || cardinality(ids) || ':' || (SELECT count(DISTINCT u) FROM unnest(ids) u);
END $$;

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
    'published_at', CASE WHEN task_status = 'published' THEN now() - interval '30 days' END)));
END $$;

GRANT USAGE ON SCHEMA rls_test TO service_role, authenticated, anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO service_role, authenticated, anon;
GRANT SELECT ON rls_test.ids TO service_role, authenticated, anon;

SELECT rls_test.is('the parent functions have the named RPC arguments used by the app',
  (SELECT string_agg(r.routine_name || '(' || coalesce((
      SELECT string_agg(p.parameter_name || ' ' || p.data_type, ', ' ORDER BY p.ordinal_position)
      FROM information_schema.parameters p
      WHERE p.specific_schema = 'public' AND p.specific_name = r.specific_name AND p.parameter_mode = 'IN'), '') || ')',
    '; ' ORDER BY r.routine_name)
   FROM information_schema.routines r
   WHERE r.specific_schema = 'public' AND r.routine_name IN ('parent_children_list', 'parent_child_work', 'parent_child_lessons')),
  'parent_child_lessons(p_child_id uuid, p_page_size integer, p_cursor text); '
  || 'parent_child_work(p_child_id uuid, p_list text, p_page_size integer, p_cursor text); parent_children_list()');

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

-- Work in Class 1 Maths:
--   upcoming: U_soon (assignment in 3 days), U_quiz (quiz in 5 days), U_far (in 30 days), U_none (no due date)
--   overdue:  O_recent (2 days late), O_old (20 days late)
--   not shown: O_done (3 days late, s1 handed it in), O_graded (4 days late, released grade for s1),
--              O_quiz (a quiz, yesterday), D (draft, in 3 days)
-- Class 2 Art: A_c2 (in 3 days), A_c2late (2 days late). Later year: A_y2. School B: A_b.
SELECT rls_test.task('U_soon',   'a', 'co1', 'published', 'assignment', interval '3 days');
SELECT rls_test.task('U_quiz',   'a', 'co1', 'published', 'quiz',       interval '5 days');
SELECT rls_test.task('U_far',    'a', 'co1', 'published', 'assignment', interval '30 days');
SELECT rls_test.task('U_none',   'a', 'co1', 'published', 'assignment', NULL);
SELECT rls_test.task('O_recent', 'a', 'co1', 'published', 'assignment', interval '-2 days');
SELECT rls_test.task('O_old',    'a', 'co1', 'published', 'assignment', interval '-20 days');
SELECT rls_test.task('O_done',   'a', 'co1', 'published', 'assignment', interval '-3 days');
SELECT rls_test.task('O_graded', 'a', 'co1', 'published', 'assignment', interval '-4 days');
SELECT rls_test.task('O_quiz',   'a', 'co1', 'published', 'quiz',       interval '-1 day');
SELECT rls_test.task('D',        'a', 'co1', 'draft',     'assignment', interval '3 days');
SELECT rls_test.task('A_c2',     'a', 'co2', 'published', 'assignment', interval '3 days');
SELECT rls_test.task('A_c2late', 'a', 'co2', 'published', 'assignment', interval '-2 days');
SELECT rls_test.task('A_y2',     'a', 'co3', 'published', 'assignment', interval '3 days');
SELECT rls_test.task('A_b',      'b', 'co_b', 'published', 'assignment', interval '3 days');

ALTER TABLE public.submissions DISABLE TRIGGER USER;
SELECT rls_test.put('submissions', jsonb_build_object('tenant_id', rls_test.id('a'), 'assessment_id', rls_test.id('O_done'),
         'student_id', rls_test.id('s1'), 'text_content', 'my work', 'status', 'submitted', 'submitted_at', now() - interval '5 days'));
ALTER TABLE public.submissions ENABLE TRIGGER USER;
ALTER TABLE public.grades DISABLE TRIGGER USER;
SELECT rls_test.put('grades', jsonb_build_object('tenant_id', rls_test.id('a'), 'assessment_id', rls_test.id('O_graded'),
         'student_id', rls_test.id('s1'), 'graded_by', rls_test.id('t1'), 'score', 7, 'released_at', now() - interval '1 day'));
ALTER TABLE public.grades ENABLE TRIGGER USER;
\o

-- ---------------------------------------------------------------------------
-- US-075.1  My children
-- ---------------------------------------------------------------------------

SELECT rls_test.act('p1', 'a', '["parent"]') \gset
SELECT rls_test.is('a parent sees their linked children, by name', rls_test.names(public.parent_children_list(), 'children'), 's2,s1');
SELECT rls_test.is('a child has their id and name',
  (public.parent_children_list() -> 'children' -> 0 ->> 'name'), 'Abel');
SELECT rls_test.act('p6', 'a', '["parent"]') \gset
SELECT rls_test.is('a parent with no children gets an empty list', public.parent_children_list()::text, '{"children": []}');
SELECT rls_test.act('p4', 'a', '["parent"]') \gset
SELECT rls_test.is('a child who was removed from the school is not listed', public.parent_children_list()::text, '{"children": []}');
SELECT rls_test.act('bp1', 'b', '["parent"]') \gset
SELECT rls_test.is('a parent of school B sees only their school B child', rls_test.names(public.parent_children_list(), 'children'), 'bs1');

-- ---------------------------------------------------------------------------
-- US-075.2  A child's work and lessons
-- ---------------------------------------------------------------------------

SELECT rls_test.act('p1', 'a', '["parent"]') \gset
SELECT public.parent_child_work(rls_test.id('s1'), 'upcoming') AS up \gset
SELECT public.parent_child_work(rls_test.id('s1'), 'overdue') AS od \gset
SELECT public.parent_child_lessons(rls_test.id('s1')) AS le \gset

SELECT rls_test.is('upcoming: published work due from now on, soonest first, no due date last',
  rls_test.names(:'up'::jsonb), 'U_soon,U_quiz,U_far,U_none');
SELECT rls_test.is('overdue: assignments not handed in and not graded, most recently missed first',
  rls_test.names(:'od'::jsonb), 'O_recent,O_old');
SELECT rls_test.is('lessons: published lessons of the child''s classes this year, newest first',
  rls_test.names(:'le'::jsonb), 'L3,L2,L1');
SELECT rls_test.is('a work row has its type, due date, status, class and subject',
  (:'up'::jsonb -> 'items' -> 0 ->> 'type') || '|' || ((:'up'::jsonb -> 'items' -> 0 ->> 'due_date') IS NOT NULL)::text || '|'
    || (:'up'::jsonb -> 'items' -> 0 ->> 'status') || '|' || (:'up'::jsonb -> 'items' -> 0 ->> 'class_name') || '|'
    || (:'up'::jsonb -> 'items' -> 0 ->> 'subject_name'), 'assignment|true|upcoming|Class 1|Maths');
SELECT rls_test.is('an overdue row says overdue', :'od'::jsonb -> 'items' -> 0 ->> 'status', 'overdue');
SELECT rls_test.is('a lesson row has its class and subject',
  (:'le'::jsonb -> 'items' -> 0 ->> 'class_name') || '|' || (:'le'::jsonb -> 'items' -> 0 ->> 'subject_name'), 'Class 1|Maths');
SELECT rls_test.is('page size defaults to 20 and there is no next page',
  (:'le'::jsonb -> 'paging' ->> 'page_size') || '|' || coalesce(:'le'::jsonb -> 'paging' ->> 'next_cursor', 'none'), '20|none');
SELECT rls_test.is('handed-in work (O_done) and work with a released grade (O_graded) are not overdue',
  (position(rls_test.id('O_done')::text IN :'od') = 0 AND position(rls_test.id('O_graded')::text IN :'od') = 0)::text, 'true');
SELECT rls_test.is('a past quiz is neither upcoming nor overdue',
  (position(rls_test.id('O_quiz')::text IN :'up' || :'od') = 0)::text, 'true');
SELECT rls_test.is('drafts are never shown (lesson LD, assignment D); archived lessons neither',
  (position(rls_test.id('LD')::text IN :'le') = 0 AND position(rls_test.id('LA')::text IN :'le') = 0
   AND position(rls_test.id('D')::text IN :'up') = 0)::text, 'true');
SELECT rls_test.is('another class, another year and another school are not shown',
  (position(rls_test.id('A_c2')::text IN :'up') = 0 AND position(rls_test.id('A_y2')::text IN :'up') = 0
   AND position(rls_test.id('A_b')::text IN :'up') = 0 AND position(rls_test.id('L4')::text IN :'le') = 0
   AND position(rls_test.id('L5')::text IN :'le') = 0 AND position(rls_test.id('LB')::text IN :'le') = 0)::text, 'true');
SELECT rls_test.is('the second child (s2, Class 2) has their own work and lessons',
  rls_test.names(public.parent_child_work(rls_test.id('s2'), 'upcoming')) || '|'
  || rls_test.names(public.parent_child_work(rls_test.id('s2'), 'overdue')) || '|'
  || rls_test.names(public.parent_child_lessons(rls_test.id('s2'))), 'A_c2|A_c2late|L4');

-- A grade that is not released yet does not count: O_graded comes back as overdue.
SELECT rls_test.owner() \gset
UPDATE public.grades SET released_at = NULL WHERE assessment_id = rls_test.id('O_graded');
SELECT rls_test.act('p1', 'a', '["parent"]') \gset
SELECT rls_test.is('a grade that is not released yet does not count as done',
  rls_test.names(public.parent_child_work(rls_test.id('s1'), 'overdue')), 'O_recent,O_graded,O_old');
SELECT rls_test.owner() \gset
UPDATE public.grades SET released_at = now() WHERE assessment_id = rls_test.id('O_graded');

SELECT rls_test.act('p2', 'a', '["parent"]') \gset
SELECT rls_test.is('a child in no class has empty lists, not an error',
  (public.parent_child_work(rls_test.id('s3'), 'upcoming') -> 'items')::text || '|' || (public.parent_child_lessons(rls_test.id('s3')) -> 'items')::text, '[]|[]');
SELECT rls_test.act('p5', 'a', '["parent"]') \gset
SELECT rls_test.is('a child whose enrollment was withdrawn shows nothing',
  (public.parent_child_work(rls_test.id('s5'), 'upcoming') -> 'items')::text || '|' || (public.parent_child_lessons(rls_test.id('s5')) -> 'items')::text, '[]|[]');
SELECT rls_test.act('bp1', 'b', '["parent"]') \gset
SELECT rls_test.is('a parent of school B sees only school B',
  rls_test.names(public.parent_child_work(rls_test.id('bs1'), 'upcoming')) || '|' || rls_test.names(public.parent_child_lessons(rls_test.id('bs1'))), 'A_b|LB');

-- ---------------------------------------------------------------------------
-- US-075.4  Another child's data is refused, the same way for every reason
-- ---------------------------------------------------------------------------

SELECT rls_test.act('p1', 'a', '["parent"]') \gset
SELECT rls_test.refused('a child in the same class who is not mine (s6)', format('SELECT public.parent_child_work(%L, ''upcoming'')', rls_test.id('s6')), 'not_found');
SELECT rls_test.refused('lessons of a child who is not mine (s6)', format('SELECT public.parent_child_lessons(%L)', rls_test.id('s6')), 'not_found');
SELECT rls_test.refused('a child of another school (bs1)', format('SELECT public.parent_child_lessons(%L)', rls_test.id('bs1')), 'not_found');
SELECT rls_test.refused('a teacher''s id', format('SELECT public.parent_child_lessons(%L)', rls_test.id('t1')), 'not_found');
SELECT rls_test.refused('an id that does not exist', $$SELECT public.parent_child_lessons(gen_random_uuid())$$, 'not_found');
SELECT rls_test.refused('no id at all', $$SELECT public.parent_child_work(NULL, 'upcoming')$$, 'not_found');
SELECT rls_test.refused('a list that does not exist', format('SELECT public.parent_child_work(%L, ''grades'')', rls_test.id('s1')), 'invalid_list');
SELECT rls_test.act('p4', 'a', '["parent"]') \gset
SELECT rls_test.refused('my child who was removed from the school', format('SELECT public.parent_child_lessons(%L)', rls_test.id('s4')), 'not_found');
SELECT rls_test.act('p1', 'b', '["parent"]') \gset
SELECT rls_test.refused('my own child, with a token for another school', format('SELECT public.parent_child_lessons(%L)', rls_test.id('s1')), 'not_parent');

-- Who may call
SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.refused('a student is refused', 'SELECT public.parent_children_list()', 'not_parent');
SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.refused('a teacher is refused', format('SELECT public.parent_child_lessons(%L)', rls_test.id('s1')), 'not_parent');
SELECT rls_test.act('t1', 'a', '["parent"]') \gset
SELECT rls_test.refused('a teacher whose token claims the parent role is refused', 'SELECT public.parent_children_list()', 'not_parent');
SELECT rls_test.act('p3', 'a', '["parent"]') \gset
SELECT rls_test.refused('a removed parent with a token that is still valid is refused', format('SELECT public.parent_child_work(%L, ''upcoming'')', rls_test.id('s1')), 'not_parent');
SELECT rls_test.anon_caller() \gset
SELECT rls_test.refused('a signed-out caller is refused', 'SELECT public.parent_children_list()', 'permission denied');
SELECT rls_test.owner() \gset
SELECT rls_test.is('signed-out callers cannot run any of them',
  (has_function_privilege('anon', 'public.parent_children_list()', 'EXECUTE')
   OR has_function_privilege('anon', 'public.parent_child_work(uuid, text, integer, text)', 'EXECUTE')
   OR has_function_privilege('anon', 'public.parent_child_lessons(uuid, integer, text)', 'EXECUTE'))::text, 'false');
SELECT rls_test.is('signed-in users cannot call the inner helpers directly',
  (has_function_privilege('authenticated', 'public.assert_active_parent()', 'EXECUTE')
   OR has_function_privilege('authenticated', 'public.parent_child_courses(uuid, uuid)', 'EXECUTE')
   OR has_function_privilege('authenticated', 'public.parent_cursor_decode(text, text, uuid)', 'EXECUTE'))::text, 'false');

-- ---------------------------------------------------------------------------
-- US-075.3  Parents can't change anything (straight to the tables, as the app's client could)
-- ---------------------------------------------------------------------------

SELECT rls_test.act('p1', 'a', '["parent"]') \gset
SELECT rls_test.no_write('add a lesson', format($$INSERT INTO public.lessons (tenant_id, course_id, title, status, created_by)
  VALUES (%L, %L, 'x', 'draft', %L)$$, rls_test.id('a'), rls_test.id('co1'), rls_test.id('p1')));
SELECT rls_test.no_write('change a lesson', format($$UPDATE public.lessons SET title = 'x' WHERE id = %L$$, rls_test.id('L1')));
SELECT rls_test.no_write('delete a lesson', format($$DELETE FROM public.lessons WHERE id = %L$$, rls_test.id('L1')));
SELECT rls_test.no_write('change an assignment''s due date', format($$UPDATE public.assessments SET due_date = now() + interval '1 year' WHERE id = %L$$, rls_test.id('O_recent')));
SELECT rls_test.no_write('hand in work for my child', format($$INSERT INTO public.submissions (tenant_id, assessment_id, student_id, text_content)
  VALUES (%L, %L, %L, 'done')$$, rls_test.id('a'), rls_test.id('O_recent'), rls_test.id('s1')));
SELECT rls_test.no_write('change my child''s handed-in work', format($$UPDATE public.submissions SET text_content = 'x' WHERE assessment_id = %L$$, rls_test.id('O_done')));
SELECT rls_test.no_write('change my child''s grade', format($$UPDATE public.grades SET score = 10 WHERE assessment_id = %L$$, rls_test.id('O_graded')));
SELECT rls_test.no_write('add a grade', format($$INSERT INTO public.grades (tenant_id, assessment_id, student_id, graded_by, score)
  VALUES (%L, %L, %L, %L, 10)$$, rls_test.id('a'), rls_test.id('O_recent'), rls_test.id('s1'), rls_test.id('p1')));
SELECT rls_test.no_write('link myself to another child', format($$INSERT INTO public.parent_children (tenant_id, parent_id, student_id)
  VALUES (%L, %L, %L)$$, rls_test.id('a'), rls_test.id('p1'), rls_test.id('s6')));
SELECT rls_test.no_write('unlink my child', format($$DELETE FROM public.parent_children WHERE parent_id = %L$$, rls_test.id('p1')));
SELECT rls_test.no_write('move my child to another class', format($$UPDATE public.enrollments SET class_id = %L WHERE student_id = %L$$, rls_test.id('C2'), rls_test.id('s1')));
SELECT rls_test.no_write('rename my child', format($$UPDATE public.profiles SET full_name = 'x' WHERE id = %L$$, rls_test.id('s1')));
SELECT rls_test.no_write('make myself a teacher', format($$UPDATE public.memberships SET role = 'teacher' WHERE profile_id = %L$$, rls_test.id('p1')));
SELECT rls_test.owner() \gset
SELECT rls_test.is('and after all those tries, nothing changed',
  (SELECT count(*) FROM public.lessons WHERE tenant_id = rls_test.id('a'))::text || '|'
  || (SELECT title FROM public.lessons WHERE id = rls_test.id('L1')) || '|'
  || (SELECT count(*) FROM public.submissions WHERE tenant_id = rls_test.id('a'))::text || '|'
  || (SELECT score::int FROM public.grades WHERE assessment_id = rls_test.id('O_graded'))::text || '|'
  || (SELECT count(*) FROM public.parent_children WHERE parent_id = rls_test.id('p1'))::text || '|'
  || (SELECT full_name FROM public.profiles WHERE id = rls_test.id('s1')),
  '7|Lesson L1|1|7|2|Zara');

-- ---------------------------------------------------------------------------
-- Paging (NF-13)
--   150 more lessons in Class 1, 10 of them published at the same moment
--   60 more upcoming in Class 1: 20 due at the same moment, 20 with no due date
--   30 more overdue in Class 1, 10 of them due at the same moment
-- ---------------------------------------------------------------------------

\o /dev/null
SELECT rls_test.lesson('P' || g, 'a', 'co1', 'published', make_interval(hours => 100 + g)) FROM generate_series(1, 140) g;
SELECT rls_test.lesson('Q' || g, 'a', 'co1', 'published', interval '50 hours') FROM generate_series(1, 10) g;
SELECT rls_test.task('UP' || g, 'a', 'co1', 'published', 'assignment', make_interval(days => 40 + g)) FROM generate_series(1, 20) g;
SELECT rls_test.task('US' || g, 'a', 'co1', 'published', 'assignment', interval '10 days') FROM generate_series(1, 20) g;
SELECT rls_test.task('UN' || g, 'a', 'co1', 'published', 'assignment', NULL) FROM generate_series(1, 20) g;
SELECT rls_test.task('OP' || g, 'a', 'co1', 'published', 'assignment', make_interval(days => -(30 + g))) FROM generate_series(1, 20) g;
SELECT rls_test.task('OS' || g, 'a', 'co1', 'published', 'assignment', interval '-10 days') FROM generate_series(1, 10) g;
\o
UPDATE public.lessons SET published_at = (SELECT published_at FROM public.lessons WHERE id = rls_test.id('Q1'))
WHERE id IN (SELECT id FROM rls_test.ids WHERE name LIKE 'Q%');
UPDATE public.assessments SET due_date = (SELECT due_date FROM public.assessments WHERE id = rls_test.id('US1'))
WHERE id IN (SELECT id FROM rls_test.ids WHERE name LIKE 'US%');
UPDATE public.assessments SET due_date = (SELECT due_date FROM public.assessments WHERE id = rls_test.id('OS1'))
WHERE id IN (SELECT id FROM rls_test.ids WHERE name LIKE 'OS%');

SELECT rls_test.act('p1', 'a', '["parent"]') \gset
SELECT public.parent_child_lessons(rls_test.id('s1'), 500) AS big \gset
SELECT rls_test.is('a page never holds more than 100, and says there is more',
  jsonb_array_length(:'big'::jsonb -> 'items') || '|' || (:'big'::jsonb -> 'paging' ->> 'page_size') || '|'
    || ((:'big'::jsonb -> 'paging' ->> 'next_cursor') IS NOT NULL)::text, '100|100|true');
SELECT rls_test.is('lessons, 7 a page (cuts through 10 at the same moment): all 153 once', rls_test.walk('s1', 'lessons', 7), '22:153:153');
SELECT rls_test.is('upcoming, 7 a page (cuts through 20 at the same moment and 21 with no due date): all 64 once',
  rls_test.walk('s1', 'upcoming', 7), '10:64:64');
SELECT rls_test.is('upcoming, 1 a page: all 64 once', rls_test.walk('s1', 'upcoming', 1), '64:64:64');
SELECT rls_test.is('overdue, 4 a page (cuts through 10 at the same moment): all 32 once', rls_test.walk('s1', 'overdue', 4), '8:32:32');
SELECT rls_test.is('upcoming in order: soonest first, the 21 with no due date at the end',
  (SELECT string_agg(CASE WHEN x ->> 'due_date' IS NULL THEN 'n' ELSE 'd' END, '' ORDER BY o)
   FROM jsonb_array_elements(public.parent_child_work(rls_test.id('s1'), 'upcoming', 100) -> 'items') WITH ORDINALITY e(x, o)),
  repeat('d', 43) || repeat('n', 21));
SELECT rls_test.is('a page size below 1 counts as 1', jsonb_array_length(public.parent_child_lessons(rls_test.id('s1'), 0) -> 'items')::text, '1');

SELECT public.parent_child_lessons(rls_test.id('s1'), 5) -> 'paging' ->> 'next_cursor' AS lcur \gset
SELECT public.parent_child_work(rls_test.id('s1'), 'upcoming', 5) -> 'paging' ->> 'next_cursor' AS ucur \gset
SELECT rls_test.refused('a lessons cursor is refused for work', format('SELECT public.parent_child_work(%L, ''upcoming'', 5, %L)', rls_test.id('s1'), :'lcur'), 'invalid_cursor');
SELECT rls_test.refused('an upcoming cursor is refused for overdue', format('SELECT public.parent_child_work(%L, ''overdue'', 5, %L)', rls_test.id('s1'), :'ucur'), 'invalid_cursor');
SELECT rls_test.refused('a cursor of one child is refused for another', format('SELECT public.parent_child_lessons(%L, 5, %L)', rls_test.id('s2'), :'lcur'), 'invalid_cursor');
SELECT rls_test.refused('a cursor that is not ours is refused', format('SELECT public.parent_child_lessons(%L, 5, ''not-a-cursor'')', rls_test.id('s1')), 'invalid_cursor');
SELECT rls_test.refused('a student feed cursor is refused', format('SELECT public.parent_child_lessons(%L, 5, %L)', rls_test.id('s1'), rls_test.cursor_of(
    '{"c":"2026-01-01T00:00:00.000000Z","i":"00000000-0000-0000-0000-000000000000","d":"feed"}')), 'invalid_cursor');
SELECT rls_test.refused('a cursor with a bad date is refused', format('SELECT public.parent_child_lessons(%L, 5, %L)', rls_test.id('s1'), rls_test.cursor_of(
    format('{"t":"yesterday","i":"00000000-0000-0000-0000-000000000000","ch":"%s","d":"parent_lessons"}', rls_test.id('s1')))), 'invalid_cursor');
SELECT rls_test.refused('a child that is not mine is refused before any cursor is read', format('SELECT public.parent_child_lessons(%L, 5, %L)', rls_test.id('s6'), :'lcur'), 'not_found');

\echo 'All 0051 parent view tests passed. Rolling back.'
ROLLBACK;
