-- Tests for 0057: recording paper quiz, test and exam marks for a whole class in one call (US-088).
-- Run on a database with 0001-0057 applied; rolled back at the end.
--   Get-Content tests/rls/0057_paper_marks_tests.sql | docker exec -i supabase_db_dubardstudio-lms psql -U postgres -v ON_ERROR_STOP=1
-- Each check prints "ok - ..."; the first failure stops the script with "FAIL - ...".
--
-- What is checked, by task:
--   US-088.1  quiz, test and exam take marks; an assignment, an archived assessment and a draft (for release) don't
--   US-088.2  one call saves marks for many students, as grades with no submission; all or nothing;
--             saving again updates; a released mark stays released and keeps its first release time
--   US-088.3  a mark above max_score is refused, through the function and straight on the table
--   Release   students and parents see a mark only after it is released (US-059)
--   Callers   only an active teacher of the school who teaches the assessment; only students enrolled in its class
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

-- Marks as JSON: rls_test.marks('s1=15,s2=8') or with feedback 's2=8:Good work'. An empty score is written as "".
CREATE FUNCTION rls_test.marks(spec text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'student_id', rls_test.id(split_part(part, '=', 1)),
           'score', split_part(split_part(part, '=', 2), ':', 1),
           'feedback', nullif(split_part(split_part(part, '=', 2), ':', 2), '')))
         ORDER BY ord), '[]'::jsonb)
  FROM unnest(string_to_array(spec, ',')) WITH ORDINALITY AS u(part, ord)
$$;
-- One student's grade on one assessment, as the table owner: "score|feedback|released?|submission?|graded_by".
CREATE FUNCTION rls_test.grade(task text, who text) RETURNS text LANGUAGE sql SECURITY DEFINER AS $$
  SELECT coalesce((
    SELECT coalesce(g.score::text, '-') || '|' || coalesce(g.feedback, '-') || '|'
           || CASE WHEN g.released_at IS NULL THEN 'hidden' ELSE 'released' END || '|'
           || CASE WHEN g.submission_id IS NULL THEN 'no submission' ELSE 'submission' END || '|'
           || coalesce((SELECT i.name FROM rls_test.ids i WHERE i.id = g.graded_by), '?')
    FROM public.grades g WHERE g.assessment_id = rls_test.id(task) AND g.student_id = rls_test.id(who)), 'none')
$$;
CREATE FUNCTION rls_test.grade_count(task text) RETURNS text LANGUAGE sql SECURITY DEFINER AS $$
  SELECT count(*)::text FROM public.grades g WHERE g.assessment_id = rls_test.id(task)
$$;
-- What the current caller can read of an assessment's grades: "student=score,...".
CREATE FUNCTION rls_test.visible(task text) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(i.name || '=' || g.score, ',' ORDER BY i.name), '')
  FROM public.grades g JOIN rls_test.ids i ON i.id = g.student_id
  WHERE g.assessment_id = rls_test.id(task)
$$;
CREATE FUNCTION rls_test.save(task text, spec text, rel boolean DEFAULT false) RETURNS text LANGUAGE sql AS $$
  SELECT public.save_paper_marks(rls_test.id(task), rls_test.marks(spec), rel)::text
