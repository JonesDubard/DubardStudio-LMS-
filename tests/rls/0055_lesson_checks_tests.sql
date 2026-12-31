-- Tests for 0055: Lesson Checks. Practice only; grades tables stay untouched.
-- Run on a database with 0001-0055 applied; everything is rolled back at the end.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f tests/rls/0055_lesson_checks_tests.sql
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
CREATE TABLE rls_test.ids (name text PRIMARY KEY, id uuid NOT NULL);
CREATE FUNCTION rls_test.id(n text) RETURNS uuid LANGUAGE sql AS $$ SELECT id FROM rls_test.ids WHERE name = n $$;
CREATE FUNCTION rls_test.name_it(n text, i uuid) RETURNS uuid LANGUAGE sql AS $$
  INSERT INTO rls_test.ids VALUES (n, i) RETURNING id
$$;
GRANT USAGE ON SCHEMA rls_test TO service_role, authenticated, anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO service_role, authenticated, anon;
GRANT SELECT ON rls_test.ids TO service_role, authenticated, anon;

INSERT INTO auth.users (id, email) VALUES
  ('f5500000-0a55-4a55-8a55-000000000001', 'pa55@test'),
  ('a5500000-0a55-4a55-8a55-000000000011', 't1-a55@test'),
  ('a5500000-0a55-4a55-8a55-000000000012', 't2-a55@test'),
  ('a5500000-0a55-4a55-8a55-000000000021', 's1-a55@test'),
  ('a5500000-0a55-4a55-8a55-000000000022', 's2-a55@test'),
  ('a5500000-0a55-4a55-8a55-000000000031', 'p1-a55@test'),
  ('a5500000-0a55-4a55-8a55-000000000032', 'p2-a55@test'),
  ('b5500000-0a55-4a55-8a55-000000000011', 'bt1-b55@test'),
  ('b5500000-0a55-4a55-8a55-000000000021', 'bs1-b55@test');
INSERT INTO public.platform_admins (id, full_name, email, is_active)
VALUES ('f5500000-0a55-4a55-8a55-000000000001', 'PA', 'pa55@test', true);

SET LOCAL ROLE service_role;
SELECT public.provision_tenant('Check School A', 't55-a', 'Ama', 'ama@t55a.test', 'f5500000-0a55-4a55-8a55-000000000001');
SELECT public.provision_tenant('Check School B', 't55-b', 'Bo', 'bo@t55b.test', 'f5500000-0a55-4a55-8a55-000000000001');
RESET ROLE;

INSERT INTO rls_test.ids SELECT 'a', id FROM public.tenants WHERE subdomain = 't55-a';
INSERT INTO rls_test.ids SELECT 'b', id FROM public.tenants WHERE subdomain = 't55-b';
INSERT INTO rls_test.ids
SELECT split_part(split_part(u.email, '@', 1), '-', 1), u.id
FROM auth.users u WHERE u.id::text ~ '^[ab]5500000-0a55-4a55-8a55-';
INSERT INTO rls_test.ids
SELECT 'admin_a', m.profile_id
FROM public.memberships m
WHERE m.tenant_id = rls_test.id('a') AND m.role = 'school_admin';

INSERT INTO public.profiles (id, tenant_id, full_name, email, login_handle)
SELECT u.id,
       CASE WHEN u.id::text LIKE 'a%' THEN rls_test.id('a') ELSE rls_test.id('b') END,
       u.email, u.email,
       CASE split_part(split_part(u.email, '@', 1), '-', 1)
         WHEN 's1' THEN 't55-a-s-1' WHEN 's2' THEN 't55-a-s-2' WHEN 'bs1' THEN 't55-b-s-1' END
FROM auth.users u WHERE u.id::text ~ '^[ab]5500000-0a55-4a55-8a55-'
ON CONFLICT (id) DO UPDATE SET login_handle = EXCLUDED.login_handle, tenant_id = EXCLUDED.tenant_id;

INSERT INTO public.memberships (tenant_id, profile_id, role, status)
SELECT CASE WHEN i.name LIKE 'b%' THEN rls_test.id('b') ELSE rls_test.id('a') END, i.id,
       (CASE substr(regexp_replace(i.name, '^b', ''), 1, 1)
          WHEN 't' THEN 'teacher' WHEN 's' THEN 'student' ELSE 'parent' END)::public.user_role,
       'active'
FROM rls_test.ids i WHERE i.name ~ '^b?[tsp][0-9]$';

