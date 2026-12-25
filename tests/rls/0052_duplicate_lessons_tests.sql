-- Tests for 0052 (US-052): a teacher copies a lesson, with its materials, into another term as a draft.
-- Run on a database with 0001-0052 applied; rolled back at the end.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f tests/rls/0052_duplicate_lessons_tests.sql
-- Each check prints "ok - ..."; the first failure stops the script with "FAIL - ...".
--
-- What is checked, by task:
--   US-052.1  the copy is a new draft in the chosen term's course, with the title, description and materials,
--             and copied_from_lesson_id set (and only duplicate_lesson() can set it)
--   US-052.2  the materials point at the same files and links; no file is copied
--   US-052.3  only a teacher assigned to the target course can copy into it
--   US-052.4  the original is unchanged; the copy is a draft; the materials are there, in the same order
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

-- A cursor with the same shape as the paging helper's, for the error checks.
CREATE FUNCTION rls_test.cursor_of(body text) RETURNS text LANGUAGE sql AS $$
  SELECT rtrim(translate(replace(encode(convert_to(body, 'UTF8'), 'base64'), E'\n', ''), '+/', '-_'), '=')
$$;

-- A file row made by the owner (the upload helper does this after the upload), in the school's folder.
CREATE FUNCTION rls_test.mkfile(n text, school text, mime text, folder text DEFAULT 'materials') RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM rls_test.name_it(n, rls_test.put('files', jsonb_build_object(
    'tenant_id', rls_test.id(school),
    'storage_path', rls_test.id(school)::text || '/' || folder || '/' || gen_random_uuid()::text || '/' || n,
    'original_name', n, 'mime_type', mime, 'size_bytes', 1000)));
END $$;

-- The statement that attaches a file or a link to a lesson, as text, so it can be run or refused.
CREATE FUNCTION rls_test.ins_sql(lesson text, kind text, file text DEFAULT NULL, url text DEFAULT NULL, school text DEFAULT 'a') RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO public.lesson_materials (tenant_id, lesson_id, kind, file_id, external_url) VALUES (%L, %L, %L, %L, %L)',
                rls_test.id(school), rls_test.id(lesson), kind, CASE WHEN file IS NULL THEN NULL ELSE rls_test.id(file) END, url)
$$;

-- What a list shows for one material: the file's name or the link.
CREATE FUNCTION rls_test.labels(answer jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(coalesce(e ->> 'original_name', regexp_replace(e ->> 'external_url', '^https://[^/]+/', '')), ',' ORDER BY ord), '')
  FROM jsonb_array_elements(answer -> 'materials') WITH ORDINALITY AS x(e, ord)
$$;

-- The same, through list_lesson_materials with a big page, as the caller.
CREATE FUNCTION rls_test.order_of(lesson text) RETURNS text LANGUAGE sql AS $$
  SELECT rls_test.labels(public.list_lesson_materials(rls_test.id(lesson), 100))
$$;

-- Material ids of a lesson in sort order, as the caller.
CREATE FUNCTION rls_test.mids(lesson text) RETURNS uuid[] LANGUAGE sql AS $$
  SELECT coalesce(array_agg(id ORDER BY sort_order), '{}') FROM public.lesson_materials WHERE lesson_id = rls_test.id(lesson)
$$;

-- sort_order numbers of a lesson, e.g. '1,2,3' (as the caller).
CREATE FUNCTION rls_test.numbers(lesson text) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(sort_order::text, ',' ORDER BY sort_order), '') FROM public.lesson_materials WHERE lesson_id = rls_test.id(lesson)
$$;

-- A lesson's material ids in reverse order, and with the first two swapped.
CREATE FUNCTION rls_test.reversed(lesson text) RETURNS uuid[] LANGUAGE sql AS $$
  SELECT array_agg(x ORDER BY ord DESC) FROM unnest(rls_test.mids(lesson)) WITH ORDINALITY u(x, ord)
$$;

-- Walk all pages of list_lesson_materials: "<pages>:<labels in order>".
CREATE FUNCTION rls_test.walk(lesson text, size integer) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  cur text := NULL; ans jsonb; pages integer := 0; all_labels text := ''; chunk text;
BEGIN
  LOOP
    ans := public.list_lesson_materials(rls_test.id(lesson), size, cur);
    pages := pages + 1;
    chunk := rls_test.labels(ans);
    all_labels := all_labels || CASE WHEN all_labels = '' OR chunk = '' THEN '' ELSE ',' END || chunk;
    cur := ans -> 'paging' ->> 'next_cursor';
    EXIT WHEN cur IS NULL OR pages > 200;
  END LOOP;
  RETURN pages || ':' || all_labels;