$$;
CREATE FUNCTION rls_test.task(n text, school text, course text, task_status text, task_type text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM rls_test.name_it(n, rls_test.put('assessments', jsonb_build_object(
    'tenant_id', rls_test.id(school), 'course_id', rls_test.id(course), 'title', 'Task ' || n,
    'type', task_type, 'max_score', CASE WHEN task_type = 'assignment' THEN NULL ELSE 20 END,
    'assessed_on', CASE WHEN task_type = 'assignment' THEN NULL ELSE current_date END,
    'status', task_status, 'created_by', rls_test.id(CASE school WHEN 'a' THEN 't1' ELSE 'bt1' END),
    'published_at', CASE WHEN task_status <> 'draft' THEN now() - interval '1 day' END)));
END $$;

GRANT USAGE ON SCHEMA rls_test TO service_role, authenticated, anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO service_role, authenticated, anon;
GRANT SELECT ON rls_test.ids TO service_role, authenticated, anon;

SELECT rls_test.is('save_paper_marks has the named RPC arguments used by the app',
  (SELECT string_agg(p.parameter_name || ' ' || p.data_type, ', ' ORDER BY p.ordinal_position)
   FROM information_schema.routines r
   JOIN information_schema.parameters p ON p.specific_schema = r.specific_schema AND p.specific_name = r.specific_name
   WHERE r.specific_schema = 'public' AND r.routine_name = 'save_paper_marks' AND p.parameter_mode = 'IN'),
  'p_assessment_id uuid, p_marks jsonb, p_release boolean');
SELECT rls_test.is('signed-out callers cannot run save_paper_marks',
  has_function_privilege('anon', 'public.save_paper_marks(uuid, jsonb, boolean)', 'EXECUTE')::text, 'false');
SELECT rls_test.is('signed-in users can run save_paper_marks',
  has_function_privilege('authenticated', 'public.save_paper_marks(uuid, jsonb, boolean)', 'EXECUTE')::text, 'true');

-- ---------------------------------------------------------------------------
-- Two schools
--   A: teachers t1 (teaches Class 1 Maths and Class 2 Art), t2 (teaches nothing), t3 (teaches Class 1 Maths,
--      removed from the school); students s1, s2, s3 (Class 1), s4 (Class 2), s5 (Class 1, withdrawn);
--      parent p1 (child s1)
--   B: teacher bt1, student bs1
-- Assessments, all max 20: Q (quiz, Class 1, published), DT (test, Class 1, draft), AS (assignment, Class 1),
--   AR (exam, Class 1, archived), QB (quiz, school B).
-- ---------------------------------------------------------------------------

INSERT INTO auth.users (id, email) VALUES
  ('f8800000-0a88-4a88-8a88-000000000001', 'pa88@test'),
  ('a8800000-0a88-4a88-8a88-000000000011', 't1-a88@test'),
  ('a8800000-0a88-4a88-8a88-000000000012', 't2-a88@test'),
  ('a8800000-0a88-4a88-8a88-000000000013', 't3-a88@test'),
  ('a8800000-0a88-4a88-8a88-000000000021', 's1-a88@test'),
  ('a8800000-0a88-4a88-8a88-000000000022', 's2-a88@test'),
  ('a8800000-0a88-4a88-8a88-000000000023', 's3-a88@test'),
  ('a8800000-0a88-4a88-8a88-000000000024', 's4-a88@test'),
  ('a8800000-0a88-4a88-8a88-000000000025', 's5-a88@test'),
  ('a8800000-0a88-4a88-8a88-000000000031', 'p1-a88@test'),
  ('b8800000-0a88-4a88-8a88-000000000011', 'bt1-b88@test'),
  ('b8800000-0a88-4a88-8a88-000000000021', 'bs1-b88@test');
INSERT INTO public.platform_admins (id, full_name, email, is_active)
VALUES ('f8800000-0a88-4a88-8a88-000000000001', 'PA', 'pa88@test', true);

SET LOCAL ROLE service_role;
SELECT public.provision_tenant('School A', 't88-a', 'Ama', 'ama@t88a.test', 'f8800000-0a88-4a88-8a88-000000000001');
SELECT public.provision_tenant('School B', 't88-b', 'Bo',  'bo@t88b.test',  'f8800000-0a88-4a88-8a88-000000000001');
RESET ROLE;

INSERT INTO rls_test.ids SELECT 'a', id FROM public.tenants WHERE subdomain = 't88-a';
INSERT INTO rls_test.ids SELECT 'b', id FROM public.tenants WHERE subdomain = 't88-b';
INSERT INTO rls_test.ids
SELECT split_part(split_part(u.email, '@', 1), '-', 1), u.id
FROM auth.users u WHERE u.id::text ~ '^[ab]8800000-0a88-4a88-8a88-';

INSERT INTO public.profiles (id, tenant_id, full_name, email)
SELECT u.id, CASE WHEN u.id::text LIKE 'a%' THEN rls_test.id('a') ELSE rls_test.id('b') END, u.email, u.email
FROM auth.users u WHERE u.id::text ~ '^[ab]8800000-0a88-4a88-8a88-'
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
SELECT rls_test.name_it('co1', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Maths C1', 'class_subject_id', rls_test.id('CS1'), 'term_id', rls_test.id('T1'))));
SELECT rls_test.name_it('co2', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Art C2',   'class_subject_id', rls_test.id('CS2'), 'term_id', rls_test.id('T1'))));
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('a'), 'teacher_id', rls_test.id(t), 'class_subject_id', rls_test.id(cs)))
FROM (VALUES ('t1', 'CS1'), ('t1', 'CS2'), ('t3', 'CS1')) v(t, cs);
SELECT rls_test.put('enrollments', jsonb_build_object('tenant_id', rls_test.id('a'), 'student_id', rls_test.id(s), 'class_id', rls_test.id(c), 'academic_year_id', rls_test.id('Y1'), 'status', st))
FROM (VALUES ('s1', 'C1', 'active'), ('s2', 'C1', 'active'), ('s3', 'C1', 'active'), ('s4', 'C2', 'active'), ('s5', 'C1', 'withdrawn')) v(s, c, st);
INSERT INTO public.parent_children (tenant_id, parent_id, student_id) VALUES (rls_test.id('a'), rls_test.id('p1'), rls_test.id('s1'));
UPDATE public.memberships SET status = 'removed' WHERE profile_id = rls_test.id('t3');

SELECT rls_test.name_it('cl_b', rls_test.put('classes',  jsonb_build_object('tenant_id', rls_test.id('b'), 'name', 'B class')));
SELECT rls_test.name_it('su_b', rls_test.put('subjects', jsonb_build_object('tenant_id', rls_test.id('b'), 'name', 'B subject')));
SELECT rls_test.name_it('cs_b', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('b'), 'class_id', rls_test.id('cl_b'), 'subject_id', rls_test.id('su_b'))));
SELECT rls_test.name_it('co_b', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('b'), 'class_subject_id', rls_test.id('cs_b'),
         'term_id', (SELECT id FROM public.terms WHERE tenant_id = rls_test.id('b') ORDER BY start_date, sequence LIMIT 1))));
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('b'), 'teacher_id', rls_test.id('bt1'), 'class_subject_id', rls_test.id('cs_b')));
SELECT rls_test.put('enrollments', jsonb_build_object('tenant_id', rls_test.id('b'), 'student_id', rls_test.id('bs1'), 'class_id', rls_test.id('cl_b'),
         'academic_year_id', (SELECT academic_year_id FROM public.terms WHERE tenant_id = rls_test.id('b') ORDER BY start_date, sequence LIMIT 1)));