INSERT INTO public.classes (id, tenant_id, name) VALUES
  ('a5500000-0a55-4a55-8a55-000000000101', rls_test.id('a'), 'Class 1'),
  ('b5500000-0a55-4a55-8a55-000000000101', rls_test.id('b'), 'B class');
INSERT INTO public.subjects (id, tenant_id, name) VALUES
  ('a5500000-0a55-4a55-8a55-000000000201', rls_test.id('a'), 'Maths'),
  ('b5500000-0a55-4a55-8a55-000000000201', rls_test.id('b'), 'B subject');
INSERT INTO public.class_subjects (id, tenant_id, class_id, subject_id) VALUES
  ('a5500000-0a55-4a55-8a55-000000000301', rls_test.id('a'),
   'a5500000-0a55-4a55-8a55-000000000101', 'a5500000-0a55-4a55-8a55-000000000201'),
  ('b5500000-0a55-4a55-8a55-000000000301', rls_test.id('b'),
   'b5500000-0a55-4a55-8a55-000000000101', 'b5500000-0a55-4a55-8a55-000000000201');

SELECT rls_test.name_it('C1', 'a5500000-0a55-4a55-8a55-000000000101');
SELECT rls_test.name_it('CS1', 'a5500000-0a55-4a55-8a55-000000000301');
SELECT rls_test.name_it('T1', (SELECT id FROM public.terms WHERE tenant_id = rls_test.id('a') ORDER BY start_date LIMIT 1));
SELECT rls_test.name_it('Y1', (SELECT academic_year_id FROM public.terms WHERE id = rls_test.id('T1')));
SELECT rls_test.name_it('TB', (SELECT id FROM public.terms WHERE tenant_id = rls_test.id('b') ORDER BY start_date LIMIT 1));
SELECT rls_test.name_it('YB', (SELECT academic_year_id FROM public.terms WHERE id = rls_test.id('TB')));

INSERT INTO public.courses (id, tenant_id, name, class_subject_id, term_id) VALUES
  ('a5500000-0a55-4a55-8a55-000000000401', rls_test.id('a'), 'Maths C1', rls_test.id('CS1'), rls_test.id('T1')),
  ('b5500000-0a55-4a55-8a55-000000000401', rls_test.id('b'), 'B course',
   'b5500000-0a55-4a55-8a55-000000000301', rls_test.id('TB'));
SELECT rls_test.name_it('co1', 'a5500000-0a55-4a55-8a55-000000000401');
SELECT rls_test.name_it('co_b', 'b5500000-0a55-4a55-8a55-000000000401');

INSERT INTO public.teacher_assignments (tenant_id, teacher_id, class_subject_id) VALUES
  (rls_test.id('a'), rls_test.id('t1'), rls_test.id('CS1')),
  (rls_test.id('b'), rls_test.id('bt1'), 'b5500000-0a55-4a55-8a55-000000000301');
INSERT INTO public.enrollments (tenant_id, student_id, class_id, academic_year_id, status) VALUES
  (rls_test.id('a'), rls_test.id('s1'), rls_test.id('C1'), rls_test.id('Y1'), 'active'),
  (rls_test.id('a'), rls_test.id('s2'), rls_test.id('C1'), rls_test.id('Y1'), 'active'),
  (rls_test.id('b'), rls_test.id('bs1'), 'b5500000-0a55-4a55-8a55-000000000101', rls_test.id('YB'), 'active');
INSERT INTO public.parent_children (tenant_id, parent_id, student_id) VALUES
  (rls_test.id('a'), rls_test.id('p1'), rls_test.id('s1'));

INSERT INTO public.lessons (id, tenant_id, course_id, title, status, published_at, created_by, learning_objective, key_summary) VALUES
  ('a5500000-0a55-4a55-8a55-000000000501', rls_test.id('a'), rls_test.id('co1'), 'Checked lesson', 'published', now(), rls_test.id('t1'), 'Add fractions', 'Use the same denominator'),
  ('a5500000-0a55-4a55-8a55-000000000502', rls_test.id('a'), rls_test.id('co1'), 'Plain lesson', 'published', now(), rls_test.id('t1'), NULL, NULL),
  ('a5500000-0a55-4a55-8a55-000000000503', rls_test.id('a'), rls_test.id('co1'), 'Empty check lesson', 'published', now(), rls_test.id('t1'), NULL, NULL),
  ('a5500000-0a55-4a55-8a55-000000000504', rls_test.id('a'), rls_test.id('co1'), 'Cascade lesson', 'published', now(), rls_test.id('t1'), NULL, NULL),
  ('b5500000-0a55-4a55-8a55-000000000501', rls_test.id('b'), rls_test.id('co_b'), 'B lesson', 'published', now(), rls_test.id('bt1'), NULL, NULL);