END $$;


-- ---------------------------------------------------------------------------
-- Helpers for copies
-- ---------------------------------------------------------------------------

-- Keeps a name for an id made while signed in (a signed-in user cannot write to rls_test.ids).
CREATE FUNCTION rls_test.keep(n text, i uuid) RETURNS void LANGUAGE sql SECURITY DEFINER AS $$
  INSERT INTO rls_test.ids VALUES (n, i)
$$;

-- Copy a lesson as the caller and keep the new lesson's name. term / course are names from rls_test.ids or NULL.
CREATE FUNCTION rls_test.dup_named(n text, lesson text, term text DEFAULT NULL, course text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE r jsonb;
BEGIN
  r := public.duplicate_lesson(rls_test.id(lesson), CASE WHEN term IS NULL THEN NULL ELSE rls_test.id(term) END,
                               CASE WHEN course IS NULL THEN NULL ELSE rls_test.id(course) END);
  PERFORM rls_test.keep(n, (r ->> 'lesson_id')::uuid);
  RETURN r;
END $$;

-- The statement for a copy, as text, so it can be refused.
CREATE FUNCTION rls_test.dup_sql(lesson text, term text DEFAULT NULL, course text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT format('SELECT public.duplicate_lesson(%L, %L, %L)', rls_test.id(lesson),
                CASE WHEN term IS NULL THEN NULL ELSE rls_test.id(term) END,
                CASE WHEN course IS NULL THEN NULL ELSE rls_test.id(course) END)
$$;

-- What a lesson and its materials look like, whatever the caller may see (owner's view), as one fingerprint.
CREATE FUNCTION rls_test.snap(lesson text) RETURNS text LANGUAGE sql SECURITY DEFINER AS $$
  SELECT md5(to_jsonb(l)::text || coalesce((SELECT string_agg(to_jsonb(m)::text, ',' ORDER BY m.sort_order, m.id)
                                            FROM public.lesson_materials m WHERE m.lesson_id = l.id), ''))
  FROM public.lessons l WHERE l.id = rls_test.id(lesson)
$$;

-- The materials of a lesson as text: kind, the file or the link, and the number, in order.
CREATE FUNCTION rls_test.mat_sig(lesson text) RETURNS text LANGUAGE sql SECURITY DEFINER AS $$
  SELECT coalesce(string_agg(m.kind || ':' || coalesce(m.file_id::text, m.external_url) || ':' || m.sort_order, ' ' ORDER BY m.sort_order), '')
  FROM public.lesson_materials m WHERE m.lesson_id = rls_test.id(lesson)
$$;

CREATE FUNCTION rls_test.n_files() RETURNS text LANGUAGE sql SECURITY DEFINER AS $$ SELECT count(*)::text FROM public.files $$;
CREATE FUNCTION rls_test.n_lessons() RETURNS text LANGUAGE sql SECURITY DEFINER AS $$ SELECT count(*)::text FROM public.lessons $$;
CREATE FUNCTION rls_test.copies_of(lesson text) RETURNS text LANGUAGE sql SECURITY DEFINER AS $$
  SELECT count(*)::text FROM public.lessons WHERE copied_from_lesson_id = rls_test.id(lesson)
$$;

GRANT USAGE ON SCHEMA rls_test TO service_role, authenticated, anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO service_role, authenticated, anon;
GRANT SELECT ON rls_test.ids TO service_role, authenticated, anon;

INSERT INTO auth.users (id, email) VALUES
  ('f5200000-0a52-4a52-8a52-000000000001', 'pa52@test'),
  ('a5200000-0a52-4a52-8a52-000000000001', 'adm-a@test'),
  ('a5200000-0a52-4a52-8a52-000000000011', 't1-a@test'),
  ('a5200000-0a52-4a52-8a52-000000000012', 't2-a@test'),
  ('a5200000-0a52-4a52-8a52-000000000013', 't3-a@test'),
  ('a5200000-0a52-4a52-8a52-000000000021', 's1-a@test'),
  ('a5200000-0a52-4a52-8a52-000000000022', 's2-a@test'),
  ('b5200000-0a52-4a52-8a52-000000000002', 'bt1-b@test');
INSERT INTO public.platform_admins (id, full_name, email, is_active)
VALUES ('f5200000-0a52-4a52-8a52-000000000001', 'PA', 'pa52@test', true);

SET LOCAL ROLE service_role;
SELECT public.provision_tenant('School A', 't52-a', 'Ama', 'ama@t46a.test', 'f5200000-0a52-4a52-8a52-000000000001');
SELECT public.provision_tenant('School B', 't52-b', 'Bo',  'bo@t46b.test',  'f5200000-0a52-4a52-8a52-000000000001');
RESET ROLE;

INSERT INTO rls_test.ids SELECT 'a', id FROM public.tenants WHERE subdomain = 't52-a';
INSERT INTO rls_test.ids SELECT 'b', id FROM public.tenants WHERE subdomain = 't52-b';
INSERT INTO rls_test.ids VALUES
  ('adm', 'a5200000-0a52-4a52-8a52-000000000001'), ('t1', 'a5200000-0a52-4a52-8a52-000000000011'),
  ('t2', 'a5200000-0a52-4a52-8a52-000000000012'),  ('t3', 'a5200000-0a52-4a52-8a52-000000000013'),
  ('s1', 'a5200000-0a52-4a52-8a52-000000000021'),  ('s2', 'a5200000-0a52-4a52-8a52-000000000022'),
  ('bt1', 'b5200000-0a52-4a52-8a52-000000000002');

INSERT INTO public.profiles (id, tenant_id, full_name, email)
SELECT u.id, CASE WHEN u.id::text LIKE 'a%' THEN rls_test.id('a') ELSE rls_test.id('b') END, u.email, u.email
FROM auth.users u WHERE u.id::text ~ '^[ab]5200000-0a52-4a52-8a52-'
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.memberships (tenant_id, profile_id, role) VALUES
  (rls_test.id('a'), rls_test.id('adm'), 'school_admin'),
  (rls_test.id('a'), rls_test.id('t1'), 'teacher'),
  (rls_test.id('a'), rls_test.id('t2'), 'teacher'),
  (rls_test.id('a'), rls_test.id('t3'), 'teacher'),
  (rls_test.id('a'), rls_test.id('s1'), 'student'),
  (rls_test.id('a'), rls_test.id('s2'), 'student'),
  (rls_test.id('b'), rls_test.id('bt1'), 'teacher');


\o /dev/null
-- Class 1 and Class 2 Maths; terms T1 (from the school), T2 and T3 made here.
SELECT rls_test.name_it('C1',    rls_test.put('classes',  jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Class 1')));
SELECT rls_test.name_it('C2',    rls_test.put('classes',  jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Class 2')));
SELECT rls_test.name_it('Maths', rls_test.put('subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Maths')));
SELECT rls_test.name_it('Art',   rls_test.put('subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Art')));
SELECT rls_test.name_it('CS1', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'class_id', rls_test.id('C1'), 'subject_id', rls_test.id('Maths'))));
SELECT rls_test.name_it('CS2', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'class_id', rls_test.id('C2'), 'subject_id', rls_test.id('Maths'))));
SELECT rls_test.name_it('CS3', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'class_id', rls_test.id('C1'), 'subject_id', rls_test.id('Art'))));
SELECT rls_test.name_it('T1', (SELECT id FROM public.terms WHERE tenant_id = rls_test.id('a') ORDER BY start_date, sequence LIMIT 1));
SELECT rls_test.name_it('Y1', (SELECT academic_year_id FROM public.terms WHERE id = rls_test.id('T1')));
SELECT rls_test.name_it('Y2', rls_test.put('academic_years', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Later year',
         'start_date', '2090-09-01', 'end_date', '2091-07-31')));