SELECT rls_test.task('Q',  'a', 'co1', 'published', 'quiz');
SELECT rls_test.task('DT', 'a', 'co1', 'draft',     'test');
SELECT rls_test.task('AS', 'a', 'co1', 'published', 'assignment');
SELECT rls_test.task('AR', 'a', 'co1', 'archived',  'exam');
SELECT rls_test.task('QB', 'b', 'co_b', 'published', 'quiz');
\o

-- ---------------------------------------------------------------------------
-- US-088.2  Save marks for many students in one call
-- ---------------------------------------------------------------------------

SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.is('one call saves two marks and skips the empty row',
  rls_test.save('Q', 's1=15,s2=8:Good work,s3='), '{"saved": 2, "skipped": 1, "released": 0}');
SELECT rls_test.is('a saved mark is a grade with no submission, by the caller, not released',
  rls_test.grade('Q', 's1'), '15|-|hidden|no submission|t1');
SELECT rls_test.is('feedback is saved with the mark', rls_test.grade('Q', 's2'), '8|Good work|hidden|no submission|t1');
SELECT rls_test.is('the empty row made no grade', rls_test.grade('Q', 's3'), 'none');
SELECT rls_test.is('scores can be numbers as well as text',
  public.save_paper_marks(rls_test.id('Q'), jsonb_build_array(jsonb_build_object('student_id', rls_test.id('s3'), 'score', 12.5)), false)::text,
  '{"saved": 1, "skipped": 0, "released": 0}');