SELECT rls_test.name_it('L1', 'a5500000-0a55-4a55-8a55-000000000501');
SELECT rls_test.name_it('Lplain', 'a5500000-0a55-4a55-8a55-000000000502');
SELECT rls_test.name_it('Lempty', 'a5500000-0a55-4a55-8a55-000000000503');
SELECT rls_test.name_it('Lcascade', 'a5500000-0a55-4a55-8a55-000000000504');
SELECT rls_test.name_it('LB', 'b5500000-0a55-4a55-8a55-000000000501');

INSERT INTO public.lesson_checks (id, tenant_id, lesson_id, created_by) VALUES
  ('a5500000-0a55-4a55-8a55-000000000601', rls_test.id('a'), rls_test.id('L1'), rls_test.id('t1')),
  ('a5500000-0a55-4a55-8a55-000000000602', rls_test.id('a'), rls_test.id('Lempty'), rls_test.id('t1')),
  ('a5500000-0a55-4a55-8a55-000000000603', rls_test.id('a'), rls_test.id('Lcascade'), rls_test.id('t1')),
  ('b5500000-0a55-4a55-8a55-000000000601', rls_test.id('b'), rls_test.id('LB'), rls_test.id('bt1'));
SELECT rls_test.name_it('CK1', 'a5500000-0a55-4a55-8a55-000000000601');
SELECT rls_test.name_it('CKempty', 'a5500000-0a55-4a55-8a55-000000000602');
SELECT rls_test.name_it('CKcascade', 'a5500000-0a55-4a55-8a55-000000000603');
SELECT rls_test.name_it('CKB', 'b5500000-0a55-4a55-8a55-000000000601');

INSERT INTO public.lesson_check_questions (id, tenant_id, check_id, position, prompt, question_type, options, correct_option_index, accepted_answers) VALUES
  ('a5500000-0a55-4a55-8a55-000000000701', rls_test.id('a'), rls_test.id('CK1'), 1, 'Q1', 'mcq', '["A","B"]', 1, NULL),
  ('a5500000-0a55-4a55-8a55-000000000702', rls_test.id('a'), rls_test.id('CK1'), 2, 'Q2', 'mcq', '["A","B"]', 0, NULL),
  ('a5500000-0a55-4a55-8a55-000000000703', rls_test.id('a'), rls_test.id('CK1'), 3, 'Q3', 'mcq', '["A","B"]', 0, NULL),
  ('a5500000-0a55-4a55-8a55-000000000704', rls_test.id('a'), rls_test.id('CK1'), 4, 'Q4', 'short_text', NULL, NULL, ARRAY['Hello, World!']),
  ('a5500000-0a55-4a55-8a55-000000000705', rls_test.id('a'), rls_test.id('CK1'), 5, 'Q5', 'mcq', '["A","B"]', 0, NULL),
  ('a5500000-0a55-4a55-8a55-000000000706', rls_test.id('a'), rls_test.id('CKcascade'), 1, 'Cascade', 'mcq', '["A","B"]', 0, NULL),
  ('b5500000-0a55-4a55-8a55-000000000701', rls_test.id('b'), rls_test.id('CKB'), 1, 'B Q', 'mcq', '["A","B"]', 0, NULL);

CREATE TABLE rls_test.before_counts AS
SELECT (SELECT count(*) FROM public.grades) AS grades,
       (SELECT count(*) FROM public.assessments) AS assessments,
       (SELECT count(*) FROM public.submissions) AS submissions;
GRANT SELECT ON rls_test.before_counts TO service_role, authenticated, anon;

-- Constraints
SELECT rls_test.refused('a sixth question is refused',
  $q$INSERT INTO public.lesson_check_questions (tenant_id, check_id, position, prompt, question_type, options, correct_option_index)
     VALUES ((SELECT tenant_id FROM public.lesson_checks WHERE id = 'a5500000-0a55-4a55-8a55-000000000601'),
             'a5500000-0a55-4a55-8a55-000000000601', 5, 'Again', 'mcq', '["A","B"]', 0)$q$,
  'lesson_check_max_questions');
