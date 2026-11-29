-- Tests for 0020 (US-010.6): school setup steps, skips, onboarding_status, and who may change what.
-- Run on a database with 0001-0020 applied; rolled back at the end.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f tests/rls/0020_school_setup_tests.sql
-- Each check prints "ok - ..."; the first failure stops the script with "FAIL - ...".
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

-- The four states of a report in step order: branding|academic_setup|first_teacher_invited|first_lesson_published
CREATE FUNCTION rls_test.st(report jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(s ->> 'state', '|' ORDER BY ord) FROM jsonb_array_elements(report -> 'steps') WITH ORDINALITY AS e(s, ord)
$$;
-- The same, straight from the data.
CREATE FUNCTION rls_test.now_st(t uuid) RETURNS text LANGUAGE sql AS $$ SELECT rls_test.st(public.school_setup_report(t)) $$;
-- What the list (US-009) would show.
CREATE FUNCTION rls_test.listed(t uuid) RETURNS text LANGUAGE sql AS $$ SELECT onboarding_status::text FROM public.tenants WHERE id = t $$;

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

-- A class, subject, class-subject link and course for a school (the lesson needs a course).
-- The class counts for the "academic setup" step, so call it only when that is wanted.
CREATE FUNCTION rls_test.make_course(t uuid) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE cl uuid; su uuid; cs uuid; co uuid;
BEGIN
  cl := rls_test.put('classes', jsonb_build_object('tenant_id', t));
  su := rls_test.put('subjects', jsonb_build_object('tenant_id', t));
  cs := rls_test.put('class_subjects', jsonb_build_object('tenant_id', t, 'class_id', cl, 'subject_id', su));
  co := rls_test.put('courses', jsonb_build_object('tenant_id', t, 'class_subject_id', cs,
          'term_id', (SELECT id FROM public.terms WHERE tenant_id = t ORDER BY sequence LIMIT 1)));
  RETURN co;
END $$;

CREATE FUNCTION rls_test.make_lesson(t uuid, course uuid, lesson_status text, creator uuid) RETURNS uuid LANGUAGE sql AS $$
  SELECT rls_test.put('lessons', jsonb_build_object('tenant_id', t, 'course_id', course, 'status', lesson_status,
                                                    'created_by', creator, 'published_at', CASE WHEN lesson_status = 'published' THEN now() END))
$$;

CREATE FUNCTION rls_test.invite(t uuid, r text, sent boolean, st text DEFAULT 'pending') RETURNS uuid LANGUAGE sql AS $$
  SELECT rls_test.put('invitations', jsonb_build_object('tenant_id', t, 'email', md5(random()::text) || '@example.test',
    'role', r, 'status', st, 'token_hash', md5(random()::text), 'sent_at', CASE WHEN sent THEN now() END))
$$;

GRANT USAGE ON SCHEMA rls_test TO service_role, authenticated, anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO service_role, authenticated, anon;
GRANT SELECT ON rls_test.ids TO service_role, authenticated, anon;

-- ---------------------------------------------------------------------------
-- People and two new schools, created the way the platform creates them
-- ---------------------------------------------------------------------------

INSERT INTO auth.users (id, email) VALUES
  ('f2020000-0a20-4a20-8a20-000000000001', 'pa20@test'),
  ('a2020000-0a20-4a20-8a20-000000000001', 'admin-a@test'),
  ('a2020000-0a20-4a20-8a20-000000000002', 'teacher-a@test'),
  ('b2020000-0a20-4a20-8a20-000000000001', 'admin-b@test'),
  ('b2020000-0a20-4a20-8a20-000000000002', 'teacher-b@test'),
  ('a2020000-0a20-4a20-8a20-000000000003', 'gone-a@test');
INSERT INTO public.platform_admins (id, full_name, email, is_active)
VALUES ('f2020000-0a20-4a20-8a20-000000000001', 'PA', 'pa20@test', true);

SET LOCAL ROLE service_role;
SELECT public.provision_tenant('School A', 't20-a', 'Ama', 'ama@t20a.test', 'f2020000-0a20-4a20-8a20-000000000001');
SELECT public.provision_tenant('School B', 't20-b', 'Bo',  'bo@t20b.test',  'f2020000-0a20-4a20-8a20-000000000001');
RESET ROLE;

INSERT INTO rls_test.ids SELECT 'a', id FROM public.tenants WHERE subdomain = 't20-a';
INSERT INTO rls_test.ids SELECT 'b', id FROM public.tenants WHERE subdomain = 't20-b';

INSERT INTO public.profiles (id, tenant_id, full_name, email)
SELECT u.id, CASE WHEN u.id::text LIKE 'a%' THEN rls_test.id('a') ELSE rls_test.id('b') END, u.email, u.email
FROM auth.users u WHERE u.id::text ~ '^[ab]2020000-0a20-4a20-8a20-'
ON CONFLICT (id) DO NOTHING;
INSERT INTO public.memberships (tenant_id, profile_id, role) VALUES
  (rls_test.id('a'), 'a2020000-0a20-4a20-8a20-000000000001', 'school_admin'),
  (rls_test.id('a'), 'a2020000-0a20-4a20-8a20-000000000002', 'teacher'),
  (rls_test.id('b'), 'b2020000-0a20-4a20-8a20-000000000001', 'school_admin'),
  (rls_test.id('b'), 'b2020000-0a20-4a20-8a20-000000000002', 'teacher'),
  (rls_test.id('a'), 'a2020000-0a20-4a20-8a20-000000000003', 'school_admin');

-- ---------------------------------------------------------------------------
-- The status values and the default colours
-- ---------------------------------------------------------------------------

SELECT rls_test.is('onboarding_status has exactly three values',
  (SELECT string_agg(e.enumlabel, ',' ORDER BY e.enumsortorder) FROM pg_enum e
   JOIN pg_type ty ON ty.oid = e.enumtypid WHERE ty.typname = 'onboarding_state'),
  'not_started,in_progress,complete');
SELECT rls_test.is('a new school starts as not_started', rls_test.listed(rls_test.id('a')), 'not_started');
SELECT rls_test.is('provision_tenant no longer writes an old status',
  (SELECT bool_or(prosrc LIKE '%''provisioning''%')::text FROM pg_proc
   WHERE proname = 'provision_tenant' AND pronamespace = 'public'::regnamespace), 'false');
SELECT rls_test.is('a school made by provision_tenant has the default colours (the two lists agree)',
  (SELECT t.primary_color || ' ' || t.secondary_color FROM public.tenants t WHERE t.id = rls_test.id('a')),
  (SELECT c.primary_color || ' ' || c.secondary_color FROM public.school_default_colors() c));
SELECT rls_test.is('skips are stored per school and step, with no state column',
  (SELECT string_agg(column_name, ',' ORDER BY column_name) FROM information_schema.columns
   WHERE table_schema = 'public' AND table_name = 'school_setup_skips'),
  'skipped_at,skipped_by,step,tenant_id');

-- ---------------------------------------------------------------------------
-- A new school: all four steps to do
-- ---------------------------------------------------------------------------

SELECT rls_test.is('new school A: all four steps to do', rls_test.now_st(rls_test.id('a')), 'to_do|to_do|to_do|to_do');
SELECT rls_test.is('the report names the four steps in order',
  (SELECT string_agg(s ->> 'step', ',' ORDER BY ord) FROM jsonb_array_elements(public.school_setup_report(rls_test.id('a')) -> 'steps') WITH ORDINALITY e(s, ord)),
  'branding,academic_setup,first_teacher_invited,first_lesson_published');
SELECT rls_test.is('new school A: status not_started', public.school_setup_report(rls_test.id('a')) ->> 'onboarding_status', 'not_started');
SELECT rls_test.is('new school B: all four steps to do', rls_test.now_st(rls_test.id('b')), 'to_do|to_do|to_do|to_do');
SELECT rls_test.is('the year and terms made at creation do not finish academic setup (no class yet)',
  (SELECT count(*) FROM public.terms WHERE tenant_id = rls_test.id('a'))::text || ' terms, ' || rls_test.now_st(rls_test.id('a')),
  '3 terms, to_do|to_do|to_do|to_do');

-- School B gets everything done, to prove none of it counts for school A below.
SELECT rls_test.make_lesson(rls_test.id('b'), rls_test.make_course(rls_test.id('b')), 'published', 'b2020000-0a20-4a20-8a20-000000000002');
SELECT rls_test.invite(rls_test.id('b'), 'teacher', true);
UPDATE public.tenants SET logo_url = 'https://logo/b.png' WHERE id = rls_test.id('b');
SELECT rls_test.is('school B: everything done', rls_test.now_st(rls_test.id('b')), 'done|done|done|done');
SELECT rls_test.is('school B: status complete', rls_test.listed(rls_test.id('b')), 'complete');
SELECT rls_test.is('school A is not affected by school B', rls_test.now_st(rls_test.id('a')), 'to_do|to_do|to_do|to_do');

-- ---------------------------------------------------------------------------
-- Step 1: branding
-- ---------------------------------------------------------------------------

-- Each change below is checked on the list FIRST, before anything reads the report (a read also refreshes),
-- so it is the trigger on that table that has to keep the list up to date.
UPDATE public.tenants SET logo_url = 'https://logo/a.png' WHERE id = rls_test.id('a');
SELECT rls_test.is('a logo is set: the list shows in_progress straight away', rls_test.listed(rls_test.id('a')), 'in_progress');
SELECT rls_test.is('branding: a logo makes it done', rls_test.now_st(rls_test.id('a')), 'done|to_do|to_do|to_do');
UPDATE public.tenants SET logo_url = NULL WHERE id = rls_test.id('a');
SELECT rls_test.is('the logo is removed: the list is back to not_started straight away', rls_test.listed(rls_test.id('a')), 'not_started');
SELECT rls_test.is('branding: removing the logo makes it to do again (never stored)', rls_test.now_st(rls_test.id('a')), 'to_do|to_do|to_do|to_do');
UPDATE public.tenants SET logo_url = '   ' WHERE id = rls_test.id('a');
SELECT rls_test.is('branding: a blank logo does not count', rls_test.now_st(rls_test.id('a')), 'to_do|to_do|to_do|to_do');
UPDATE public.tenants SET logo_url = NULL, header_logo_url = 'https://logo/h.png' WHERE id = rls_test.id('a');
SELECT rls_test.is('branding: a header logo counts', rls_test.now_st(rls_test.id('a')), 'done|to_do|to_do|to_do');
UPDATE public.tenants SET header_logo_url = NULL, favicon_url = 'https://logo/f.png' WHERE id = rls_test.id('a');
SELECT rls_test.is('branding: a favicon counts', rls_test.now_st(rls_test.id('a')), 'done|to_do|to_do|to_do');
UPDATE public.tenants SET favicon_url = NULL, primary_color = '#112233' WHERE id = rls_test.id('a');
SELECT rls_test.is('branding: a changed primary colour counts', rls_test.now_st(rls_test.id('a')), 'done|to_do|to_do|to_do');
UPDATE public.tenants SET primary_color = '#1f3a5f' WHERE id = rls_test.id('a');
SELECT rls_test.is('branding: the default colour in another case is still the default', rls_test.now_st(rls_test.id('a')), 'to_do|to_do|to_do|to_do');
UPDATE public.tenants SET secondary_color = '#445566' WHERE id = rls_test.id('a');
SELECT rls_test.is('branding: a changed secondary colour counts', rls_test.now_st(rls_test.id('a')), 'done|to_do|to_do|to_do');
UPDATE public.tenants SET secondary_color = '#F2A900' WHERE id = rls_test.id('a');
SELECT rls_test.is('branding: back to the defaults, to do again', rls_test.now_st(rls_test.id('a')), 'to_do|to_do|to_do|to_do');

-- ---------------------------------------------------------------------------
-- Step 3: first teacher invited
-- ---------------------------------------------------------------------------

SELECT rls_test.invite(rls_test.id('a'), 'teacher', false);
SELECT rls_test.is('teacher invite made but not sent: still to do', rls_test.now_st(rls_test.id('a')), 'to_do|to_do|to_do|to_do');
SELECT rls_test.invite(rls_test.id('a'), 'student', true);
SELECT rls_test.invite(rls_test.id('a'), 'school_admin', true);
SELECT rls_test.is('a sent invite for another role does not count', rls_test.now_st(rls_test.id('a')), 'to_do|to_do|to_do|to_do');
UPDATE public.invitations SET sent_at = now()
WHERE tenant_id = rls_test.id('a') AND role = 'teacher';
SELECT rls_test.is('teacher invite sent: the list shows in_progress straight away', rls_test.listed(rls_test.id('a')), 'in_progress');
SELECT rls_test.is('teacher invite sent: done', rls_test.now_st(rls_test.id('a')), 'to_do|to_do|done|to_do');
UPDATE public.invitations SET sent_at = NULL, status = 'accepted' WHERE tenant_id = rls_test.id('a') AND role = 'teacher';
SELECT rls_test.is('teacher invite accepted counts too', rls_test.now_st(rls_test.id('a')), 'to_do|to_do|done|to_do');
UPDATE public.invitations SET sent_at = now(), status = 'revoked' WHERE tenant_id = rls_test.id('a') AND role = 'teacher';
SELECT rls_test.is('a teacher invite that was sent and later revoked still counts as sent', rls_test.now_st(rls_test.id('a')), 'to_do|to_do|done|to_do');
DELETE FROM public.invitations WHERE tenant_id = rls_test.id('a') AND role = 'teacher';
SELECT rls_test.is('teacher invite deleted: the list is back to not_started straight away', rls_test.listed(rls_test.id('a')), 'not_started');
SELECT rls_test.is('no teacher invite left: to do again', rls_test.now_st(rls_test.id('a')), 'to_do|to_do|to_do|to_do');

-- ---------------------------------------------------------------------------
-- Step 2: academic setup (year, term and class) and step 4: first lesson published
-- ---------------------------------------------------------------------------

SELECT rls_test.is('a school with a year and terms but no class: academic setup still to do', rls_test.now_st(rls_test.id('a')), 'to_do|to_do|to_do|to_do');
SELECT rls_test.put('classes', jsonb_build_object('tenant_id', rls_test.id('a')));
SELECT rls_test.is('a class is added to a school with a year and terms: the list shows in_progress straight away', rls_test.listed(rls_test.id('a')), 'in_progress');
SELECT rls_test.is('academic setup: a class makes it done (year and terms already there)', rls_test.now_st(rls_test.id('a')), 'to_do|done|to_do|to_do');
DELETE FROM public.terms WHERE tenant_id = rls_test.id('a');
SELECT rls_test.is('the terms are deleted: the list is back to not_started straight away', rls_test.listed(rls_test.id('a')), 'not_started');
SELECT rls_test.is('academic setup: a year and a class but no term, to do', rls_test.now_st(rls_test.id('a')), 'to_do|to_do|to_do|to_do');
DELETE FROM public.academic_years WHERE tenant_id = rls_test.id('a');
SELECT rls_test.is('academic setup: only a class, to do', rls_test.now_st(rls_test.id('a')), 'to_do|to_do|to_do|to_do');
SELECT rls_test.put('academic_years', jsonb_build_object('tenant_id', rls_test.id('a'), 'is_current', true)) AS year_a \gset
SELECT rls_test.is('academic setup: a year and a class but no term, to do', rls_test.now_st(rls_test.id('a')), 'to_do|to_do|to_do|to_do');
SELECT rls_test.put('terms', jsonb_build_object('tenant_id', rls_test.id('a'), 'academic_year_id', :'year_a', 'sequence', 1, 'is_current', true)) AS term_a \gset
SELECT rls_test.is('a term is added to a school with a year and a class: the list shows in_progress straight away', rls_test.listed(rls_test.id('a')), 'in_progress');
SELECT rls_test.is('academic setup: year, term and class, done', rls_test.now_st(rls_test.id('a')), 'to_do|done|to_do|to_do');
DELETE FROM public.classes WHERE tenant_id = rls_test.id('a');
SELECT rls_test.is('the class is deleted: the list is back to not_started straight away', rls_test.listed(rls_test.id('a')), 'not_started');
SELECT rls_test.is('academic setup: class removed, to do again', rls_test.now_st(rls_test.id('a')), 'to_do|to_do|to_do|to_do');
SELECT rls_test.make_course(rls_test.id('a')) AS course_a \gset
SELECT rls_test.is('academic setup: done again once there is a class', rls_test.now_st(rls_test.id('a')), 'to_do|done|to_do|to_do');

SELECT rls_test.make_lesson(rls_test.id('a'), :'course_a', 'draft', 'a2020000-0a20-4a20-8a20-000000000002') AS lesson_a \gset
SELECT rls_test.is('first lesson: a draft does not count', rls_test.now_st(rls_test.id('a')), 'to_do|done|to_do|to_do');
UPDATE public.lessons SET status = 'published', published_at = now() WHERE id = :'lesson_a';
SELECT rls_test.is('first lesson: published, done (school B''s lesson did not count before)', rls_test.now_st(rls_test.id('a')), 'to_do|done|to_do|done');
UPDATE public.lessons SET status = 'archived' WHERE id = :'lesson_a';
SELECT rls_test.is('first lesson: archived, to do again', rls_test.now_st(rls_test.id('a')), 'to_do|done|to_do|to_do');

-- ---------------------------------------------------------------------------
-- The status follows the steps, in every combination (US-010.5)
-- ---------------------------------------------------------------------------

SELECT rls_test.is('1 of 4 done: in_progress', rls_test.listed(rls_test.id('a')), 'in_progress');
UPDATE public.tenants SET logo_url = 'https://logo/a.png' WHERE id = rls_test.id('a');
SELECT rls_test.invite(rls_test.id('a'), 'teacher', true) AS invite_a \gset
SELECT rls_test.is('3 of 4 done: in_progress', rls_test.listed(rls_test.id('a')), 'in_progress');
UPDATE public.lessons SET status = 'published' WHERE id = :'lesson_a';
-- The last step done flips the list to complete; nothing has read the report since, so the lessons trigger did it.
SELECT rls_test.is('the 4th step is finished (a lesson is published): complete straight away', rls_test.listed(rls_test.id('a')), 'complete');
SELECT rls_test.is('all 4 done', rls_test.now_st(rls_test.id('a')), 'done|done|done|done');
DELETE FROM public.invitations WHERE id = :'invite_a';
SELECT rls_test.is('a step undone later: the school goes back to in_progress', rls_test.listed(rls_test.id('a')), 'in_progress');
SELECT rls_test.is('the report and the list always agree',
  public.school_setup_report(rls_test.id('a')) ->> 'onboarding_status', rls_test.listed(rls_test.id('a')));

-- ---------------------------------------------------------------------------
-- School Admin: read, skip, un-skip (US-010.3)
-- ---------------------------------------------------------------------------

SELECT set_config('request.jwt.claims', rls_test.claims('a2020000-0a20-4a20-8a20-000000000001', rls_test.id('a'), '["school_admin"]'), true);
SET LOCAL ROLE authenticated;

SELECT rls_test.is('School Admin reads the steps of their own school',
  rls_test.st(public.my_school_setup()), 'done|done|to_do|done');
SELECT rls_test.is('...with the school and the status in the answer',
  (public.my_school_setup() ->> 'tenant_id') || ' ' || (public.my_school_setup() ->> 'onboarding_status'),
  (SELECT id::text FROM rls_test.ids WHERE name = 'a') || ' in_progress');

SELECT rls_test.is('skipping a step saves it: it shows as skipped',
  rls_test.st(public.set_setup_step_skipped('first_teacher_invited', true)), 'done|done|skipped|done');
SELECT rls_test.is('...and nothing is left to do, so the school is complete',
  public.my_school_setup() ->> 'onboarding_status', 'complete');
RESET ROLE;
SELECT rls_test.is('the skip is stored once, for school A, by the admin who made it',
  (SELECT count(*)::text || ' ' || min(step) || ' ' || (min(skipped_by::text) = 'a2020000-0a20-4a20-8a20-000000000001')::text
   FROM public.school_setup_skips WHERE tenant_id = rls_test.id('a')), '1 first_teacher_invited true');
SELECT rls_test.is('...and the list shows complete', rls_test.listed(rls_test.id('a')), 'complete');
SELECT rls_test.is('...and an audit row was written for the admin',
  (SELECT count(*)::text || ' ' || min(actor_kind) FROM public.audit_log
   WHERE tenant_id = rls_test.id('a') AND action = 'setup.skip' AND actor_id = 'a2020000-0a20-4a20-8a20-000000000001'
     AND details ->> 'step' = 'first_teacher_invited'), '1 user');

SET LOCAL ROLE authenticated;
SELECT public.set_setup_step_skipped('first_teacher_invited', true);
RESET ROLE;
SELECT rls_test.is('skipping twice is harmless: still one row and one audit row',
  (SELECT count(*) FROM public.school_setup_skips WHERE tenant_id = rls_test.id('a'))::text || ' '
  || (SELECT count(*) FROM public.audit_log WHERE tenant_id = rls_test.id('a') AND action = 'setup.skip'), '1 1');

SET LOCAL ROLE authenticated;
SELECT rls_test.is('un-skipping puts it back to do',
  rls_test.st(public.set_setup_step_skipped('first_teacher_invited', false)), 'done|done|to_do|done');
SELECT rls_test.is('...and the school is in_progress again', public.my_school_setup() ->> 'onboarding_status', 'in_progress');
SELECT public.set_setup_step_skipped('first_teacher_invited', false);
RESET ROLE;
SELECT rls_test.is('un-skipping removes the row and is audited once; a second un-skip adds nothing',
  (SELECT count(*) FROM public.school_setup_skips WHERE tenant_id = rls_test.id('a'))::text || ' '
  || (SELECT count(*) FROM public.audit_log WHERE tenant_id = rls_test.id('a') AND action = 'setup.unskip'), '0 1');

-- Skip, then finish the step: it shows as done (US-010.6 "finishing a skipped step marks it done")
SET LOCAL ROLE authenticated;
SELECT public.set_setup_step_skipped('first_teacher_invited', true);
RESET ROLE;
SELECT rls_test.invite(rls_test.id('a'), 'teacher', true) AS invite_a2 \gset
SELECT rls_test.is('a skipped step that gets finished shows as done', rls_test.now_st(rls_test.id('a')), 'done|done|done|done');
SELECT rls_test.is('...and the school is complete', rls_test.listed(rls_test.id('a')), 'complete');
SELECT rls_test.is('...the skip is still saved but ignored',
  (SELECT count(*) FROM public.school_setup_skips WHERE tenant_id = rls_test.id('a') AND step = 'first_teacher_invited')::text, '1');
DELETE FROM public.invitations WHERE id = :'invite_a2';
SELECT rls_test.is('if the finished step is undone, the saved skip applies again', rls_test.now_st(rls_test.id('a')), 'done|done|skipped|done');
DELETE FROM public.school_setup_skips WHERE tenant_id = rls_test.id('a');

SET LOCAL ROLE authenticated;
SELECT rls_test.refused('a step that is already done cannot be skipped',
  $q$SELECT public.set_setup_step_skipped('branding', true)$q$, 'step_already_done');
SELECT rls_test.refused('an unknown step is refused',
  $q$SELECT public.set_setup_step_skipped('make_coffee', true)$q$, 'invalid_step');
SELECT rls_test.refused('a missing step is refused',
  $q$SELECT public.set_setup_step_skipped(NULL, true)$q$, 'invalid_step');
SELECT rls_test.refused('a missing skip flag is refused',
  $q$SELECT public.set_setup_step_skipped('first_teacher_invited', NULL)$q$, 'invalid_skipped');
RESET ROLE;

-- All four skipped, nothing done: complete (nothing is left to do).
CREATE TEMP TABLE hold_a AS SELECT * FROM public.tenants WHERE id = rls_test.id('a');
UPDATE public.tenants SET logo_url = NULL WHERE id = rls_test.id('a');
DELETE FROM public.lessons WHERE tenant_id = rls_test.id('a');
DELETE FROM public.courses WHERE tenant_id = rls_test.id('a');
DELETE FROM public.class_subjects WHERE tenant_id = rls_test.id('a');
DELETE FROM public.classes WHERE tenant_id = rls_test.id('a');
SELECT rls_test.is('school A emptied: not_started again', rls_test.listed(rls_test.id('a')), 'not_started');
INSERT INTO public.school_setup_skips (tenant_id, step) VALUES (rls_test.id('a'), 'branding');
SELECT rls_test.is('a skip row saved by the service role: the list shows in_progress straight away', rls_test.listed(rls_test.id('a')), 'in_progress');
DELETE FROM public.school_setup_skips WHERE tenant_id = rls_test.id('a');
SELECT rls_test.is('...and removed again: not_started straight away', rls_test.listed(rls_test.id('a')), 'not_started');
SET LOCAL ROLE authenticated;
SELECT public.set_setup_step_skipped('branding', true);
SELECT rls_test.is('one step skipped, three to do: in_progress (not_started needs nothing skipped)',
  public.my_school_setup() ->> 'onboarding_status', 'in_progress');
SELECT public.set_setup_step_skipped('academic_setup', true);
SELECT public.set_setup_step_skipped('first_teacher_invited', true);
SELECT public.set_setup_step_skipped('first_lesson_published', true);
SELECT rls_test.is('all four skipped: complete', rls_test.st(public.my_school_setup()) || ' ' || (public.my_school_setup() ->> 'onboarding_status'),
  'skipped|skipped|skipped|skipped complete');
RESET ROLE;

-- ---------------------------------------------------------------------------
-- Who may do what (US-010.3, US-010.4)
-- ---------------------------------------------------------------------------

SELECT rls_test.is('school B''s skips are untouched by everything school A did',
  (SELECT count(*) FROM public.school_setup_skips WHERE tenant_id = rls_test.id('b'))::text, '0');

-- A skip of school B for the same step as one of school A's: un-skipping in A leaves it alone.
INSERT INTO public.school_setup_skips (tenant_id, step) VALUES (rls_test.id('b'), 'academic_setup');
SELECT set_config('request.jwt.claims', rls_test.claims('a2020000-0a20-4a20-8a20-000000000001', rls_test.id('a'), '["school_admin"]'), true);
SET LOCAL ROLE authenticated;
SELECT public.set_setup_step_skipped('academic_setup', false);
RESET ROLE;
SELECT rls_test.is('school A un-skips a step: school B''s skip of the same step is still there',
  (SELECT count(*) FROM public.school_setup_skips WHERE tenant_id = rls_test.id('b') AND step = 'academic_setup')::text, '1');
SET LOCAL ROLE authenticated;
SELECT public.set_setup_step_skipped('academic_setup', true);
RESET ROLE;
DELETE FROM public.school_setup_skips WHERE tenant_id = rls_test.id('b');

-- Admin of school B: acts on school B only, whatever they try.
SELECT set_config('request.jwt.claims', rls_test.claims('b2020000-0a20-4a20-8a20-000000000001', rls_test.id('b'), '["school_admin"]'), true);
SET LOCAL ROLE authenticated;
SELECT rls_test.is('school B''s admin reads school B', public.my_school_setup() ->> 'tenant_id', (SELECT id::text FROM rls_test.ids WHERE name = 'b'));
SELECT rls_test.is('school B''s admin does not see school A''s skips', rls_test.st(public.my_school_setup()), 'done|done|done|done');
SELECT rls_test.refused('there is no way to name another school: the functions take no school',
  $q$SELECT public.set_setup_step_skipped('branding', true, 'x')$q$, 'does not exist');
SELECT rls_test.refused('school B''s admin cannot call the platform report for school A',
  format($q$SELECT public.school_setup_report(%L)$q$, (SELECT id FROM rls_test.ids WHERE name = 'a')), 'permission denied');
SELECT rls_test.refused('...nor the step function', format($q$SELECT * FROM public.school_setup_steps(%L)$q$, (SELECT id FROM rls_test.ids WHERE name = 'a')), 'permission denied');
SELECT rls_test.refused('...nor read the skips table', $q$SELECT count(*) FROM public.school_setup_skips$q$, 'permission denied');
SELECT rls_test.refused('...nor write it', format($q$INSERT INTO public.school_setup_skips (tenant_id, step) VALUES (%L, 'branding')$q$, (SELECT id FROM rls_test.ids WHERE name = 'a')), 'permission denied');
RESET ROLE;
SELECT rls_test.is('school A''s skips are still its own four',
  (SELECT count(*) FROM public.school_setup_skips WHERE tenant_id = rls_test.id('a'))::text, '4');

-- Token says school A, but the person is school B's admin (a forged or mixed-up token).
SELECT set_config('request.jwt.claims', rls_test.claims('b2020000-0a20-4a20-8a20-000000000001', rls_test.id('a'), '["school_admin"]'), true);
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('a token for school A held by school B''s admin is refused',
  $q$SELECT public.set_setup_step_skipped('branding', false)$q$, 'not_school_admin');
SELECT rls_test.refused('...also for reading', $q$SELECT public.my_school_setup()$q$, 'not_school_admin');
RESET ROLE;

-- A teacher of school A, a Platform Admin, a removed admin, no token at all.
SELECT set_config('request.jwt.claims', rls_test.claims('a2020000-0a20-4a20-8a20-000000000002', rls_test.id('a'), '["teacher"]'), true);
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('a teacher cannot read the setup', $q$SELECT public.my_school_setup()$q$, 'not_school_admin');
SELECT rls_test.refused('a teacher cannot skip a step', $q$SELECT public.set_setup_step_skipped('branding', false)$q$, 'not_school_admin');
RESET ROLE;
SELECT set_config('request.jwt.claims', rls_test.claims('a2020000-0a20-4a20-8a20-000000000001', rls_test.id('a'), '["teacher"]'), true);
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('a School Admin whose token carries no school_admin role is refused',
  $q$SELECT public.my_school_setup()$q$, 'not_school_admin');
RESET ROLE;
SELECT set_config('request.jwt.claims', rls_test.claims('a2020000-0a20-4a20-8a20-000000000002', rls_test.id('a'), '["teacher","school_admin"]'), true);
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('a claim of school_admin without being one in the database is refused',
  $q$SELECT public.my_school_setup()$q$, 'not_school_admin');
RESET ROLE;
SELECT set_config('request.jwt.claims', rls_test.claims('f2020000-0a20-4a20-8a20-000000000001', NULL, '["platform_admin"]'), true);
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('a Platform Admin token has no school: the school functions refuse it',
  $q$SELECT public.my_school_setup()$q$, 'not_school_admin');
RESET ROLE;
UPDATE public.memberships SET status = 'removed'
WHERE profile_id = 'a2020000-0a20-4a20-8a20-000000000003' AND tenant_id = rls_test.id('a');
SELECT set_config('request.jwt.claims', rls_test.claims('a2020000-0a20-4a20-8a20-000000000003', rls_test.id('a'), '["school_admin"]'), true);
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('an admin removed since the token was issued is refused', $q$SELECT public.my_school_setup()$q$, 'not_school_admin');
RESET ROLE;
SELECT set_config('request.jwt.claims', '', true);
SET LOCAL ROLE anon;
SELECT rls_test.refused('anon cannot read the setup', $q$SELECT public.my_school_setup()$q$, 'permission denied');
SELECT rls_test.refused('anon cannot skip a step', $q$SELECT public.set_setup_step_skipped('branding', true)$q$, 'permission denied');
RESET ROLE;
SELECT rls_test.is('none of those refused calls changed anything',
  (SELECT count(*) FROM public.school_setup_skips WHERE tenant_id = rls_test.id('a'))::text, '4');

-- The Platform Admin path: the Edge Function reads any one school with the service role.
SET LOCAL ROLE service_role;
SELECT rls_test.is('service role reads school A', rls_test.st(public.school_setup_report(rls_test.id('a'))), 'skipped|skipped|skipped|skipped');
SELECT rls_test.is('service role reads school B', rls_test.st(public.school_setup_report(rls_test.id('b'))), 'done|done|done|done');
SELECT rls_test.is('the steps function lists the steps in order',
  (SELECT string_agg(step, ',') FROM public.school_setup_steps(rls_test.id('a'))),
  'branding,academic_setup,first_teacher_invited,first_lesson_published');
SELECT rls_test.refused('an unknown school is school_not_found',
  $q$SELECT public.school_setup_report('00000000-0000-4000-8000-00000000dead')$q$, 'school_not_found');
SELECT rls_test.refused('a missing school is school_not_found', $q$SELECT public.school_setup_report(NULL)$q$, 'school_not_found');
RESET ROLE;

-- ---------------------------------------------------------------------------
-- onboarding_status cannot be set by hand
-- ---------------------------------------------------------------------------

SELECT set_config('request.jwt.claims', rls_test.claims('a2020000-0a20-4a20-8a20-000000000001', rls_test.id('a'), '["school_admin"]'), true);
SET LOCAL ROLE authenticated;
-- Whatever the grants on tenants are in this database, the change is refused (by the grants or by the trigger).
SELECT rls_test.refused('a School Admin cannot set onboarding_status on their own school row',
  format($q$UPDATE public.tenants SET onboarding_status = 'not_started' WHERE id = %L$q$, (SELECT id FROM rls_test.ids WHERE name = 'a')));
RESET ROLE;

-- The grants on tenants differ between projects (some allow only certain columns). Give the signed-in
-- role the two columns used below, for this test only (rolled back), so what is tested is the trigger.
GRANT UPDATE (onboarding_status, primary_color) ON public.tenants TO authenticated;
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('...and the trigger refuses it even when the grants would allow it',
  format($q$UPDATE public.tenants SET onboarding_status = 'not_started' WHERE id = %L$q$, (SELECT id FROM rls_test.ids WHERE name = 'a')),
  'cannot be set directly');
UPDATE public.tenants SET primary_color = '#334455' WHERE id = (SELECT id FROM rls_test.ids WHERE name = 'a');
SELECT rls_test.is('...but changing the school''s colours (their own right) works and the branding step follows',
  rls_test.st(public.my_school_setup()), 'done|skipped|skipped|skipped');
RESET ROLE;
SELECT rls_test.is('...and the list agrees', rls_test.listed(rls_test.id('a')), 'complete');

-- Existing schools are recomputed from their data: a school left at a stale value is corrected.
UPDATE public.tenants SET onboarding_status = 'not_started' WHERE id = rls_test.id('b');
SELECT public.refresh_onboarding_status(rls_test.id('b'));
SELECT rls_test.is('a stale status is corrected by a refresh', rls_test.listed(rls_test.id('b')), 'complete');

\echo 'All 0020 tests passed. Rolling back.'
ROLLBACK;