SELECT rls_test.name_it('T2', rls_test.put('terms', jsonb_build_object('tenant_id', rls_test.id('a'), 'academic_year_id', rls_test.id('Y2'),
         'name', 'Later term one', 'start_date', '2090-09-01', 'end_date', '2090-12-20', 'sequence', 1)));
SELECT rls_test.name_it('T3', rls_test.put('terms', jsonb_build_object('tenant_id', rls_test.id('a'), 'academic_year_id', rls_test.id('Y2'),
         'name', 'Later term two', 'start_date', '2091-01-05', 'end_date', '2091-03-31', 'sequence', 2)));
SELECT rls_test.name_it('co1',  rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Maths C1 T1', 'class_subject_id', rls_test.id('CS1'), 'term_id', rls_test.id('T1'))));
SELECT rls_test.name_it('co1b', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Maths C1 T2', 'class_subject_id', rls_test.id('CS1'), 'term_id', rls_test.id('T2'))));
SELECT rls_test.name_it('co2',  rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Maths C2 T1', 'class_subject_id', rls_test.id('CS2'), 'term_id', rls_test.id('T1'))));
SELECT rls_test.name_it('co2b', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Maths C2 T2', 'class_subject_id', rls_test.id('CS2'), 'term_id', rls_test.id('T2'))));
SELECT rls_test.name_it('co3',  rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Art C1 T1',   'class_subject_id', rls_test.id('CS3'), 'term_id', rls_test.id('T1'))));
SELECT rls_test.name_it('co3b', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Art C1 T2',   'class_subject_id', rls_test.id('CS3'), 'term_id', rls_test.id('T2'))));
-- t1 teaches CS1 and CS2; t2 teaches CS1 only; t3 teaches nothing; nobody teaches CS3 (Art).
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('a'), 'teacher_id', rls_test.id('t1'), 'class_subject_id', rls_test.id('CS1')));
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('a'), 'teacher_id', rls_test.id('t1'), 'class_subject_id', rls_test.id('CS2')));
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('a'), 'teacher_id', rls_test.id('t2'), 'class_subject_id', rls_test.id('CS1')));
SELECT rls_test.put('enrollments', jsonb_build_object('tenant_id', rls_test.id('a'), 'student_id', rls_test.id('s1'), 'class_id', rls_test.id('C1'), 'academic_year_id', rls_test.id('Y1')));