SELECT rls_test.refused('an mcq with one option is refused',
  $q$INSERT INTO public.lesson_check_questions (tenant_id, check_id, position, prompt, question_type, options, correct_option_index)
     VALUES ((SELECT rls_test.id('a')), (SELECT rls_test.id('CKempty')), 1, 'Bad', 'mcq', '["A"]', 0)$q$,
  'lesson_check_questions_shape');
SELECT rls_test.refused('short text without accepted answers is refused',
  $q$INSERT INTO public.lesson_check_questions (tenant_id, check_id, position, prompt, question_type, accepted_answers)
     VALUES ((SELECT rls_test.id('a')), (SELECT rls_test.id('CKempty')), 1, 'Bad', 'short_text', ARRAY[]::text[])$q$,
  'lesson_check_questions_shape');

-- Direct access
SELECT rls_test.act('s1', 'a', '["student"]');
SELECT rls_test.is('a student cannot read lesson check questions',
  (SELECT count(*)::text FROM public.lesson_check_questions), '0');
SELECT rls_test.refused('a student cannot insert a lesson check question',
  $q$INSERT INTO public.lesson_check_questions (tenant_id, check_id, position, prompt, question_type, options, correct_option_index)
     VALUES (public.jwt_tenant_id(), 'a5500000-0a55-4a55-8a55-000000000602', 1, 'X', 'mcq', '["A","B"]', 0)$q$,
  'row-level security');
SELECT rls_test.act('p1', 'a', '["parent"]');
SELECT rls_test.is('a parent cannot read lesson check questions',
  (SELECT count(*)::text FROM public.lesson_check_questions), '0');
SELECT rls_test.owner();

-- Student read before any attempt hides answers
SELECT rls_test.act('s1', 'a', '["student"]');
SELECT rls_test.is('the student check payload has no answer key before an attempt',
  (public.get_student_lesson_check(rls_test.id('L1')) -> 'questions' -> 0 ? 'correct_option_index')::text, 'false');
SELECT rls_test.is('an empty check is treated as no check',
  (public.get_student_lesson_check(rls_test.id('Lempty')) ->> 'has_check'), 'false');
SELECT rls_test.refused('a student cannot open another school lesson check',
  $q$SELECT public.get_student_lesson_check('b5500000-0a55-4a55-8a55-000000000501')$q$,
  'not_found');

-- Attempt 1: 2 of 5 = 40, needs_support, no reveal
SELECT rls_test.act('s1', 'a', '["student"]');
INSERT INTO public.lesson_views (tenant_id, student_id, lesson_id)
VALUES (rls_test.id('a'), rls_test.id('s1'), rls_test.id('L1'));
SELECT rls_test.act('t1', 'a', '["teacher"]');
SELECT rls_test.is('viewed with no attempt is in_progress, not needs_support',
  (SELECT s ->> 'status'
   FROM jsonb_array_elements(public.teacher_lesson_check_progress(rls_test.id('L1')) -> 'students') s
   WHERE s ->> 'student_id' = rls_test.id('s1')::text),
  'in_progress');
SELECT rls_test.act('s1', 'a', '["student"]');

SELECT rls_test.is('attempt 1 scores 40 and does not reveal answers',
  (public.submit_lesson_check_attempt(rls_test.id('L1'), jsonb_build_array(
     jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000701', 'option_index', 1),
     jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000702', 'option_index', 0),
     jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000703', 'option_index', 1),
     jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000704', 'text', 'nope'),
     jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000705', 'option_index', 1)
   )) ->> 'score_percent')
  || '/' ||
  coalesce(public.get_student_lesson_check(rls_test.id('L1')) ->> 'reveal', ''),
  '40.00/');
SELECT rls_test.is('after attempt 1 the student payload still hides the answer key',
  (public.get_student_lesson_check(rls_test.id('L1')) -> 'questions' -> 0 ? 'accepted_answers')::text, 'false');
SELECT rls_test.act('t1', 'a', '["teacher"]');
SELECT rls_test.is('a best score of 40 is needs_support',
  (SELECT (s ->> 'status') || ':' || (s ->> 'best_score_percent')
   FROM jsonb_array_elements(public.teacher_lesson_check_progress(rls_test.id('L1')) -> 'students') s
   WHERE s ->> 'student_id' = rls_test.id('s1')::text),
  'needs_support:40.00');
SELECT rls_test.act('s1', 'a', '["student"]');