SELECT rls_test.is('a decimal score is kept', rls_test.grade('Q', 's3'), '12.5|-|hidden|no submission|t1');
SELECT rls_test.is('a feedback-only row is saved without a score',
  rls_test.save('DT', 's1=:Absent - sits it next week'), '{"saved": 1, "skipped": 0, "released": 0}');
SELECT rls_test.is('saving again updates the mark instead of adding one',
  rls_test.save('Q', 's1=16,s2=9:Better'), '{"saved": 2, "skipped": 0, "released": 0}');
SELECT rls_test.is('the updated mark', rls_test.grade('Q', 's1') || ' / ' || rls_test.grade('Q', 's2'),
  '16|-|hidden|no submission|t1 / 9|Better|hidden|no submission|t1');
SELECT rls_test.is('still one grade per student', rls_test.grade_count('Q'), '3');

-- ---------------------------------------------------------------------------
-- US-088.3  A mark above max_score is refused (and nothing in the call is saved)
-- ---------------------------------------------------------------------------

SELECT rls_test.refused('a mark above the maximum is refused', $$SELECT rls_test.save('Q', 's2=5,s1=21')$$, 'above_max');
SELECT rls_test.is('all or nothing: the other mark in that call was not saved', rls_test.grade('Q', 's2'), '9|Better|hidden|no submission|t1');
SELECT rls_test.is('a mark exactly at the maximum is allowed', rls_test.save('Q', 's1=20'), '{"saved": 1, "skipped": 0, "released": 0}');
SELECT rls_test.refused('writing a mark above the maximum straight to the table is refused too',
  format('UPDATE public.grades SET score = 25 WHERE assessment_id = %L AND student_id = %L', rls_test.id('Q'), rls_test.id('s1')),
  'above the maximum');
SELECT rls_test.refused('a negative mark is refused', $$SELECT rls_test.save('Q', 's1=-1')$$, 'invalid_score');
SELECT rls_test.refused('a mark that is not a number is refused', $$SELECT rls_test.save('Q', 's1=ten')$$, 'invalid_score');
SELECT rls_test.refused('NaN is refused', $$SELECT rls_test.save('Q', 's1=NaN')$$, 'invalid_score');
SELECT rls_test.refused('a score of the wrong JSON type is refused',
  format($f$SELECT public.save_paper_marks(%L, jsonb_build_array(jsonb_build_object('student_id', %L::uuid, 'score', true)), false)$f$,
         rls_test.id('Q'), rls_test.id('s1')), 'invalid_score');
SELECT rls_test.is('the mark is unchanged after the refusals', rls_test.grade('Q', 's1'), '20|-|hidden|no submission|t1');

-- ---------------------------------------------------------------------------
-- Release: students and parents see a mark only after it is released
-- ---------------------------------------------------------------------------

SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.is('before release, a student sees none of their marks', rls_test.visible('Q'), '');
SELECT rls_test.act('p1', 'a', '["parent"]') \gset
SELECT rls_test.is('before release, a parent sees none of their child''s marks', rls_test.visible('Q'), '');

SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.refused('releasing needs a score on every saved row', $$SELECT rls_test.save('Q', 's1=20,s2=:Only feedback', true)$$, 'score_required');
SELECT rls_test.is('so nothing was released', rls_test.grade('Q', 's1'), '20|-|hidden|no submission|t1');
SELECT rls_test.is('release the class: two marks released, the empty row skipped',
  rls_test.save('Q', 's1=18,s2=9:Better,s3=', true), '{"saved": 2, "skipped": 1, "released": 2}');