SELECT rls_test.name_it('cl_b', rls_test.put('classes',  jsonb_build_object('tenant_id', rls_test.id('b'), 'name', 'B class')));
SELECT rls_test.name_it('su_b', rls_test.put('subjects', jsonb_build_object('tenant_id', rls_test.id('b'), 'name', 'B subject')));
SELECT rls_test.name_it('cs_b', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('b'), 'class_id', rls_test.id('cl_b'), 'subject_id', rls_test.id('su_b'))));
SELECT rls_test.name_it('co_b', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('b'), 'class_subject_id', rls_test.id('cs_b'),
         'term_id', (SELECT id FROM public.terms WHERE tenant_id = rls_test.id('b') ORDER BY start_date, sequence LIMIT 1))));
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('b'), 'teacher_id', rls_test.id('bt1'), 'class_subject_id', rls_test.id('cs_b')));
SELECT rls_test.mk('LB', 'b', 'co_b', 'published', 'bt1', interval '1 day');

SELECT rls_test.mkfile('a.pdf',  'a', 'application/pdf');
SELECT rls_test.mkfile('b.docx', 'a', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document');
SELECT rls_test.mkfile('c.png',  'a', 'image/png');
SELECT rls_test.mkfile('d.pdf',  'a', 'application/pdf');

-- LP: published, by t1, in co1: a file, a link, a file, a file (numbers 1..4)
SELECT rls_test.mk('LP', 'a', 'co1', 'published', 't1', interval '5 days');
UPDATE public.lessons SET description = 'About fractions' WHERE id = rls_test.id('LP');
-- LD: draft by t1; LA: archived by t1; LE: published, no materials; LX: draft by t2; LO: published in co2 by t1;
-- LN: published in co3 (Art, nobody teaches it); LR: reusable
SELECT rls_test.mk('LD', 'a', 'co1', 'draft',     't1', interval '4 days');
SELECT rls_test.mk('LA', 'a', 'co1', 'archived',  't1', interval '3 days');
SELECT rls_test.mk('LE', 'a', 'co1', 'published', 't1', interval '2 days');
SELECT rls_test.mk('LX', 'a', 'co1', 'draft',     't2', interval '1 day');
SELECT rls_test.mk('LO', 'a', 'co2', 'published', 't1', interval '1 day');
SELECT rls_test.mk('LN', 'a', 'co3', 'published', 't1', interval '1 day');
UPDATE public.lessons SET is_reusable = true WHERE id = rls_test.id('LP');
\o

SELECT rls_test.put('lesson_materials', jsonb_build_object('tenant_id', rls_test.id('a'), 'lesson_id', rls_test.id('LP'), 'kind', 'pdf',  'file_id', rls_test.id('a.pdf')));
SELECT rls_test.put('lesson_materials', jsonb_build_object('tenant_id', rls_test.id('a'), 'lesson_id', rls_test.id('LP'), 'kind', 'external_video', 'external_url', 'https://youtu.be/abc'));
SELECT rls_test.put('lesson_materials', jsonb_build_object('tenant_id', rls_test.id('a'), 'lesson_id', rls_test.id('LP'), 'kind', 'doc', 'file_id', rls_test.id('b.docx')));
SELECT rls_test.put('lesson_materials', jsonb_build_object('tenant_id', rls_test.id('a'), 'lesson_id', rls_test.id('LP'), 'kind', 'image', 'file_id', rls_test.id('c.png')));
SELECT rls_test.put('lesson_materials', jsonb_build_object('tenant_id', rls_test.id('a'), 'lesson_id', rls_test.id('LD'), 'kind', 'pdf',  'file_id', rls_test.id('d.pdf')));
SELECT rls_test.put('lesson_materials', jsonb_build_object('tenant_id', rls_test.id('a'), 'lesson_id', rls_test.id('LA'), 'kind', 'external_video', 'external_url', 'https://youtu.be/arch'));
SELECT rls_test.put('lesson_materials', jsonb_build_object('tenant_id', rls_test.id('a'), 'lesson_id', rls_test.id('LX'), 'kind', 'pdf',  'file_id', rls_test.id('d.pdf')));
SELECT rls_test.put('lesson_materials', jsonb_build_object('tenant_id', rls_test.id('a'), 'lesson_id', rls_test.id('LN'), 'kind', 'pdf',  'file_id', rls_test.id('d.pdf')));

CREATE TABLE rls_test.snaps (name text PRIMARY KEY, v text);
GRANT ALL ON rls_test.snaps TO service_role, authenticated, anon;
INSERT INTO rls_test.snaps VALUES ('LP', rls_test.snap('LP')), ('LD', rls_test.snap('LD')), ('LA', rls_test.snap('LA')), ('LE', rls_test.snap('LE'));
INSERT INTO rls_test.snaps VALUES ('LP_mats', rls_test.mat_sig('LP')), ('files', rls_test.n_files());

-- ---------------------------------------------------------------------------
-- US-052.1  A copy into a term: a new draft in that term's course
-- ---------------------------------------------------------------------------
SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.is('t1 copies LP into term 2', (rls_test.dup_named('P1', 'LP', 'T2') ->> 'course_id')::text, rls_test.id('co1b')::text);
SELECT rls_test.is('the answer says 4 materials were copied', (SELECT (public.duplicate_lesson(rls_test.id('LP'), rls_test.id('T2')) ->> 'materials_copied')), '4');
-- (that second call made another copy; it is cleaned up below by name P1b)
SELECT rls_test.owner() \gset
SELECT rls_test.name_it('P1b', (SELECT id FROM public.lessons WHERE copied_from_lesson_id = rls_test.id('LP') AND id <> rls_test.id('P1') ORDER BY created_at DESC, id LIMIT 1)) \gset
SELECT rls_test.is('the copy is a draft', rls_test.field('P1', 'status'), 'draft');
SELECT rls_test.is('the copy has no published date', coalesce(rls_test.field('P1', 'published_at'), 'none'), 'none');
SELECT rls_test.is('the copy is in the term 2 course', rls_test.field('P1', 'course_id'), rls_test.id('co1b')::text);
SELECT rls_test.is('the copy belongs to the caller', rls_test.field('P1', 'created_by'), rls_test.id('t1')::text);
SELECT rls_test.is('the copy has the same title', rls_test.field('P1', 'title'), rls_test.field('LP', 'title'));
SELECT rls_test.is('the copy has the same description', rls_test.field('P1', 'description'), 'About fractions');
SELECT rls_test.is('the copy says where it came from', rls_test.field('P1', 'copied_from_lesson_id'), rls_test.id('LP')::text);
SELECT rls_test.is('the copy is in the same school', rls_test.field('P1', 'tenant_id'), rls_test.id('a')::text);
SELECT rls_test.is('the copy is not "reusable" even when the original is', rls_test.field('P1', 'is_reusable'), 'false');

-- ---------------------------------------------------------------------------
-- US-052.2 / US-052.4  The materials are there, in order, pointing at the same files
-- ---------------------------------------------------------------------------
SELECT rls_test.is('the copy has the same materials, kinds, files, links and numbers', rls_test.mat_sig('P1'),
  rls_test.mat_sig('LP'));
SELECT rls_test.is('the materials are numbered 1 to 4', (SELECT string_agg(sort_order::text, ',' ORDER BY sort_order) FROM public.lesson_materials WHERE lesson_id = rls_test.id('P1')), '1,2,3,4');
SELECT rls_test.is('the copy has its own material rows', (SELECT count(*)::text FROM public.lesson_materials WHERE lesson_id = rls_test.id('P1') AND id IN (SELECT id FROM public.lesson_materials WHERE lesson_id = rls_test.id('LP'))), '0');
SELECT rls_test.is('no file was copied (the files table is the same size)', rls_test.n_files(), (SELECT v FROM rls_test.snaps WHERE name = 'files'));
SELECT rls_test.is('the copy uses the same file rows as the original', (SELECT count(*)::text FROM public.lesson_materials m WHERE m.lesson_id = rls_test.id('P1') AND m.file_id IN (SELECT file_id FROM public.lesson_materials WHERE lesson_id = rls_test.id('LP'))), '3');
SELECT rls_test.is('the original is unchanged', rls_test.snap('LP'), (SELECT v FROM rls_test.snaps WHERE name = 'LP'));
SELECT rls_test.is('the original still points at nothing', coalesce(rls_test.field('LP', 'copied_from_lesson_id'), 'none'), 'none');
SELECT rls_test.is('the original is still published', rls_test.field('LP', 'status'), 'published');
SELECT rls_test.is('the original is still reusable', rls_test.field('LP', 'is_reusable'), 'true');

-- Who sees the copy: its author only (it is a draft)
SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.is('the author sees the copy', rls_test.sees('P1'), 'yes');
SELECT rls_test.act('t2', 'a', '["teacher"]') \gset
SELECT rls_test.is('another teacher of the class does not see the draft copy', rls_test.sees('P1'), 'no');
SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.is('a student does not see the draft copy', rls_test.sees('P1'), 'no');

-- ---------------------------------------------------------------------------
-- What can be copied: drafts and archived lessons by their author, no materials, a course instead of a term
-- ---------------------------------------------------------------------------
SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.is('the author copies their own draft', (rls_test.dup_named('D1', 'LD', 'T2') ->> 'materials_copied'), '1');
SELECT rls_test.is('the author copies their own archived lesson', (rls_test.dup_named('A1', 'LA', 'T2') ->> 'materials_copied'), '1');
SELECT rls_test.is('a lesson with no materials copies with none', (rls_test.dup_named('E1', 'LE', 'T2') ->> 'materials_copied'), '0');
SELECT rls_test.is('a copy into another class (given as a course) works', (rls_test.dup_named('O1', 'LO', NULL, 'co2b') ->> 'course_id'), rls_test.id('co2b')::text);
SELECT rls_test.is('a copy into the same course (a course given) works', (rls_test.dup_named('S1', 'LP', NULL, 'co1') ->> 'course_id'), rls_test.id('co1')::text);
SELECT rls_test.owner() \gset
SELECT rls_test.is('copies of an archived lesson are drafts', rls_test.field('A1', 'status'), 'draft');
SELECT rls_test.is('copies of a draft are drafts', rls_test.field('D1', 'status'), 'draft');
SELECT rls_test.is('a copy of a lesson with a link keeps the link', rls_test.mat_sig('A1'), rls_test.mat_sig('LA'));
SELECT rls_test.is('copying twice makes two drafts', (SELECT count(*)::text FROM public.lessons WHERE copied_from_lesson_id = rls_test.id('LP')), '3');
SELECT rls_test.is('the other originals are unchanged', (rls_test.snap('LD') = (SELECT v FROM rls_test.snaps WHERE name='LD') AND rls_test.snap('LA') = (SELECT v FROM rls_test.snaps WHERE name='LA') AND rls_test.snap('LE') = (SELECT v FROM rls_test.snaps WHERE name='LE'))::text, 'true');

-- ---------------------------------------------------------------------------
-- A second teacher: may copy a published lesson of the class into their own course, not another's draft
-- ---------------------------------------------------------------------------
SELECT rls_test.act('t2', 'a', '["teacher"]') \gset
SELECT rls_test.is('a second teacher copies a published lesson', (rls_test.dup_named('P2', 'LP', 'T2') ->> 'course_id'), rls_test.id('co1b')::text);
SELECT rls_test.refused('a second teacher cannot copy another teacher''s draft', rls_test.dup_sql('LD', 'T2'), 'lesson_not_found');
SELECT rls_test.owner() \gset
SELECT rls_test.is('the second teacher owns their copy', rls_test.field('P2', 'created_by'), rls_test.id('t2')::text);
SELECT rls_test.is('the second teacher''s copy is a draft', rls_test.field('P2', 'status'), 'draft');

-- ---------------------------------------------------------------------------
-- US-052.3  Only a teacher assigned to the target course may copy into it
-- ---------------------------------------------------------------------------
SELECT rls_test.act('t2', 'a', '["teacher"]') \gset
SELECT rls_test.refused('a teacher not assigned to the target class is refused (course)', rls_test.dup_sql('LP', NULL, 'co2b'), 'not_assigned');
SELECT rls_test.refused('a teacher not assigned to the target class is refused (term of a class they can read from)', rls_test.dup_sql('LP', NULL, 'co2'), 'not_assigned');
SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.refused('a copy into a class nobody teaches is refused', rls_test.dup_sql('LP', NULL, 'co3b'), 'not_assigned');
SELECT rls_test.refused('a term with no course for this class and subject is refused', rls_test.dup_sql('LP', 'T3'), 'no_course_in_term');
SELECT rls_test.refused('a course of another school is refused', rls_test.dup_sql('LP', NULL, 'co_b'), 'not_assigned');
SELECT rls_test.act('t3', 'a', '["teacher"]') \gset
SELECT rls_test.refused('an unassigned teacher cannot copy a published lesson', rls_test.dup_sql('LP', 'T2'), 'lesson_not_found');
SELECT rls_test.refused('an unassigned teacher cannot copy into a course', rls_test.dup_sql('LP', NULL, 'co1b'), 'lesson_not_found');
SELECT rls_test.refused('an unassigned teacher cannot copy a draft', rls_test.dup_sql('LD', 'T2'), 'lesson_not_found');

-- An author who has lost the assignment to the target course
SELECT rls_test.owner() \gset
DELETE FROM public.teacher_assignments WHERE teacher_id = rls_test.id('t1') AND class_subject_id = rls_test.id('CS2');
SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.refused('an author no longer assigned to the target class is refused', rls_test.dup_sql('LP', NULL, 'co2b'), 'not_assigned');
SELECT rls_test.refused('an author no longer assigned cannot copy that class''s lesson either', rls_test.dup_sql('LO', 'T2'), 'not_assigned');
SELECT rls_test.owner() \gset
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('a'), 'teacher_id', rls_test.id('t1'), 'class_subject_id', rls_test.id('CS2')));