SELECT rls_test.refused('a missing answer does not consume an attempt',
  $q$SELECT public.submit_lesson_check_attempt('a5500000-0a55-4a55-8a55-000000000501', '[]'::jsonb)$q$,
  'invalid_answers');
SELECT rls_test.owner();
SELECT rls_test.is('the failed submit left one attempt',
  (SELECT count(*)::text FROM public.lesson_check_attempts WHERE student_id = rls_test.id('s1')), '1');

SELECT rls_test.act('t1', 'a', '["teacher"]');
SELECT rls_test.refused('questions lock after the first attempt',
  $q$UPDATE public.lesson_check_questions SET prompt = 'Changed' WHERE id = 'a5500000-0a55-4a55-8a55-000000000701'$q$,
  'lesson_check_locked');

SELECT rls_test.act('s1', 'a', '["student"]');
SELECT rls_test.is('attempt 2 normalizes the short answer and scores 60',
  (public.submit_lesson_check_attempt(rls_test.id('L1'), jsonb_build_array(
     jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000701', 'option_index', 1),
     jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000702', 'option_index', 0),
     jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000703', 'option_index', 1),
     jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000704', 'text', '  HELLO   WORLD  '),
     jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000705', 'option_index', 1)
   )) ->> 'score_percent'),
  '60.00');
SELECT rls_test.is('attempt 2 reveals the correct option and the accepted answer',
  (public.get_student_lesson_check(rls_test.id('L1')) -> 'reveal' -> 0 ->> 'correct_option_index')
  || '/' ||
  (public.get_student_lesson_check(rls_test.id('L1')) -> 'reveal' -> 3 -> 'accepted_answers' ->> 0),
  '1/Hello, World!');
SELECT rls_test.is('best score is the higher of the two attempts',
  (public.get_student_lesson_check(rls_test.id('L1')) ->> 'best_score_percent'), '60.00');
SELECT rls_test.refused('a third attempt is refused',
  $q$SELECT public.submit_lesson_check_attempt('a5500000-0a55-4a55-8a55-000000000501', jsonb_build_array(
     jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000701', 'option_index', 1),
     jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000702', 'option_index', 0),
     jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000703', 'option_index', 0),
     jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000704', 'text', 'Hello World'),
     jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000705', 'option_index', 0)
   ))$q$,
  'no_attempts_remaining');
SELECT rls_test.owner();
SELECT rls_test.is('the refused third attempt did not add a row',
  (SELECT count(*)::text FROM public.lesson_check_attempts WHERE student_id = rls_test.id('s1')), '2');

-- Tie keeps the earliest attempt. s2 scores 60 twice.
SELECT rls_test.act('s2', 'a', '["student"]');
INSERT INTO public.lesson_views (tenant_id, student_id, lesson_id)
VALUES (rls_test.id('a'), rls_test.id('s2'), rls_test.id('L1'));
SELECT public.submit_lesson_check_attempt(rls_test.id('L1'), jsonb_build_array(
  jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000701', 'option_index', 1),
  jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000702', 'option_index', 0),
  jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000703', 'option_index', 0),
  jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000704', 'text', 'wrong'),
  jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000705', 'option_index', 1)
));
SELECT public.submit_lesson_check_attempt(rls_test.id('L1'), jsonb_build_array(
  jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000701', 'option_index', 1),
  jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000702', 'option_index', 0),
  jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000703', 'option_index', 0),
  jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000704', 'text', 'wrong again'),
  jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000705', 'option_index', 1)
));
SELECT rls_test.owner();
SELECT rls_test.is('a tied best score keeps the earliest attempt',
  (SELECT attempt_number::text FROM public.lesson_check_best(rls_test.id('CK1'), rls_test.id('s2'))), '1');

-- Statuses
SELECT rls_test.act('t1', 'a', '["teacher"]');
SELECT rls_test.is('s1 is completed at 60 and s2 is completed at 60',
  (SELECT string_agg((s ->> 'login_handle') || ':' || (s ->> 'status') || ':' || (s ->> 'best_score_percent'), ',' ORDER BY s ->> 'login_handle')
   FROM jsonb_array_elements(public.teacher_lesson_check_progress(rls_test.id('L1')) -> 'students') s),
  't55-a-s-1:completed:60.00,t55-a-s-2:completed:60.00');

