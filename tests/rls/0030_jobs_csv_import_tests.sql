\pset tuples_only on
\pset format unaligned

BEGIN;

CREATE SCHEMA rls_test;

CREATE FUNCTION rls_test.eq(label text, got bigint, want bigint) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  IF got IS DISTINCT FROM want THEN
    RAISE EXCEPTION 'FAIL - % (got %, want %)', label, got, want;
  END IF;
  RAISE NOTICE 'ok - %', label;
END $$;

CREATE FUNCTION rls_test.is(label text, got text, want text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  IF got IS DISTINCT FROM want THEN
    RAISE EXCEPTION 'FAIL - % (got %, want %)', label, got, want;
  END IF;
  RAISE NOTICE 'ok - %', label;
END $$;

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

-- A fake token hash (64 hex characters), different for each label.
CREATE FUNCTION rls_test.h(label text) RETURNS text
LANGUAGE sql AS $$ SELECT md5(label) || md5(label || '#') $$;

-- Plays the worker for every item of a job, the way jobs-worker does it.
CREATE FUNCTION rls_test.run_job(p_job uuid) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
  n integer;
  c record;
  r jsonb;
BEGIN
  FOR n IN SELECT item_no FROM public.job_items WHERE job_id = p_job ORDER BY item_no LOOP
    SELECT * INTO c FROM public.claim_job_item(p_job, n);
    CONTINUE WHEN NOT c.go;
    r := public.import_csv_row(p_job, n, rls_test.h(p_job || ':' || n), rls_test.h(p_job || ':' || n || ':p'));
    PERFORM public.finish_job_item(p_job, n, r->>'outcome', r->>'reason', r);
  END LOOP;
END $$;

-- Signs in as a user: the claims come from the real login hook (custom_access_token_hook),
-- so the test sees exactly what that user's token would hold.
CREATE FUNCTION rls_test.as_user(uid uuid) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
  claims jsonb := public.custom_access_token_hook(jsonb_build_object(
    'user_id', uid, 'claims', jsonb_build_object('sub', uid, 'role', 'authenticated')))->'claims';
BEGIN
  PERFORM set_config('request.jwt.claims', claims::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';
END $$;

GRANT USAGE ON SCHEMA rls_test TO anon, authenticated, service_role;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Data: school A (admin, teacher, an existing parent, an existing student, class
-- JSS 1, a current year) and school B (its own admin).
-- ---------------------------------------------------------------------------
INSERT INTO auth.users (id, email) VALUES
  ('a3000000-0000-0000-0000-000000000001', 'admin30@test.org'),
  ('a3000000-0000-0000-0000-000000000002', 'teacher30@test.org'),
  ('a3000000-0000-0000-0000-000000000003', 'oldparent30@test.org'),
  ('a3000000-0000-0000-0000-000000000004', 'oldstudent30@test.org'),
  ('b3000000-0000-0000-0000-000000000001', 'adminb30@test.org');

INSERT INTO public.tenants (id, name, subdomain, subscription_status, contact_name, contact_email) VALUES
  ('a3000000-0000-0000-0000-000000000000', 'Import School', 'import-school', 'active', 'A', 'a@school.org'),
  ('b3000000-0000-0000-0000-000000000000', 'Other School',  'other-school30', 'active', 'B', 'b@school.org');

INSERT INTO public.profiles (id, tenant_id, full_name, email) VALUES
  ('a3000000-0000-0000-0000-000000000001', 'a3000000-0000-0000-0000-000000000000', 'Admin',       'admin30@test.org'),
  ('a3000000-0000-0000-0000-000000000002', 'a3000000-0000-0000-0000-000000000000', 'Teacher',     'teacher30@test.org'),
  ('a3000000-0000-0000-0000-000000000003', 'a3000000-0000-0000-0000-000000000000', 'Old Parent',  'oldparent30@test.org'),
  ('a3000000-0000-0000-0000-000000000004', 'a3000000-0000-0000-0000-000000000000', 'Old Student', 'oldstudent30@test.org'),
  ('b3000000-0000-0000-0000-000000000001', 'b3000000-0000-0000-0000-000000000000', 'Admin B',     'adminb30@test.org');

INSERT INTO public.memberships (tenant_id, profile_id, role, status) VALUES
  ('a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000001', 'school_admin', 'active'),
  ('a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000002', 'teacher', 'active'),
  ('a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000003', 'parent', 'active'),
  ('a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000004', 'student', 'active'),
  ('b3000000-0000-0000-0000-000000000000', 'b3000000-0000-0000-0000-000000000001', 'school_admin', 'active');

INSERT INTO public.academic_years (id, tenant_id, name, start_date, end_date, is_current) VALUES
  ('a3000000-0000-0000-0000-0000000000a1', 'a3000000-0000-0000-0000-000000000000', '2026/27', '2026-09-01', '2027-07-31', true);
INSERT INTO public.classes (id, tenant_id, name) VALUES
  ('a3000000-0000-0000-0000-0000000000c1', 'a3000000-0000-0000-0000-000000000000', 'JSS 1'),
  ('a3000000-0000-0000-0000-0000000000c2', 'a3000000-0000-0000-0000-000000000000', 'JSS 2');
INSERT INTO public.subjects (id, tenant_id, name) VALUES
  ('a3000000-0000-0000-0000-0000000000d1', 'a3000000-0000-0000-0000-000000000000', 'Maths'),
  ('a3000000-0000-0000-0000-0000000000d2', 'a3000000-0000-0000-0000-000000000000', 'English');
-- Maths is taught in JSS 1 only.
INSERT INTO public.class_subjects (id, tenant_id, class_id, subject_id) VALUES
  ('a3000000-0000-0000-0000-0000000000e1', 'a3000000-0000-0000-0000-000000000000',
   'a3000000-0000-0000-0000-0000000000c1', 'a3000000-0000-0000-0000-0000000000d1');

-- ---------------------------------------------------------------------------
-- 1. Who can start an import
-- ---------------------------------------------------------------------------
SELECT rls_test.refused('start: a teacher is refused',
  $$SELECT public.start_csv_import('a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000002',
    'students', 'x.csv', '[{"name":"A","email":"a@x.org","class":"JSS 1"}]')$$, 'not_school_admin');
SELECT rls_test.refused('start: another school''s admin is refused',
  $$SELECT public.start_csv_import('a3000000-0000-0000-0000-000000000000', 'b3000000-0000-0000-0000-000000000001',
    'students', 'x.csv', '[{"name":"A","email":"a@x.org","class":"JSS 1"}]')$$, 'not_school_admin');
SELECT rls_test.refused('start: unknown people type is refused',
  $$SELECT public.start_csv_import('a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000001',
    'admins', 'x.csv', '[{"name":"A","email":"a@x.org"}]')$$, 'invalid_people');
SELECT rls_test.refused('start: an empty file is refused',
  $$SELECT public.start_csv_import('a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000001',
    'students', 'x.csv', '[]')$$, 'invalid_rows');
SELECT rls_test.refused('start: over 5000 rows is refused',
  $$SELECT public.start_csv_import('a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000001',
    'teachers', 'x.csv', (SELECT jsonb_agg(jsonb_build_object('name','T','email','t'||g||'@x.org')) FROM generate_series(1,5001) g))$$,
  'too_many_items');

-- ---------------------------------------------------------------------------
-- 2. A student file with every kind of row
-- ---------------------------------------------------------------------------
CREATE TEMP TABLE j (name text PRIMARY KEY, id uuid);
GRANT ALL ON j TO authenticated, service_role;

INSERT INTO j SELECT 'students', public.start_csv_import(
  'a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000001', 'students', 'jss1.csv',
  '[
    {"name":"Kid One",   "email":"kid1@x.org",  "class":"JSS 1", "parent_email":"Mum@X.org"},
    {"name":"Kid Two",   "email":"kid2@x.org",  "class":"jss 1", "parent_email":"mum@x.org"},
    {"name":"Kid Three", "email":"kid3@x.org",  "class":"JSS 1", "parent_email":" mum@x.org "},
    {"name":"Bad Email", "email":"not-an-email","class":"JSS 1"},
    {"name":"No Class",  "email":"kid5@x.org",  "class":"JSS 9"},
    {"name":"Kid Six",   "email":"kid6@x.org",  "class":"JSS 1", "parent_email":"nope"},
    {"name":"Kid Seven", "email":"kid7@x.org",  "class":"JSS 1", "parent_email":"oldparent30@test.org"},
    {"name":"Old",       "email":"OldStudent30@test.org", "class":"JSS 1"},
    {"name":"Kid Nine",  "email":"kid9@x.org",  "class":"JSS 1", "parent_email":"kid9@x.org"},
    {"name":"",          "email":"kid10@x.org", "class":"JSS 1"}
  ]'::jsonb);

SELECT rls_test.is('start: job saved as queued with 10 items',
  (SELECT status || ' ' || total_items || ' ' || kind || ' ' || (details->>'people')
   FROM public.jobs WHERE id = (SELECT id FROM j WHERE name = 'students')),
  'queued 10 csv_import students');
SELECT rls_test.eq('start: 10 job items', (SELECT count(*) FROM public.job_items
  WHERE job_id = (SELECT id FROM j WHERE name = 'students')), 10);
SELECT rls_test.eq('start: one queue message for 10 rows', (SELECT count(*) FROM pgmq.q_jobs
  WHERE message->>'job_id' = (SELECT id::text FROM j WHERE name = 'students')), 1);
SELECT rls_test.is('start: the queue message holds no names or emails',
  (SELECT string_agg(k, ',' ORDER BY k) FROM pgmq.q_jobs q, jsonb_object_keys(q.message) k
   WHERE q.message->>'job_id' = (SELECT id::text FROM j WHERE name = 'students')), 'from,job_id,to');

SELECT rls_test.run_job((SELECT id FROM j WHERE name = 'students'));

SELECT rls_test.is('run: completed, 6 done, 1 skipped, 3 failed',
  (SELECT status || ' ' || done_items || '/' || skipped_items || '/' || failed_items || ' of ' || total_items
     || ' ' || (completed_at IS NOT NULL)
   FROM public.jobs WHERE id = (SELECT id FROM j WHERE name = 'students')),
  'completed 6/1/3 of 10 true');
SELECT rls_test.is('run: reason for each row that did not go in',
  (SELECT string_agg(item_no || '=' || status || ':' || error, ', ' ORDER BY item_no) FROM public.job_items
   WHERE job_id = (SELECT id FROM j WHERE name = 'students') AND status <> 'done'),
  '4=failed:invalid_email, 5=failed:class_not_found, 8=skipped:already_member, 10=failed:missing_name');
SELECT rls_test.eq('run: one student invite per good row',
  (SELECT count(*) FROM public.invitations WHERE job_id = (SELECT id FROM j WHERE name = 'students') AND role = 'student'), 6);
SELECT rls_test.eq('run: student invites remember the class and year',
  (SELECT count(*) FROM public.invitations WHERE job_id = (SELECT id FROM j WHERE name = 'students') AND role = 'student'
     AND class_id = 'a3000000-0000-0000-0000-0000000000c1' AND academic_year_id = 'a3000000-0000-0000-0000-0000000000a1'), 6);
SELECT rls_test.eq('parent: three children, ONE parent invite',
  (SELECT count(*) FROM public.invitations WHERE tenant_id = 'a3000000-0000-0000-0000-000000000000'
     AND role = 'parent' AND lower(email) = 'mum@x.org'), 1);
SELECT rls_test.is('parent: only the first child''s row sends the parent email',
  (SELECT string_agg(item_no || '=' || (result #>> '{parent,outcome}') || ':' || (result #>> '{parent,send}'), ', ' ORDER BY item_no)
   FROM public.job_items WHERE job_id = (SELECT id FROM j WHERE name = 'students') AND item_no IN (1, 2, 3)),
  '1=invited:true, 2=open_invite:false, 3=open_invite:false');
SELECT rls_test.eq('parent: three waiting links to that one invite',
  (SELECT count(DISTINCT student_invitation_id) FROM public.pending_parent_links l
   JOIN public.invitations p ON p.id = l.parent_invitation_id WHERE lower(p.email) = 'mum@x.org'), 3);
SELECT rls_test.is('parent: a bad parent email is reported, the student still goes in',
  (SELECT status || ' ' || (result #>> '{parent,outcome}') || ' ' || (result #>> '{parent,reason}')
   FROM public.job_items WHERE job_id = (SELECT id FROM j WHERE name = 'students') AND item_no = 6),
  'done failed invalid_parent_email');
SELECT rls_test.is('parent: the student''s own email as parent email is reported',
  (SELECT status || ' ' || (result #>> '{parent,reason}')
   FROM public.job_items WHERE job_id = (SELECT id FROM j WHERE name = 'students') AND item_no = 9),
  'done parent_email_is_student_email');
SELECT rls_test.is('parent: an existing parent is reused, no invite',
  (SELECT (result #>> '{parent,outcome}') || ' ' || coalesce(result #>> '{parent,send}', '-')
   FROM public.job_items WHERE job_id = (SELECT id FROM j WHERE name = 'students') AND item_no = 7),
  'existing -');
SELECT rls_test.eq('parent: no invite for the existing parent',
  (SELECT count(*) FROM public.invitations WHERE lower(email) = 'oldparent30@test.org'), 0);

-- ---------------------------------------------------------------------------
-- 3. Retries never do a row twice
-- ---------------------------------------------------------------------------
SELECT rls_test.is('retry: a finished item is not claimed again',
  (SELECT go::text FROM public.claim_job_item((SELECT id FROM j WHERE name = 'students'), 1)), 'false');
SELECT rls_test.is('retry: finishing an item twice counts once',
  public.finish_job_item((SELECT id FROM j WHERE name = 'students'), 1, 'done', NULL, NULL)::text, 'false');

-- Crash after the database part but before the email: the same row again re-uses the
-- invite and asks to send it (with a new link), and does not make a second invite.
SELECT rls_test.is('retry: unsent invite is re-used and sent again',
  (SELECT (r->>'send') || ' ' || (r #>> '{parent,send}') || ' ' || (r->>'invitation_id' = (result->>'invitation_id'))
   FROM public.job_items i,
        LATERAL (SELECT public.import_csv_row(i.job_id, 1, rls_test.h('retry1'), rls_test.h('retry1p')) AS r) x
   WHERE i.job_id = (SELECT id FROM j WHERE name = 'students') AND i.item_no = 1),
  'true true true');
SELECT rls_test.eq('retry: still one invite for kid1',
  (SELECT count(*) FROM public.invitations WHERE lower(email) = 'kid1@x.org'), 1);
SELECT rls_test.is('retry: the stored link is the new one',
  (SELECT token_hash FROM public.invitations WHERE lower(email) = 'kid1@x.org'), rls_test.h('retry1'));

-- After the email went out (sent_at set), a retry sends nothing.
UPDATE public.invitations SET sent_at = now() WHERE lower(email) IN ('kid1@x.org', 'mum@x.org');
SELECT rls_test.is('retry: sent invites are not sent again',
  (SELECT (r->>'send') || ' ' || (r #>> '{parent,send}')
   FROM (SELECT public.import_csv_row((SELECT id FROM j WHERE name = 'students'), 1, rls_test.h('retry2'), rls_test.h('retry2p')) AS r) x),
  'false false');
SELECT rls_test.is('retry: a later child never sends the parent email',
  (SELECT r #>> '{parent,send}'
   FROM (SELECT public.import_csv_row((SELECT id FROM j WHERE name = 'students'), 2, rls_test.h('retry3'), rls_test.h('retry3p')) AS r) x),
  'false');

-- A row that crashes the worker every time: after 3 tries it is failed on its own.
INSERT INTO j SELECT 'poison', public.start_csv_import(
  'a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000001', 'teachers', 't.csv',
  '[{"name":"T1","email":"t1@x.org"},{"name":"T2","email":"t2@x.org"}]');
-- Lease: while a worker holds the item, a second worker is told "busy", and no try is counted.
SELECT rls_test.is('lease: the first claim goes ahead',
  (SELECT go || ' ' || busy || ' ' || attempts FROM public.claim_job_item((SELECT id FROM j WHERE name = 'poison'), 1)),
  'true false 1');
SELECT rls_test.is('lease: a second worker on the same item is told busy, the try is not counted',
  (SELECT go || ' ' || busy || ' ' || attempts FROM public.claim_job_item((SELECT id FROM j WHERE name = 'poison'), 1)),
  'false true 1');
-- A crash: the lease runs out (here: made to have run out), and the item is tried again.
UPDATE public.job_items SET lease_until = now() - interval '1 second'
WHERE job_id = (SELECT id FROM j WHERE name = 'poison') AND item_no = 1;
SELECT count(*) FROM public.claim_job_item((SELECT id FROM j WHERE name = 'poison'), 1, 0);
SELECT count(*) FROM public.claim_job_item((SELECT id FROM j WHERE name = 'poison'), 1, 0);
SELECT rls_test.is('poison: the 4th claim says skip',
  (SELECT go::text FROM public.claim_job_item((SELECT id FROM j WHERE name = 'poison'), 1, 0)), 'false');
SELECT rls_test.is('poison: the item is failed with a reason',
  (SELECT status || ': ' || error FROM public.job_items WHERE job_id = (SELECT id FROM j WHERE name = 'poison') AND item_no = 1),
  'failed: crashed the worker 3 times, skipped');
SELECT rls_test.run_job((SELECT id FROM j WHERE name = 'poison'));
SELECT rls_test.is('poison: the other row still goes in, job completes',
  (SELECT status || ' ' || done_items || '/' || failed_items FROM public.jobs WHERE id = (SELECT id FROM j WHERE name = 'poison')),
  'completed 1/1');
SELECT rls_test.is('teachers: a teacher invite has no class',
  (SELECT role || ' ' || coalesce(class_id::text, 'no class') FROM public.invitations WHERE lower(email) = 't2@x.org'),
  'teacher no class');

-- Teachers with a class and subject (Tiky's import columns class_name + subject_name).
INSERT INTO j SELECT 'teach', public.start_csv_import(
  'a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000001', 'teachers', 't.csv',
  '[{"name":"Ms Maths","email":"maths@x.org","class":"jss 1","subject":"maths"},
    {"name":"Only Class","email":"oc@x.org","class":"JSS 1"},
    {"name":"No Subject","email":"ns@x.org","class":"JSS 1","subject":"Biology"},
    {"name":"Wrong Class","email":"wc@x.org","class":"JSS 2","subject":"Maths"},
    {"name":"Plain","email":"plain@x.org","class":"","subject":""}]');
SELECT rls_test.run_job((SELECT id FROM j WHERE name = 'teach'));
SELECT rls_test.is('teachers: class and subject checked row by row',
  (SELECT string_agg(item_no || '=' || status || coalesce(':' || error, ''), ', ' ORDER BY item_no) FROM public.job_items
   WHERE job_id = (SELECT id FROM j WHERE name = 'teach')),
  '1=done, 2=failed:class_and_subject_go_together, 3=failed:subject_not_found, 4=failed:subject_not_in_class, 5=done');
SELECT rls_test.is('teachers: the invite remembers the class subject, not the class',
  (SELECT coalesce(class_subject_id::text, '-') || ' ' || coalesce(class_id::text, '-')
   FROM public.invitations WHERE lower(email) = 'maths@x.org'),
  'a3000000-0000-0000-0000-0000000000e1 -');

-- Give up a batch: only pending items fail, finished ones keep their status.
INSERT INTO j SELECT 'giveup', public.start_csv_import(
  'a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000001', 'teachers', 't.csv',
  '[{"name":"G1","email":"g1@x.org"},{"name":"G2","email":"g2@x.org"},{"name":"G3","email":"g3@x.org"}]');
SELECT count(*) FROM public.claim_job_item((SELECT id FROM j WHERE name = 'giveup'), 1);
SELECT count(*) FROM public.finish_job_item((SELECT id FROM j WHERE name = 'giveup'), 1, 'done', NULL, NULL);
-- Item 3 is held by a live worker right now: give-up leaves it to that worker.
SELECT count(*) FROM public.claim_job_item((SELECT id FROM j WHERE name = 'giveup'), 3);
SELECT rls_test.is('give up: a pending item is failed, a held one is left and counted',
  (SELECT failed || ' ' || held FROM public.give_up_job_batch((SELECT id FROM j WHERE name = 'giveup'), 1, 3, 'batch came back 6 times, gave up')),
  '1 1');
SELECT rls_test.is('give up: the held item is still pending',
  (SELECT status::text FROM public.job_items WHERE job_id = (SELECT id FROM j WHERE name = 'giveup') AND item_no = 3), 'pending');
-- Once its lease runs out (the worker died), the next give-up fails it too.
UPDATE public.job_items SET lease_until = now() - interval '1 second'
WHERE job_id = (SELECT id FROM j WHERE name = 'giveup') AND item_no = 3;
SELECT rls_test.is('give up: after the lease runs out it is failed',
  (SELECT failed || ' ' || held FROM public.give_up_job_batch((SELECT id FROM j WHERE name = 'giveup'), 1, 3, 'batch came back 6 times, gave up')),
  '1 0');
SELECT rls_test.is('give up: done item stays done, job completes',
  (SELECT status || ' ' || done_items || '/' || failed_items FROM public.jobs WHERE id = (SELECT id FROM j WHERE name = 'giveup')),
  'completed 1/2');

-- ---------------------------------------------------------------------------
-- 4. On accept: class and parent links
-- ---------------------------------------------------------------------------
CREATE TEMP TABLE u (email text PRIMARY KEY, id uuid);
INSERT INTO u VALUES ('kid1@x.org', gen_random_uuid()), ('kid2@x.org', gen_random_uuid()),
  ('mum@x.org', gen_random_uuid()), ('kid7@x.org', gen_random_uuid()), ('maths@x.org', gen_random_uuid());

-- What accept_invitation() does (0016): profile, membership, then status = accepted.
CREATE FUNCTION rls_test.accept(p_email text, p_role text) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
  v public.invitations%ROWTYPE;
  uid uuid := (SELECT id FROM u WHERE email = p_email);
BEGIN
  SELECT * INTO v FROM public.invitations WHERE lower(email) = p_email AND role = p_role::public.user_role;
  INSERT INTO auth.users (id, email) VALUES (uid, p_email);
  INSERT INTO public.profiles (id, tenant_id, full_name, email) VALUES (uid, v.tenant_id, p_email, p_email);
  INSERT INTO public.memberships (tenant_id, profile_id, role, status) VALUES (v.tenant_id, uid, v.role, 'active');
  UPDATE public.invitations SET status = 'accepted', accepted_user_id = uid WHERE id = v.id;
END $$;

SELECT rls_test.accept('kid1@x.org', 'student');
SELECT rls_test.eq('accept: the student is in JSS 1 for the current year',
  (SELECT count(*) FROM public.enrollments WHERE student_id = (SELECT id FROM u WHERE email = 'kid1@x.org')
     AND class_id = 'a3000000-0000-0000-0000-0000000000c1' AND academic_year_id = 'a3000000-0000-0000-0000-0000000000a1'), 1);
SELECT rls_test.eq('accept: no parent link while the parent has not accepted',
  (SELECT count(*) FROM public.parent_children WHERE student_id = (SELECT id FROM u WHERE email = 'kid1@x.org')), 0);

SELECT rls_test.accept('mum@x.org', 'parent');
SELECT rls_test.eq('accept: parent accepts, linked to the child who already accepted',
  (SELECT count(*) FROM public.parent_children WHERE parent_id = (SELECT id FROM u WHERE email = 'mum@x.org')), 1);

SELECT rls_test.accept('kid2@x.org', 'student');
SELECT rls_test.eq('accept: second child accepts later, linked too',
  (SELECT count(*) FROM public.parent_children WHERE parent_id = (SELECT id FROM u WHERE email = 'mum@x.org')), 2);

SELECT rls_test.accept('kid7@x.org', 'student');
SELECT rls_test.eq('accept: a child of an existing parent is linked straight away',
  (SELECT count(*) FROM public.parent_children WHERE parent_id = 'a3000000-0000-0000-0000-000000000003'
     AND student_id = (SELECT id FROM u WHERE email = 'kid7@x.org')), 1);

SELECT rls_test.accept('maths@x.org', 'teacher');
SELECT rls_test.eq('accept: the teacher is assigned to JSS 1 Maths',
  (SELECT count(*) FROM public.teacher_assignments WHERE teacher_id = (SELECT id FROM u WHERE email = 'maths@x.org')
     AND class_subject_id = 'a3000000-0000-0000-0000-0000000000e1'), 1);

-- ---------------------------------------------------------------------------
-- 5. Who can read jobs (RLS)
-- ---------------------------------------------------------------------------
SELECT rls_test.as_user('a3000000-0000-0000-0000-000000000001');
SELECT rls_test.is('rls: the admin''s token says school_admin of school A',
  (SELECT public.jwt_has_role('school_admin')::text || ' ' || public.jwt_tenant_id()::text),
  'true a3000000-0000-0000-0000-000000000000');
SELECT rls_test.eq('rls: the school admin sees the 4 jobs', (SELECT count(*) FROM public.jobs), 4);
SELECT rls_test.eq('rls: the school admin sees the report rows',
  (SELECT count(*) FROM public.job_items WHERE job_id = (SELECT id FROM j WHERE name = 'students')), 10);
SELECT rls_test.eq('rls: the school admin sees waiting parent links', (SELECT count(*) FROM public.pending_parent_links), 4);
SELECT rls_test.refused('rls: the admin cannot change progress',
  $$UPDATE public.jobs SET done_items = 0$$, 'permission denied');
SELECT rls_test.refused('rls: the admin cannot start a job directly',
  $$SELECT public.start_job('a3000000-0000-0000-0000-000000000000', 'csv_import', NULL, '{}', '[{}]')$$, 'permission denied');
SELECT rls_test.refused('rls: the admin cannot run a row directly',
  $$SELECT public.import_csv_row((SELECT id FROM j WHERE name = 'students'), 1, rls_test.h('x'), rls_test.h('y'))$$, 'permission denied');
RESET ROLE;

SELECT rls_test.as_user('a3000000-0000-0000-0000-000000000002');
SELECT rls_test.is('rls: the teacher''s token is not school_admin',
  (SELECT public.jwt_has_role('school_admin')::text || ' ' || public.jwt_has_role('teacher')::text), 'false true');
SELECT rls_test.eq('rls: a teacher sees no jobs', (SELECT count(*) FROM public.jobs), 0);
SELECT rls_test.eq('rls: a teacher sees no job items', (SELECT count(*) FROM public.job_items), 0);
SELECT rls_test.eq('rls: a teacher sees no parent links', (SELECT count(*) FROM public.pending_parent_links), 0);
RESET ROLE;

SELECT rls_test.as_user('b3000000-0000-0000-0000-000000000001');
SELECT rls_test.eq('rls: another school''s admin sees no jobs', (SELECT count(*) FROM public.jobs), 0);
SELECT rls_test.eq('rls: another school''s admin sees no job items', (SELECT count(*) FROM public.job_items), 0);
RESET ROLE;

-- ---------------------------------------------------------------------------
-- 6. A 500-row file with mixed errors 
-- ---------------------------------------------------------------------------
INSERT INTO j SELECT 'big', public.start_csv_import(
  'a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000001', 'students', 'big.csv',
  (SELECT jsonb_agg(jsonb_build_object(
     'name', 'Student ' || g,
     'email', CASE WHEN g % 50 = 0 THEN 'broken' || g ELSE 'big' || g || '@x.org' END,
     'class', CASE WHEN g % 77 = 0 THEN 'Nowhere' ELSE 'JSS 1' END,
     'parent_email', 'family' || (g % 100) || '@x.org') ORDER BY g)
   FROM generate_series(1, 500) g));
SELECT rls_test.eq('500: 10 batches on the queue', (SELECT count(*) FROM pgmq.q_jobs
  WHERE message->>'job_id' = (SELECT id::text FROM j WHERE name = 'big')), 10);
SELECT rls_test.run_job((SELECT id FROM j WHERE name = 'big'));
-- 10 bad emails (every 50th), 6 unknown classes (every 77th; none is also a 50th) -> 16 failed.
SELECT rls_test.is('500: 484 done, 16 failed, completed',
  (SELECT status || ' ' || done_items || '/' || skipped_items || '/' || failed_items FROM public.jobs
   WHERE id = (SELECT id FROM j WHERE name = 'big')), 'completed 484/0/16');
SELECT rls_test.eq('500: the report matches the invites created',
  (SELECT count(*) FROM public.invitations WHERE job_id = (SELECT id FROM j WHERE name = 'big') AND role = 'student'), 484);
-- 100 families, but family0 and family50 only have rows with a bad email (every 50th),
-- so no child of theirs goes in and they get no invite: 98.
SELECT rls_test.eq('500: one invite per family with a child that went in (98)',
  (SELECT count(*) FROM public.invitations WHERE job_id = (SELECT id FROM j WHERE name = 'big') AND role = 'parent'), 98);
SELECT rls_test.eq('500: one parent email per family',
  (SELECT count(*) FROM public.job_items WHERE job_id = (SELECT id FROM j WHERE name = 'big')
     AND (result #>> '{parent,send}') = 'true'), 98);
SELECT rls_test.eq('500: every child that went in has its parent link waiting',
  (SELECT count(*) FROM public.pending_parent_links WHERE job_id = (SELECT id FROM j WHERE name = 'big')), 484);

-- ---------------------------------------------------------------------------
-- 7. The worker's own role: everything the start request and the worker call works
--    as service_role (it has no rights on the pgmq schema itself).
-- ---------------------------------------------------------------------------
SET LOCAL ROLE service_role;
INSERT INTO j SELECT 'svc', public.start_csv_import(
  'a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000001', 'teachers', 's.csv',
  '[{"name":"S1","email":"svc1@x.org"}]');
SELECT rls_test.refused('service role: no direct access to the pgmq schema',
  $$SELECT count(*) FROM pgmq.q_jobs$$, 'permission denied');
CREATE TEMP TABLE svc_batch AS
SELECT * FROM public.read_job_batches(100, 60) b WHERE b.message->>'job_id' = (SELECT id::text FROM j WHERE name = 'svc');
SELECT rls_test.eq('service role: reads its batch from the queue', (SELECT count(*) FROM svc_batch), 1);
SELECT rls_test.is('service role: claims the item',
  (SELECT go::text FROM public.claim_job_item((SELECT id FROM j WHERE name = 'svc'), 1)), 'true');
SELECT rls_test.is('service role: imports the row and finishes it',
  public.finish_job_item((SELECT id FROM j WHERE name = 'svc'), 1, 'done', NULL,
    public.import_csv_row((SELECT id FROM j WHERE name = 'svc'), 1, rls_test.h('svc'), rls_test.h('svcp')))::text, 'true');
SELECT rls_test.is('service role: deletes the batch',
  public.delete_job_batch((SELECT msg_id FROM svc_batch))::text, 'true');
RESET ROLE;

INSERT INTO j SELECT 'first', public.start_csv_import(
  'a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000001', 'teachers', 'a.csv',
  '[{"name":"R1","email":"r1@x.org"}]');
SELECT rls_test.refused('one at a time: a second import while one is running is refused',
  $$SELECT public.start_csv_import('a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000001',
      'teachers', 'b.csv', '[{"name":"R2","email":"r2@x.org"}]')$$, 'import_running');
SELECT rls_test.is('one at a time: another school is not held up',
  (public.start_csv_import('b3000000-0000-0000-0000-000000000000', 'b3000000-0000-0000-0000-000000000001',
    'teachers', 'b.csv', '[{"name":"B1","email":"b1@x.org"}]') IS NOT NULL)::text, 'true');
SELECT rls_test.run_job((SELECT id FROM j WHERE name = 'first'));


UPDATE public.memberships SET status = 'removed'
WHERE profile_id = 'a3000000-0000-0000-0000-000000000002' AND role = 'teacher';
INSERT INTO j SELECT 'again', public.start_csv_import(
  'a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000001', 'teachers', 'c.csv',
  '[{"name":"Teacher","email":"teacher30@test.org"},{"name":"Closed","email":"closed@x.org"}]');
SELECT count(*) FROM public.claim_job_item((SELECT id FROM j WHERE name = 'again'), 1);
SELECT rls_test.is('removed member: invited again, not "already_member"',
  public.import_csv_row((SELECT id FROM j WHERE name = 'again'), 1, rls_test.h('ag1'), rls_test.h('ag1p'))->>'outcome', 'done');


SELECT count(*) FROM public.import_csv_row((SELECT id FROM j WHERE name = 'again'), 2, rls_test.h('cl1'), rls_test.h('cl1p'));
UPDATE public.invitations SET status = 'revoked' WHERE lower(email) = 'closed@x.org';
SELECT rls_test.is('retry after revoke: skipped with a reason',
  public.import_csv_row((SELECT id FROM j WHERE name = 'again'), 2, rls_test.h('cl2'), rls_test.h('cl2p'))->>'reason',
  'invite_closed');


CREATE TEMP TABLE dead AS
SELECT l.student_invitation_id AS inv FROM public.pending_parent_links l
WHERE l.linked_at IS NULL AND l.student_invitation_id IS NOT NULL
  AND l.job_id = (SELECT id FROM j WHERE name = 'big')
LIMIT 1;
UPDATE public.invitations SET status = 'revoked' WHERE id = (SELECT inv FROM dead);
SELECT rls_test.eq('revoked invite: its waiting parent links are removed',
  (SELECT count(*) FROM public.pending_parent_links WHERE student_invitation_id = (SELECT inv FROM dead)), 0);
SELECT rls_test.eq('revoked invite: other families keep theirs',
  (SELECT count(*) FROM public.pending_parent_links WHERE job_id = (SELECT id FROM j WHERE name = 'big')), 483);


SET LOCAL ROLE service_role;
SELECT rls_test.is('check: members and open invites are found, others are not',
  public.csv_import_existing('a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000001', 'students',
    ARRAY['OldStudent30@test.org ', 'nobody@x.org', 'teacher30@test.org'])::text,
  '{"oldstudent30@test.org": "already_member"}');
SELECT rls_test.is('check: an open teacher invite from an import counts as already invited',
  public.csv_import_existing('a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000001', 'teachers', ARRAY['r1@x.org'])::text,
  '{"r1@x.org": "already_invited"}');
SELECT rls_test.is('check: another school''s people are never reported',
  public.csv_import_existing('b3000000-0000-0000-0000-000000000000', 'b3000000-0000-0000-0000-000000000001', 'students', ARRAY['oldstudent30@test.org'])::text,
  '{}');
SELECT rls_test.refused('check: only an active School Admin of that school may ask',
  $$SELECT public.csv_import_existing('a3000000-0000-0000-0000-000000000000', 'b3000000-0000-0000-0000-000000000001', 'students', ARRAY['a@x.org'])$$,
  'not_school_admin');
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT rls_test.refused('check: a signed-in user cannot call it directly',
  $$SELECT public.csv_import_existing('a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000001', 'students', ARRAY['a@x.org'])$$,
  'permission denied');
RESET ROLE;

SET LOCAL ROLE service_role;
CREATE TEMP TABLE rel_batch AS
SELECT * FROM public.read_job_batches(100, 180) b WHERE b.message->>'job_id' = (SELECT id::text FROM j WHERE name = 'again');
SELECT rls_test.eq('release: the batch is hidden after reading',
  (SELECT count(*) FROM public.read_job_batches(100, 180) b WHERE b.message->>'job_id' = (SELECT id::text FROM j WHERE name = 'again')), 0);
SELECT public.release_job_batch((SELECT msg_id FROM rel_batch));
SELECT rls_test.eq('release: handed back, it can be read again at once',
  (SELECT count(*) FROM public.read_job_batches(100, 180) b WHERE b.message->>'job_id' = (SELECT id::text FROM j WHERE name = 'again')), 1);
RESET ROLE;


UPDATE public.jobs SET created_at = now() - interval '1 hour' WHERE id = (SELECT id FROM j WHERE name = 'again');
UPDATE public.job_items SET updated_at = now() - interval '1 hour', lease_until = NULL
WHERE job_id = (SELECT id FROM j WHERE name = 'again');
SELECT rls_test.eq('sweep: a job with its batch still on the queue is left alone',
  private.sweep_stale_jobs(), 0);
SELECT pgmq.delete('jobs', msg_id) FROM pgmq.q_jobs WHERE message->>'job_id' = (SELECT id::text FROM j WHERE name = 'again');
SELECT rls_test.eq('sweep: a lost job''s pending rows are failed', private.sweep_stale_jobs(), 2);
SELECT rls_test.is('sweep: the job is finished, with a reason on each row',
  (SELECT j2.status || ' ' || (SELECT min(error) FROM public.job_items WHERE job_id = j2.id)
   FROM public.jobs j2 WHERE j2.id = (SELECT id FROM j WHERE name = 'again')),
  'completed the import stopped before this row; upload it again');
SELECT rls_test.is('sweep: the school can import again',
  (public.start_csv_import('a3000000-0000-0000-0000-000000000000', 'a3000000-0000-0000-0000-000000000001',
    'teachers', 'd.csv', '[{"name":"D1","email":"d1@x.org"}]') IS NOT NULL)::text, 'true');

\echo 'All 0029/0030 tests passed. Rolling back.'
ROLLBACK;