-- Other people
SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.refused('a student cannot copy a lesson', rls_test.dup_sql('LP', 'T2'));
SELECT rls_test.act('adm', 'a', '["school_admin"]') \gset
SELECT rls_test.refused('a school admin who is not a teacher cannot copy a lesson', rls_test.dup_sql('LP', 'T2'));
SELECT rls_test.act('t1', 'a', '["student"]') \gset
SELECT rls_test.refused('a token without the teacher role is refused', rls_test.dup_sql('LP', 'T2'));
SELECT rls_test.act('bt1', 'b', '["teacher"]') \gset
SELECT rls_test.refused('a teacher of another school cannot copy this school''s lesson', rls_test.dup_sql('LP', 'T2'), 'lesson_not_found');
SELECT rls_test.anon_caller() \gset
SELECT rls_test.refused('an anonymous caller is refused', rls_test.dup_sql('LP', 'T2'));

-- Bad input
SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.refused('neither a term nor a course is refused', rls_test.dup_sql('LP'), 'invalid_input');
SELECT rls_test.refused('both a term and a course is refused', rls_test.dup_sql('LP', 'T2', 'co1b'), 'invalid_input');
SELECT rls_test.refused('no lesson is refused', 'SELECT public.duplicate_lesson(NULL, ''' || rls_test.id('T2') || ''', NULL)', 'invalid_input');
SELECT rls_test.refused('a lesson that does not exist is refused', 'SELECT public.duplicate_lesson(gen_random_uuid(), ''' || rls_test.id('T2') || ''', NULL)', 'lesson_not_found');
SELECT rls_test.refused('a lesson of another school is refused', rls_test.dup_sql('LB', 'T2'), 'lesson_not_found');
SELECT rls_test.refused('a term that does not exist is refused', 'SELECT public.duplicate_lesson(''' || rls_test.id('LP') || ''', gen_random_uuid(), NULL)', 'no_course_in_term');

-- Nothing was made by the refused calls
SELECT rls_test.owner() \gset
SELECT rls_test.is('the refused calls made no lessons', (SELECT count(*)::text FROM public.lessons WHERE copied_from_lesson_id IS NOT NULL), '8');

-- ---------------------------------------------------------------------------
-- Only duplicate_lesson() sets where a lesson came from
-- ---------------------------------------------------------------------------
SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.refused('a teacher cannot insert a lesson with copied_from set',
  format('INSERT INTO public.lessons (tenant_id, course_id, title, status, created_by, copied_from_lesson_id) VALUES (%L, %L, ''x'', ''draft'', %L, %L)',
         rls_test.id('a'), rls_test.id('co1'), rls_test.id('t1'), rls_test.id('LP')), 'duplicate_lesson');
SELECT rls_test.refused('a teacher cannot change copied_from on their copy',
  format('UPDATE public.lessons SET copied_from_lesson_id = %L WHERE id = %L', rls_test.id('LE'), rls_test.id('P1')), 'cannot be changed');
SELECT rls_test.refused('a teacher cannot clear copied_from on their copy',
  format('UPDATE public.lessons SET copied_from_lesson_id = NULL WHERE id = %L', rls_test.id('P1')), 'cannot be changed');
SELECT rls_test.is('a teacher can still edit the copy''s title', rls_test.rows(format('UPDATE public.lessons SET title = ''Renamed'' WHERE id = %L', rls_test.id('P1'))), '1');
SELECT rls_test.is('and the copy still says where it came from', rls_test.field('P1', 'copied_from_lesson_id'), rls_test.id('LP')::text);
SELECT rls_test.is('a teacher can insert an ordinary lesson (the guard is only about copied_from)', rls_test.rows(
  format('INSERT INTO public.lessons (tenant_id, course_id, title, status, created_by) VALUES (%L, %L, ''plain'', ''draft'', %L)', rls_test.id('a'), rls_test.id('co1'), rls_test.id('t1'))), '1');

-- ---------------------------------------------------------------------------
-- The copy lives its own life (US-052.2 / .4)
-- ---------------------------------------------------------------------------
SELECT rls_test.is('a teacher can remove a material from the copy', rls_test.rows(
  format('DELETE FROM public.lesson_materials WHERE lesson_id = %L AND kind = ''external_video''', rls_test.id('P1'))), '1');