SELECT rls_test.is('a released mark', rls_test.grade('Q', 's1'), '18|-|released|no submission|t1');
SELECT rls_test.is('a row left out of the release stays hidden', rls_test.grade('Q', 's3'), '12.5|-|hidden|no submission|t1');

SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.is('after release, the student sees their own mark only', rls_test.visible('Q'), 's1=18');
SELECT rls_test.act('s3', 'a', '["student"]') \gset
SELECT rls_test.is('a student whose mark is not released sees nothing', rls_test.visible('Q'), '');
SELECT rls_test.act('p1', 'a', '["parent"]') \gset
SELECT rls_test.is('after release, the parent sees their child''s mark only', rls_test.visible('Q'), 's1=18');

-- Once released, a mark stays released and keeps its first release time.
RESET ROLE;
ALTER TABLE public.grades DISABLE TRIGGER USER;
UPDATE public.grades SET released_at = '2026-01-05 10:00+00' WHERE assessment_id = rls_test.id('Q') AND student_id = rls_test.id('s1');
ALTER TABLE public.grades ENABLE TRIGGER USER;
SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.is('saving without release keeps a released mark released',
  rls_test.save('Q', 's1=17'), '{"saved": 1, "skipped": 0, "released": 1}');
SELECT rls_test.is('and keeps its first release time',
  (SELECT released_at = '2026-01-05 10:00+00' FROM public.grades WHERE assessment_id = rls_test.id('Q') AND student_id = rls_test.id('s1'))::text, 'true');
SELECT rls_test.is('the correction is saved', rls_test.grade('Q', 's1'), '17|-|released|no submission|t1');

-- ---------------------------------------------------------------------------
-- US-088.1  Which assessments take paper marks
-- ---------------------------------------------------------------------------

SELECT rls_test.is('marks can be saved on a draft test', rls_test.save('DT', 's2=7'), '{"saved": 1, "skipped": 0, "released": 0}');
SELECT rls_test.refused('but not released until it is published', $$SELECT rls_test.save('DT', 's2=7', true)$$, 'not_published');
SELECT rls_test.refused('an assignment is graded from its submissions, not here', $$SELECT rls_test.save('AS', 's1=5')$$, 'not_paper');
SELECT rls_test.refused('an archived exam takes no new marks', $$SELECT rls_test.save('AR', 's1=5')$$, 'archived');
SELECT rls_test.is('no grades on the assignment or the archived exam', rls_test.grade_count('AS') || ',' || rls_test.grade_count('AR'), '0,0');

-- ---------------------------------------------------------------------------
-- Which students: only those actively enrolled in the assessment's class
-- ---------------------------------------------------------------------------

SELECT rls_test.refused('a student of another class is refused', $$SELECT rls_test.save('Q', 's2=5,s4=5')$$, 'not_enrolled');
SELECT rls_test.refused('a withdrawn student is refused', $$SELECT rls_test.save('Q', 's5=5')$$, 'not_enrolled');
SELECT rls_test.refused('a student of another school is refused', $$SELECT rls_test.save('Q', 'bs1=5')$$, 'not_enrolled');
SELECT rls_test.refused('a teacher''s id is refused', $$SELECT rls_test.save('Q', 't2=5')$$, 'not_enrolled');
SELECT rls_test.is('nothing was saved by the refused calls', rls_test.grade('Q', 's2') || ' / ' || rls_test.grade_count('Q'),
  '9|Better|released|no submission|t1 / 3');

-- ---------------------------------------------------------------------------
-- Input checks
-- ---------------------------------------------------------------------------