SELECT rls_test.owner();
SELECT rls_test.act('s2', 'a', '["student"]');
INSERT INTO public.lesson_views (tenant_id, student_id, lesson_id)
VALUES (rls_test.id('a'), rls_test.id('s2'), rls_test.id('Lplain'));
SELECT rls_test.act('t1', 'a', '["teacher"]');
SELECT rls_test.is('a lesson with no check is not_started until viewed, then completed',
  (SELECT string_agg((s ->> 'login_handle') || ':' || (s ->> 'status'), ',' ORDER BY s ->> 'login_handle')
   FROM jsonb_array_elements(public.teacher_lesson_check_progress(rls_test.id('Lplain')) -> 'students') s),
  't55-a-s-1:not_started,t55-a-s-2:completed');

-- Parent and admin
SELECT rls_test.act('p1', 'a', '["parent"]');
SELECT rls_test.is('a parent sees the linked child objective and completed status',
  (SELECT (l ->> 'learning_objective') || ':' || (l ->> 'status')
   FROM jsonb_array_elements(public.parent_child_progress(rls_test.id('s1')) -> 'lessons') l
   WHERE l ->> 'lesson_id' = rls_test.id('L1')::text),
  'Add fractions:completed');
SELECT rls_test.refused('a parent cannot read an unlinked child',
  $q$SELECT public.parent_child_progress('a5500000-0a55-4a55-8a55-000000000022')$q$,
  'not_found');
SELECT rls_test.act('p2', 'a', '["parent"]');
SELECT rls_test.refused('a parent with no link cannot read s1',
  $q$SELECT public.parent_child_progress('a5500000-0a55-4a55-8a55-000000000021')$q$,
  'not_found');

SELECT rls_test.act('admin_a', 'a', '["school_admin"]');
SELECT rls_test.is('a school admin can read attempts in their school',
  (SELECT count(*)::text FROM public.lesson_check_attempts), '4');
SELECT rls_test.act('bs1', 'b', '["student"]');
SELECT rls_test.is('a student in the other school sees no attempts from school A',
  (SELECT count(*)::text FROM public.lesson_check_attempts), '0');
SELECT rls_test.refused('the other school student cannot submit school A check',
  $q$SELECT public.submit_lesson_check_attempt('a5500000-0a55-4a55-8a55-000000000501', '[]'::jsonb)$q$,
  'not_found');

-- Cascade
SELECT rls_test.owner();
SELECT rls_test.act('s1', 'a', '["student"]');
INSERT INTO public.lesson_views (tenant_id, student_id, lesson_id)
VALUES (rls_test.id('a'), rls_test.id('s1'), rls_test.id('Lcascade'));
SELECT public.submit_lesson_check_attempt(rls_test.id('Lcascade'), jsonb_build_array(
  jsonb_build_object('question_id', 'a5500000-0a55-4a55-8a55-000000000706', 'option_index', 0)
));
SELECT rls_test.owner();
DELETE FROM public.lessons WHERE id = rls_test.id('Lcascade');
SELECT rls_test.is('deleting the lesson removes its check, questions, and attempts',
  (SELECT count(*)::text FROM public.lesson_checks WHERE id = rls_test.id('CKcascade'))
  || '/' ||
  (SELECT count(*)::text FROM public.lesson_check_questions WHERE check_id = rls_test.id('CKcascade'))
  || '/' ||
  (SELECT count(*)::text FROM public.lesson_check_attempts WHERE check_id = rls_test.id('CKcascade')),
  '0/0/0');

SELECT rls_test.act('t1', 'a', '["teacher"]');
DELETE FROM public.lesson_checks WHERE lesson_id = rls_test.id('L1');
SELECT rls_test.owner();
SELECT rls_test.is('deleting a started check removes its questions and attempts',
  (SELECT count(*)::text FROM public.lesson_checks WHERE lesson_id = rls_test.id('L1'))
  || '/' ||
  (SELECT count(*)::text FROM public.lesson_check_questions WHERE check_id = 'a5500000-0a55-4a55-8a55-000000000601')
  || '/' ||
  (SELECT count(*)::text FROM public.lesson_check_attempts WHERE check_id = 'a5500000-0a55-4a55-8a55-000000000601'),
  '0/0/0');

SELECT rls_test.is('check attempts did not write grades, assessments, or submissions',
  (SELECT count(*)::text FROM public.grades) || '/' || (SELECT count(*)::text FROM public.assessments) || '/' || (SELECT count(*)::text FROM public.submissions),
  (SELECT grades::text || '/' || assessments::text || '/' || submissions::text FROM rls_test.before_counts));

\echo 'All 0055 tests passed. Rolling back.'
ROLLBACK;