SELECT rls_test.owner() \gset
SELECT rls_test.is('the original keeps all its materials', rls_test.mat_sig('LP'), (SELECT v FROM rls_test.snaps WHERE name = 'LP_mats'));
SELECT rls_test.refused('a file that a material still uses cannot be deleted (the copy and the original share it)',
  format('DELETE FROM public.files WHERE id = %L', rls_test.id('a.pdf')), 'violates foreign key');
DELETE FROM public.lesson_materials WHERE lesson_id = rls_test.id('LP') AND file_id = rls_test.id('a.pdf');
SELECT rls_test.refused('still used by the copies: the file cannot be deleted after the original''s material is gone',
  format('DELETE FROM public.files WHERE id = %L', rls_test.id('a.pdf')), 'violates foreign key');
SELECT rls_test.is('deleting the original lesson leaves the copy', (SELECT count(*)::text FROM (SELECT 1 FROM public.lessons WHERE id = rls_test.id('P2')) q), '1');
DELETE FROM public.lesson_materials WHERE lesson_id = rls_test.id('LP');
DELETE FROM public.lessons WHERE id = rls_test.id('LP');
SELECT rls_test.is('the copy is still there after the original is deleted', (SELECT count(*)::text FROM public.lessons WHERE id = rls_test.id('P2')), '1');
SELECT rls_test.is('and no longer points at the original', coalesce(rls_test.field('P2', 'copied_from_lesson_id'), 'none'), 'none');
SELECT rls_test.is('and keeps its materials', (SELECT count(*)::text FROM public.lesson_materials WHERE lesson_id = rls_test.id('P2')), '4');