SELECT rls_test.refused('an empty list is refused', $$SELECT rls_test.save('Q', '')$$, 'invalid_input');
SELECT rls_test.refused('a list of only empty rows is refused', $$SELECT rls_test.save('Q', 's1=,s2=')$$, 'enter at least one score');
SELECT rls_test.refused('the same student twice is refused', $$SELECT rls_test.save('Q', 's2=5,s2=6')$$, 'listed more than once');
SELECT rls_test.refused('a row with no student is refused',
  format($f$SELECT public.save_paper_marks(%L, '[{"score": 5}]'::jsonb, false)$f$, rls_test.id('Q')), 'invalid_input');
SELECT rls_test.refused('marks that are not a list are refused',
  format($f$SELECT public.save_paper_marks(%L, '{"score": 5}'::jsonb, false)$f$, rls_test.id('Q')), 'invalid_input');
SELECT rls_test.refused('more than 300 rows are refused',
  format($f$SELECT public.save_paper_marks(%L, (SELECT jsonb_agg(jsonb_build_object('student_id', gen_random_uuid(), 'score', 1)) FROM generate_series(1, 301)), false)$f$,
         rls_test.id('Q')), 'between 1 and 300');
SELECT rls_test.refused('feedback over 2000 characters is refused',
  format($f$SELECT public.save_paper_marks(%L, jsonb_build_array(jsonb_build_object('student_id', %L::uuid, 'score', 5, 'feedback', repeat('x', 2001))), false)$f$,
         rls_test.id('Q'), rls_test.id('s2')), '2000 characters');
SELECT rls_test.refused('a made-up assessment is refused',
  format($f$SELECT public.save_paper_marks(gen_random_uuid(), %L::jsonb, false)$f$, rls_test.marks('s1=5')), 'assessment_not_found');

-- ---------------------------------------------------------------------------
-- Who may call: an active teacher of the school who teaches the assessment
-- ---------------------------------------------------------------------------

SELECT rls_test.act('t2', 'a', '["teacher"]') \gset
SELECT rls_test.refused('a teacher who does not teach the class is refused', $$SELECT rls_test.save('Q', 's1=1')$$, 'assessment_not_found');
SELECT rls_test.act('t3', 'a', '["teacher"]') \gset
SELECT rls_test.refused('a teacher removed from the school is refused', $$SELECT rls_test.save('Q', 's1=1')$$, 'not_teacher');
SELECT rls_test.act('bt1', 'b', '["teacher"]') \gset
SELECT rls_test.refused('a teacher of another school is refused', $$SELECT rls_test.save('Q', 's1=1')$$, 'assessment_not_found');
SELECT rls_test.act('t1', 'b', '["teacher"]') \gset
SELECT rls_test.refused('a token for another school is refused', $$SELECT rls_test.save('Q', 's1=1')$$, 'not_teacher');
SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.refused('a student cannot record marks', $$SELECT rls_test.save('Q', 's1=20')$$, 'not_teacher');
SELECT rls_test.is('a student cannot write their own mark to the table either',
  rls_test.write(format('UPDATE public.grades SET score = 20 WHERE assessment_id = %L', rls_test.id('Q'))), '0');
SELECT rls_test.act('p1', 'a', '["parent"]') \gset
SELECT rls_test.refused('a parent cannot record marks', $$SELECT rls_test.save('Q', 's1=20')$$, 'not_teacher');
SELECT rls_test.anon_caller() \gset
SELECT rls_test.refused('a signed-out caller cannot record marks',
  format($f$SELECT public.save_paper_marks(%L, '[]'::jsonb, false)$f$, rls_test.id('Q')), 'permission denied');

SELECT rls_test.owner() \gset
SELECT rls_test.is('after every refusal, the marks are as the teacher left them',
  rls_test.grade('Q', 's1') || ' / ' || rls_test.grade('Q', 's2') || ' / ' || rls_test.grade('Q', 's3'),
  '17|-|released|no submission|t1 / 9|Better|released|no submission|t1 / 12.5|-|hidden|no submission|t1');

DO $$ BEGIN RAISE NOTICE 'All 0057 paper marks tests passed'; END $$;
ROLLBACK;