-- ---------------------------------------------------------------------------
-- All or nothing: if a material cannot be copied, no lesson is left behind
-- ---------------------------------------------------------------------------
-- LN's file is later turned into a video file: attaching it to a new lesson is refused by the materials rules,
-- while the old row (made earlier) stays.
SELECT rls_test.mkfile('v.mp4', 'a', 'video/mp4');
INSERT INTO rls_test.snaps VALUES ('lessons', rls_test.n_lessons());
ALTER TABLE public.lesson_materials DISABLE TRIGGER USER;
INSERT INTO public.lesson_materials (tenant_id, lesson_id, kind, file_id)
  VALUES (rls_test.id('a'), rls_test.id('LE'), 'pdf', rls_test.id('v.mp4'));
ALTER TABLE public.lesson_materials ENABLE TRIGGER USER;
SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.refused('a material that cannot be copied stops the whole copy', rls_test.dup_sql('LE', 'T2'));
SELECT rls_test.owner() \gset
SELECT rls_test.is('and leaves no lesson behind', rls_test.n_lessons(), (SELECT v FROM rls_test.snaps WHERE name = 'lessons'));

-- ---------------------------------------------------------------------------
-- Who may run it
-- ---------------------------------------------------------------------------
SELECT rls_test.is('anon cannot run duplicate_lesson', has_function_privilege('anon', 'public.duplicate_lesson(uuid, uuid, uuid)', 'EXECUTE')::text, 'false');
SELECT rls_test.is('signed-in users can run duplicate_lesson', has_function_privilege('authenticated', 'public.duplicate_lesson(uuid, uuid, uuid)', 'EXECUTE')::text, 'true');
SELECT rls_test.is('duplicate_lesson is a definer function with an empty search path', (SELECT (p.prosecdef AND 'search_path=""' = ANY (p.proconfig))::text FROM pg_proc p WHERE p.oid = 'public.duplicate_lesson(uuid, uuid, uuid)'::regprocedure), 'true');

\echo 0052 duplicate lesson tests passed
ROLLBACK;