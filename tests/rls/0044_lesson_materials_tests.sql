-- Tests for 0044 (US-046): lesson materials. Files and video links are attached to a lesson in order.
-- Run on a database with 0001-0044 applied; rolled back at the end.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f tests/rls/0044_lesson_materials_tests.sql
-- Each check prints "ok - ..."; the first failure stops the script with "FAIL - ...".
--
-- What is checked, by task:
--   US-046.1  the bucket (types, size limit, private); allowed files save; wrong type and video files are refused;
--             only the lesson's teachers can attach
--   US-046.3  materials are numbered in the order saved; reordering; a new one goes last; bad orders are refused
--   US-046.4  video links: https from YouTube, Vimeo or Google Drive only
--   the list: in order, paged, and only what the caller may see (students: published lessons of their class)
-- US-046.2 (image sizes) is not here: image transformations need the Supabase Pro plan.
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


-- ---------------------------------------------------------------------------
-- Helpers for materials
-- ---------------------------------------------------------------------------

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

GRANT USAGE ON SCHEMA rls_test TO service_role, authenticated, anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rls_test TO service_role, authenticated, anon;
GRANT SELECT ON rls_test.ids TO service_role, authenticated, anon;

-- ---------------------------------------------------------------------------
-- Two schools, created the way the platform creates them
--   A: teachers t1 (author) and t2 (also teaches Class 1 Maths), t3 (teaches nothing), school admin adm;
--      students s1 (Class 1) and s2 (Class 2, so not in this lesson's class)
--   B: teacher bt1
-- Lessons: LP (published, by t1) and LD (draft, by t1), both in co1 = Class 1 Maths.
-- ---------------------------------------------------------------------------

INSERT INTO auth.users (id, email) VALUES
  ('f4600000-0a46-4a46-8a46-000000000001', 'pa46@test'),
  ('a4600000-0a46-4a46-8a46-000000000001', 'adm-a@test'),
  ('a4600000-0a46-4a46-8a46-000000000011', 't1-a@test'),
  ('a4600000-0a46-4a46-8a46-000000000012', 't2-a@test'),
  ('a4600000-0a46-4a46-8a46-000000000013', 't3-a@test'),
  ('a4600000-0a46-4a46-8a46-000000000021', 's1-a@test'),
  ('a4600000-0a46-4a46-8a46-000000000022', 's2-a@test'),
  ('b4600000-0a46-4a46-8a46-000000000002', 'bt1-b@test');
INSERT INTO public.platform_admins (id, full_name, email, is_active)
VALUES ('f4600000-0a46-4a46-8a46-000000000001', 'PA', 'pa46@test', true);

SET LOCAL ROLE service_role;
SELECT public.provision_tenant('School A', 't46-a', 'Ama', 'ama@t46a.test', 'f4600000-0a46-4a46-8a46-000000000001');
SELECT public.provision_tenant('School B', 't46-b', 'Bo',  'bo@t46b.test',  'f4600000-0a46-4a46-8a46-000000000001');
RESET ROLE;

INSERT INTO rls_test.ids SELECT 'a', id FROM public.tenants WHERE subdomain = 't46-a';
INSERT INTO rls_test.ids SELECT 'b', id FROM public.tenants WHERE subdomain = 't46-b';
INSERT INTO rls_test.ids VALUES
  ('adm', 'a4600000-0a46-4a46-8a46-000000000001'), ('t1', 'a4600000-0a46-4a46-8a46-000000000011'),
  ('t2', 'a4600000-0a46-4a46-8a46-000000000012'),  ('t3', 'a4600000-0a46-4a46-8a46-000000000013'),
  ('s1', 'a4600000-0a46-4a46-8a46-000000000021'),  ('s2', 'a4600000-0a46-4a46-8a46-000000000022'),
  ('bt1', 'b4600000-0a46-4a46-8a46-000000000002');

INSERT INTO public.profiles (id, tenant_id, full_name, email)
SELECT u.id, CASE WHEN u.id::text LIKE 'a%' THEN rls_test.id('a') ELSE rls_test.id('b') END, u.email, u.email
FROM auth.users u WHERE u.id::text ~ '^[ab]4600000-0a46-4a46-8a46-'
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
SELECT rls_test.name_it('C1',    rls_test.put('classes',  jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Class 1')));
SELECT rls_test.name_it('C2',    rls_test.put('classes',  jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Class 2')));
SELECT rls_test.name_it('Maths', rls_test.put('subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Maths')));
SELECT rls_test.name_it('CS1', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('a'), 'class_id', rls_test.id('C1'), 'subject_id', rls_test.id('Maths'))));
SELECT rls_test.name_it('T1', (SELECT id FROM public.terms WHERE tenant_id = rls_test.id('a') ORDER BY start_date, sequence LIMIT 1));
SELECT rls_test.name_it('Y1', (SELECT academic_year_id FROM public.terms WHERE id = rls_test.id('T1')));
SELECT rls_test.name_it('co1', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('a'), 'name', 'Maths C1 T1', 'class_subject_id', rls_test.id('CS1'), 'term_id', rls_test.id('T1'))));
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('a'), 'teacher_id', rls_test.id('t1'), 'class_subject_id', rls_test.id('CS1')));
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('a'), 'teacher_id', rls_test.id('t2'), 'class_subject_id', rls_test.id('CS1')));
SELECT rls_test.put('enrollments', jsonb_build_object('tenant_id', rls_test.id('a'), 'student_id', rls_test.id('s1'), 'class_id', rls_test.id('C1'), 'academic_year_id', rls_test.id('Y1')));
SELECT rls_test.put('enrollments', jsonb_build_object('tenant_id', rls_test.id('a'), 'student_id', rls_test.id('s2'), 'class_id', rls_test.id('C2'), 'academic_year_id', rls_test.id('Y1')));
SELECT rls_test.mk('LP', 'a', 'co1', 'published', 't1', interval '2 days');
SELECT rls_test.mk('LD', 'a', 'co1', 'draft',     't1', interval '1 day');

SELECT rls_test.name_it('cl_b', rls_test.put('classes',  jsonb_build_object('tenant_id', rls_test.id('b'), 'name', 'B class')));
SELECT rls_test.name_it('su_b', rls_test.put('subjects', jsonb_build_object('tenant_id', rls_test.id('b'), 'name', 'B subject')));
SELECT rls_test.name_it('cs_b', rls_test.put('class_subjects', jsonb_build_object('tenant_id', rls_test.id('b'), 'class_id', rls_test.id('cl_b'), 'subject_id', rls_test.id('su_b'))));
SELECT rls_test.name_it('co_b', rls_test.put('courses', jsonb_build_object('tenant_id', rls_test.id('b'), 'class_subject_id', rls_test.id('cs_b'),
         'term_id', (SELECT id FROM public.terms WHERE tenant_id = rls_test.id('b') ORDER BY start_date, sequence LIMIT 1))));
SELECT rls_test.put('teacher_assignments', jsonb_build_object('tenant_id', rls_test.id('b'), 'teacher_id', rls_test.id('bt1'), 'class_subject_id', rls_test.id('cs_b')));
SELECT rls_test.mk('LB', 'b', 'co_b', 'published', 'bt1', interval '1 day');

-- Files, made the way the upload helper makes them (one row per uploaded file).
SELECT rls_test.mkfile('a.pdf',  'a', 'application/pdf');
SELECT rls_test.mkfile('b.docx', 'a', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document');
SELECT rls_test.mkfile('c.doc',  'a', 'application/msword');
SELECT rls_test.mkfile('d.pptx', 'a', 'application/vnd.openxmlformats-officedocument.presentationml.presentation');
SELECT rls_test.mkfile('e.jpg',  'a', 'image/jpeg');
SELECT rls_test.mkfile('f.png',  'a', 'image/png');
SELECT rls_test.mkfile('g.webp', 'a', 'image/webp');
SELECT rls_test.mkfile('h.mp4',  'a', 'video/mp4');
SELECT rls_test.mkfile('i.mov',  'a', 'video/quicktime');
SELECT rls_test.mkfile('j.svg',  'a', 'image/svg+xml');
SELECT rls_test.mkfile('k.zip',  'a', 'application/zip');
SELECT rls_test.mkfile('l.html', 'a', 'text/html');
SELECT rls_test.mkfile('m.pdf',  'a', 'application/pdf');
SELECT rls_test.mkfile('n.pdf',  'a', 'application/pdf');
SELECT rls_test.mkfile('o.pdf',  'a', 'application/pdf');
SELECT rls_test.mkfile('p.pdf',  'a', 'application/pdf');
SELECT rls_test.mkfile('q.pdf',  'a', 'application/pdf');
SELECT rls_test.mkfile('sub.pdf', 'a', 'application/pdf', 'submissions');
SELECT rls_test.mkfile('fb.pdf', 'b', 'application/pdf');
\o

-- ---------------------------------------------------------------------------
-- US-046.1  Files: PDF, Word, PowerPoint and images only; a size limit on the bucket; videos refused
-- ---------------------------------------------------------------------------

-- The bucket settings are read as the table owner: signed-in users cannot read storage.buckets.
SELECT rls_test.owner() \gset

SELECT rls_test.is('the bucket accepts exactly PDF, JPEG, PNG, WebP, Word and PowerPoint files',
  (SELECT string_agg(t, ',' ORDER BY t) FROM storage.buckets b, unnest(b.allowed_mime_types) t WHERE b.id = 'tenant-files'),
  'application/msword,application/pdf,application/vnd.openxmlformats-officedocument.presentationml.presentation,application/vnd.openxmlformats-officedocument.wordprocessingml.document,image/jpeg,image/png,image/webp');
SELECT rls_test.is('the bucket accepts no video type',
  (SELECT count(*)::text FROM storage.buckets b, unnest(b.allowed_mime_types) t WHERE b.id = 'tenant-files' AND t LIKE 'video/%'), '0');
SELECT rls_test.is('the bucket has a size limit of 10 MB', (SELECT file_size_limit::text FROM storage.buckets WHERE id = 'tenant-files'), '10485760');
SELECT rls_test.is('the bucket is private', (SELECT public::text FROM storage.buckets WHERE id = 'tenant-files'), 'false');

SELECT rls_test.act('t1', 'a', '["teacher"]') \gset

SELECT rls_test.is('a PDF can be attached',   rls_test.rows(rls_test.ins_sql('LP', 'pdf',   'a.pdf')),  '1');
SELECT rls_test.is('a Word .docx can be attached', rls_test.rows(rls_test.ins_sql('LP', 'doc', 'b.docx')), '1');
SELECT rls_test.is('a Word .doc can be attached',  rls_test.rows(rls_test.ins_sql('LP', 'doc', 'c.doc')),  '1');
SELECT rls_test.is('a PowerPoint file can be attached', rls_test.rows(rls_test.ins_sql('LP', 'doc', 'd.pptx')), '1');
SELECT rls_test.is('a JPEG image can be attached', rls_test.rows(rls_test.ins_sql('LP', 'image', 'e.jpg')),  '1');
SELECT rls_test.is('a PNG image can be attached',  rls_test.rows(rls_test.ins_sql('LP', 'image', 'f.png')),  '1');
SELECT rls_test.is('a WebP image can be attached', rls_test.rows(rls_test.ins_sql('LP', 'image', 'g.webp')), '1');

SELECT rls_test.refused('a video file is refused as a PDF',      rls_test.ins_sql('LP', 'pdf',   'h.mp4'), 'material_type');
SELECT rls_test.refused('a video file is refused as an image',   rls_test.ins_sql('LP', 'image', 'h.mp4'), 'material_type');
SELECT rls_test.refused('a video file is refused as a document', rls_test.ins_sql('LP', 'doc',   'i.mov'), 'material_type');
SELECT rls_test.refused('a video file cannot be passed off as a video link', rls_test.ins_sql('LP', 'external_video', 'h.mp4'), 'material_type');
SELECT rls_test.refused('an SVG image is refused',  rls_test.ins_sql('LP', 'image', 'j.svg'), 'material_type');
SELECT rls_test.refused('a zip file is refused',    rls_test.ins_sql('LP', 'doc',   'k.zip'), 'material_type');
SELECT rls_test.refused('an HTML file is refused',  rls_test.ins_sql('LP', 'doc',   'l.html'), 'material_type');
SELECT rls_test.refused('a PDF cannot be saved as an image', rls_test.ins_sql('LP', 'image', 'm.pdf'), 'material_kind');
SELECT rls_test.refused('an image cannot be saved as a PDF', rls_test.ins_sql('LP', 'pdf',   'e.jpg'), 'material_kind');
SELECT rls_test.refused('a Word file cannot be saved as an image', rls_test.ins_sql('LP', 'image', 'b.docx'), 'material_kind');
SELECT rls_test.refused('a file saved with the kind "video" is refused', rls_test.ins_sql('LP', 'video', 'm.pdf'), 'material_kind');
SELECT rls_test.refused('a link saved with an unknown kind is refused', rls_test.ins_sql('LP', 'video', NULL, 'https://youtu.be/abc'), 'lesson_materials');
SELECT rls_test.refused('a student''s submission file cannot be a material', rls_test.ins_sql('LP', 'pdf', 'sub.pdf'), 'submission file');
SELECT rls_test.refused('another school''s file cannot be attached', rls_test.ins_sql('LP', 'pdf', 'fb.pdf'), 'foreign key');
SELECT rls_test.refused('a material needs a file or a link, not both',
  format('INSERT INTO public.lesson_materials (tenant_id, lesson_id, kind, file_id, external_url) VALUES (%L, %L, ''pdf'', %L, ''https://youtu.be/abc'')',
         rls_test.id('a'), rls_test.id('LP'), rls_test.id('m.pdf')), 'lesson_materials');
SELECT rls_test.refused('changing a saved material to the wrong kind is refused',
  format('UPDATE public.lesson_materials SET kind = ''image'' WHERE id = %L', (rls_test.mids('LP'))[1]), 'material_kind');

SELECT rls_test.is('nothing refused was saved', rls_test.numbers('LP'), '1,2,3,4,5,6,7');

-- Who may attach
SELECT rls_test.act('t3', 'a', '["teacher"]') \gset
SELECT rls_test.refused('an unassigned teacher cannot attach a file to the lesson', rls_test.ins_sql('LP', 'pdf', 'm.pdf'), 'row-level security');
SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.refused('a student cannot attach a file', rls_test.ins_sql('LP', 'pdf', 'm.pdf'));
SELECT rls_test.act('bt1', 'b', '["teacher"]') \gset
SELECT rls_test.refused('a teacher of another school cannot attach a file to this school''s lesson', rls_test.ins_sql('LP', 'pdf', 'm.pdf'), 'row-level security');
SELECT rls_test.refused('...nor use the school id of their own school', rls_test.ins_sql('LP', 'pdf', 'm.pdf', NULL, 'b'));

SELECT rls_test.act('t2', 'a', '["teacher"]') \gset
SELECT rls_test.is('another teacher of the course can attach a file to a published lesson', rls_test.rows(rls_test.ins_sql('LP', 'pdf', 'm.pdf')), '1');
SELECT rls_test.refused('...but not to the author''s draft', rls_test.ins_sql('LD', 'pdf', 'n.pdf'), 'row-level security');
SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.is('the author attaches files to their draft', rls_test.rows(rls_test.ins_sql('LD', 'pdf', 'n.pdf')) || rls_test.rows(rls_test.ins_sql('LD', 'pdf', 'o.pdf')), '11');

-- ---------------------------------------------------------------------------
-- US-046.4  Video links: https, from YouTube, Vimeo or Google Drive
--   The same cases as lib/lessons/video-link.ts, which gives the clear message in the app.
-- ---------------------------------------------------------------------------

SELECT rls_test.is('a YouTube link is saved',        rls_test.rows(rls_test.ins_sql('LP', 'external_video', NULL, 'https://www.youtube.com/watch?v=dQw4w9WgXcQ')), '1');
SELECT rls_test.is('a youtu.be link is saved',       rls_test.rows(rls_test.ins_sql('LP', 'external_video', NULL, 'https://youtu.be/dQw4w9WgXcQ')), '1');
SELECT rls_test.is('a mobile YouTube link is saved', rls_test.rows(rls_test.ins_sql('LP', 'external_video', NULL, 'https://m.youtube.com/watch?v=abc')), '1');
SELECT rls_test.is('a YouTube embed link is saved',  rls_test.rows(rls_test.ins_sql('LP', 'external_video', NULL, 'https://www.youtube-nocookie.com/embed/abc')), '1');
SELECT rls_test.is('a Vimeo link is saved',          rls_test.rows(rls_test.ins_sql('LP', 'external_video', NULL, 'https://vimeo.com/123456789')), '1');
SELECT rls_test.is('a Vimeo player link is saved',   rls_test.rows(rls_test.ins_sql('LP', 'external_video', NULL, 'https://player.vimeo.com/video/123456789')), '1');
SELECT rls_test.is('a Google Drive link is saved',   rls_test.rows(rls_test.ins_sql('LP', 'external_video', NULL, 'https://drive.google.com/file/d/1AbC/view')), '1');
SELECT rls_test.is('a link with a query and no path is saved', rls_test.rows(rls_test.ins_sql('LD', 'external_video', NULL, 'https://vimeo.com/?v=1')), '1');

SELECT rls_test.refused('http is refused',          rls_test.ins_sql('LP', 'external_video', NULL, 'http://www.youtube.com/watch?v=abc'), 'lesson_materials_video_link_ok');
SELECT rls_test.refused('javascript: is refused',   rls_test.ins_sql('LP', 'external_video', NULL, 'javascript:alert(1)'), 'lesson_materials_video_link_ok');
SELECT rls_test.refused('ftp is refused',           rls_test.ins_sql('LP', 'external_video', NULL, 'ftp://youtube.com/x'), 'lesson_materials_video_link_ok');
SELECT rls_test.refused('data: is refused',         rls_test.ins_sql('LP', 'external_video', NULL, 'data:text/html,<script>alert(1)</script>'), 'lesson_materials_video_link_ok');
SELECT rls_test.refused('another site is refused',  rls_test.ins_sql('LP', 'external_video', NULL, 'https://example.com/video'), 'lesson_materials_video_link_ok');
SELECT rls_test.refused('a path that names an allowed site is refused', rls_test.ins_sql('LP', 'external_video', NULL, 'https://evil.com/youtube.com/watch?v=abc'), 'lesson_materials_video_link_ok');
SELECT rls_test.refused('a look-alike host is refused', rls_test.ins_sql('LP', 'external_video', NULL, 'https://youtube.com.evil.com/watch?v=abc'), 'lesson_materials_video_link_ok');
SELECT rls_test.refused('a host that only ends like an allowed one is refused', rls_test.ins_sql('LP', 'external_video', NULL, 'https://notyoutube.com/watch?v=abc'), 'lesson_materials_video_link_ok');
SELECT rls_test.refused('another Google site is refused', rls_test.ins_sql('LP', 'external_video', NULL, 'https://docs.google.com/document/d/1/edit'), 'lesson_materials_video_link_ok');
SELECT rls_test.refused('a user name that hides another site is refused', rls_test.ins_sql('LP', 'external_video', NULL, 'https://www.youtube.com@evil.com/watch'), 'lesson_materials_video_link_ok');
SELECT rls_test.refused('a user name and password are refused', rls_test.ins_sql('LP', 'external_video', NULL, 'https://user:pw@www.youtube.com/watch?v=abc'), 'lesson_materials_video_link_ok');
SELECT rls_test.refused('a custom port is refused', rls_test.ins_sql('LP', 'external_video', NULL, 'https://www.youtube.com:8443/watch?v=abc'), 'lesson_materials_video_link_ok');
SELECT rls_test.refused('a site''s front page is refused', rls_test.ins_sql('LP', 'external_video', NULL, 'https://www.youtube.com/'), 'lesson_materials_video_link_ok');
SELECT rls_test.refused('a link with no path at all is refused', rls_test.ins_sql('LP', 'external_video', NULL, 'https://vimeo.com'), 'lesson_materials_video_link_ok');
SELECT rls_test.refused('a front page with only a fragment is refused', rls_test.ins_sql('LP', 'external_video', NULL, 'https://vimeo.com/#top'), 'lesson_materials_video_link_ok');
SELECT rls_test.refused('a link with a space is refused', rls_test.ins_sql('LP', 'external_video', NULL, 'https://www.youtube.com/watch?v=a b'), 'lesson_materials_video_link_ok');
SELECT rls_test.refused('a link with a line break is refused', rls_test.ins_sql('LP', 'external_video', NULL, E'https://www.youtube.com/watch?v=a\nb'), 'lesson_materials_video_link_ok');
SELECT rls_test.refused('a link that is too long is refused', rls_test.ins_sql('LP', 'external_video', NULL, 'https://www.youtube.com/watch?v=' || repeat('a', 3000)), 'lesson_materials_video_link_ok');
SELECT rls_test.refused('a pasted markdown link is refused', rls_test.ins_sql('LP', 'external_video', NULL, '[www.youtube.com/watch?v=abc](https://www.youtube.com/watch?v=abc)'), 'lesson_materials_video_link_ok');
SELECT rls_test.refused('a video link must be saved as external_video, not as a PDF', rls_test.ins_sql('LP', 'pdf', NULL, 'https://youtu.be/abc'), 'lesson_materials');
SELECT rls_test.refused('changing a saved link to a bad one is refused',
  format('UPDATE public.lesson_materials SET external_url = ''https://example.com/x'' WHERE id = %L', (SELECT id FROM public.lesson_materials WHERE external_url = 'https://youtu.be/dQw4w9WgXcQ')),
  'lesson_materials_video_link_ok');

SELECT rls_test.act('t3', 'a', '["teacher"]') \gset
SELECT rls_test.refused('an unassigned teacher cannot attach a video link', rls_test.ins_sql('LP', 'external_video', NULL, 'https://youtu.be/zzz'), 'row-level security');
SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.refused('a student cannot attach a video link', rls_test.ins_sql('LP', 'external_video', NULL, 'https://youtu.be/zzz'));

-- ---------------------------------------------------------------------------
-- US-046.3  Materials are saved in order
--   LP now has: a.pdf b.docx c.doc d.pptx e.jpg f.png g.webp, m.pdf (t2), and the seven links. LD: n.pdf o.pdf and one link.
-- ---------------------------------------------------------------------------

SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.is('materials are listed in the order they were saved',
  rls_test.order_of('LP'),
  'a.pdf,b.docx,c.doc,d.pptx,e.jpg,f.png,g.webp,m.pdf,watch?v=dQw4w9WgXcQ,dQw4w9WgXcQ,watch?v=abc,embed/abc,123456789,video/123456789,file/d/1AbC/view');
SELECT rls_test.is('...numbered 1, 2, 3... without gaps', rls_test.numbers('LP'), '1,2,3,4,5,6,7,8,9,10,11,12,13,14,15');
SELECT rls_test.is('every lesson is numbered on its own', rls_test.numbers('LD'), '1,2,3');

SELECT rls_test.refused('two materials cannot share a number',
  format('UPDATE public.lesson_materials SET sort_order = 1 WHERE id = %L', (rls_test.mids('LP'))[2]), 'lesson_materials_order_key');
SELECT rls_test.refused('a number already used cannot be given to a new material',
  format('INSERT INTO public.lesson_materials (tenant_id, lesson_id, kind, file_id, sort_order) VALUES (%L, %L, ''pdf'', %L, 3)',
         rls_test.id('a'), rls_test.id('LP'), rls_test.id('p.pdf')), 'lesson_materials_order_key');

SELECT rls_test.order_of('LP') AS before_order \gset
SELECT rls_test.is('the teacher puts a lesson''s materials in a new order (all 15 are renumbered)',
  public.reorder_lesson_materials(rls_test.id('LP'), rls_test.reversed('LP'))::text, '15');
SELECT rls_test.is('...and the list follows the new order',
  rls_test.order_of('LP'),
  'file/d/1AbC/view,video/123456789,123456789,embed/abc,watch?v=abc,dQw4w9WgXcQ,watch?v=dQw4w9WgXcQ,m.pdf,g.webp,f.png,e.jpg,d.pptx,c.doc,b.docx,a.pdf');
SELECT rls_test.is('...with numbers 1 to 15 again', rls_test.numbers('LP'), '1,2,3,4,5,6,7,8,9,10,11,12,13,14,15');
SELECT rls_test.is('reordering one lesson leaves another lesson alone', rls_test.order_of('LD'), 'n.pdf,o.pdf,?v=1');
SELECT rls_test.is('putting it back: all 15 renumbered', public.reorder_lesson_materials(rls_test.id('LP'), rls_test.reversed('LP'))::text, '15');
SELECT rls_test.is('...gives the first order again', (rls_test.order_of('LP') = :'before_order')::text, 'true');

SELECT rls_test.refused('an order that leaves a material out is refused',
  format('SELECT public.reorder_lesson_materials(%L, %L)', rls_test.id('LP'), (rls_test.mids('LP'))[1:14]), 'invalid_order');
SELECT rls_test.refused('an order with a material twice is refused',
  format('SELECT public.reorder_lesson_materials(%L, %L)', rls_test.id('LP'), (rls_test.mids('LP'))[1:14] || (rls_test.mids('LP'))[1]), 'invalid_order');
SELECT rls_test.refused('an order with a material of another lesson is refused',
  format('SELECT public.reorder_lesson_materials(%L, %L)', rls_test.id('LP'), (rls_test.mids('LP'))[1:14] || (rls_test.mids('LD'))[1]), 'invalid_order');
SELECT rls_test.refused('an order with an unknown id is refused',
  format('SELECT public.reorder_lesson_materials(%L, %L)', rls_test.id('LP'), (rls_test.mids('LP'))[1:14] || gen_random_uuid()), 'invalid_order');
SELECT rls_test.refused('an order with an empty entry is refused',
  format('SELECT public.reorder_lesson_materials(%L, ARRAY[%L, NULL]::uuid[])', rls_test.id('LP'), (rls_test.mids('LP'))[1]), 'invalid_order');
SELECT rls_test.refused('an empty order for a lesson that has materials is refused',
  format('SELECT public.reorder_lesson_materials(%L, ARRAY[]::uuid[])', rls_test.id('LP')), 'invalid_order');
SELECT rls_test.is('none of the refused orders changed anything', (rls_test.order_of('LP') = :'before_order')::text, 'true');

SELECT rls_test.is('a new material is saved', rls_test.rows(rls_test.ins_sql('LP', 'pdf', 'p.pdf')), '1');
SELECT rls_test.is('...and goes last, after the ones already there', rls_test.numbers('LP'), '1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16');
SELECT rls_test.is('...and it is last in the list', right(rls_test.order_of('LP'), 5), 'p.pdf');
SELECT rls_test.is('deleting a material', rls_test.rows(format('DELETE FROM public.lesson_materials WHERE id = %L', (rls_test.mids('LP'))[3])), '1');
SELECT rls_test.is('...keeps the others in order', rls_test.order_of('LP'), replace(:'before_order' || ',p.pdf', ',c.doc', ''));
SELECT rls_test.is('a material added after that is saved', rls_test.rows(rls_test.ins_sql('LP', 'pdf', 'q.pdf')), '1');
SELECT rls_test.is('...and goes last, not into the gap', right(rls_test.order_of('LP'), 5), 'q.pdf');
SELECT rls_test.is('...and the whole lesson can be reordered again after a gap',
  public.reorder_lesson_materials(rls_test.id('LP'), rls_test.reversed('LP'))::text, '16');
SELECT public.reorder_lesson_materials(rls_test.id('LP'), rls_test.reversed('LP')) \gset

-- Who may reorder
SELECT rls_test.act('t2', 'a', '["teacher"]') \gset
SELECT rls_test.is('another teacher of the course can reorder a published lesson''s materials',
  public.reorder_lesson_materials(rls_test.id('LP'), rls_test.reversed('LP'))::text, '16');
SELECT rls_test.refused('...but cannot reorder the author''s draft', format('SELECT public.reorder_lesson_materials(%L, %L)', rls_test.id('LD'), rls_test.reversed('LD')), 'invalid_order');
SELECT rls_test.act('t3', 'a', '["teacher"]') \gset
SELECT rls_test.refused('an unassigned teacher cannot reorder', format('SELECT public.reorder_lesson_materials(%L, %L)', rls_test.id('LP'), rls_test.reversed('LP')), 'invalid_order');
SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.refused('a student cannot reorder', format('SELECT public.reorder_lesson_materials(%L, %L)', rls_test.id('LP'), rls_test.reversed('LP')));
SELECT rls_test.act('bt1', 'b', '["teacher"]') \gset
SELECT rls_test.refused('a teacher of another school cannot reorder', format('SELECT public.reorder_lesson_materials(%L, %L)', rls_test.id('LP'), rls_test.reversed('LP')), 'invalid_order');
SELECT rls_test.anon_caller() \gset
SELECT rls_test.refused('a signed-out caller cannot reorder', format('SELECT public.reorder_lesson_materials(%L, ARRAY[]::uuid[])', rls_test.id('LP')), 'permission denied');
SELECT rls_test.owner() \gset
SELECT rls_test.is('a reorder that failed half way left the numbers whole',
  (SELECT string_agg(sort_order::text, ',' ORDER BY sort_order) FROM public.lesson_materials WHERE lesson_id = rls_test.id('LP')), '1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16');

-- ---------------------------------------------------------------------------
-- List: in order, paged, and only what the caller may see
-- ---------------------------------------------------------------------------

SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.order_of('LP') AS full_order \gset
SELECT rls_test.is('the answer has the materials and the paging, nothing else',
  (SELECT string_agg(k, ',' ORDER BY k) FROM jsonb_object_keys(public.list_lesson_materials(rls_test.id('LP'))) k), 'materials,paging');
SELECT rls_test.is('each material has what a page needs to show it',
  (SELECT string_agg(k, ',' ORDER BY k) FROM jsonb_object_keys(public.list_lesson_materials(rls_test.id('LP'), 1) -> 'materials' -> 0) k),
  'created_at,external_url,file_id,id,kind,lesson_id,mime_type,original_name,size_bytes,sort_order');
SELECT rls_test.is('a file shows its name, type and size; a link shows its address',
  (SELECT concat_ws('|', e ->> 'original_name', e ->> 'mime_type', e ->> 'size_bytes', e ->> 'kind') FROM
     (SELECT public.list_lesson_materials(rls_test.id('LD'), 1) -> 'materials' -> 0 AS e) x), 'n.pdf|application/pdf|1000|pdf');
SELECT rls_test.is('the default page size is 20', public.list_lesson_materials(rls_test.id('LP')) -> 'paging' ->> 'page_size', '20');
SELECT rls_test.is('a page size over 100 is cut to 100', public.list_lesson_materials(rls_test.id('LP'), 5000) -> 'paging' ->> 'page_size', '100');
SELECT rls_test.is('a lesson with fewer materials than the page has no next cursor',
  coalesce(public.list_lesson_materials(rls_test.id('LP')) -> 'paging' ->> 'next_cursor', 'none'), 'none');
SELECT rls_test.is('a page of 5 has a next cursor',
  (public.list_lesson_materials(rls_test.id('LP'), 5) -> 'paging' ->> 'next_cursor' IS NOT NULL)::text, 'true');
SELECT rls_test.is('walking in pages of 1 gives every material once, in order', rls_test.walk('LP', 1), '16:' || :'full_order');
SELECT rls_test.is('walking in pages of 5 gives every material once, in order', rls_test.walk('LP', 5), '4:' || :'full_order');
SELECT rls_test.is('walking in pages of 16 ends on the first page', rls_test.walk('LP', 16), '1:' || :'full_order');
SELECT rls_test.refused('a cursor that is not a cursor is refused', format('SELECT public.list_lesson_materials(%L, 5, ''garbage'')', rls_test.id('LP')), 'invalid_cursor');
SELECT rls_test.refused('a cursor for the other direction is refused',
  format('SELECT public.list_lesson_materials(%L, 5, %L)', rls_test.id('LP'), rls_test.cursor_of(format('{"c":"3","i":"%s","d":"newest"}', rls_test.id('LP')))), 'invalid_cursor');
SELECT rls_test.refused('a cursor with a bad number is refused',
  format('SELECT public.list_lesson_materials(%L, 5, %L)', rls_test.id('LP'), rls_test.cursor_of(format('{"c":"abc","i":"%s","d":"oldest"}', rls_test.id('LP')))), 'invalid_cursor');

SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.is('a student of the class sees a published lesson''s materials in order', rls_test.order_of('LP'), :'full_order');
SELECT rls_test.is('...with the details of each file',
  (SELECT e ->> 'mime_type' || '|' || (e ->> 'size_bytes') FROM jsonb_array_elements(public.list_lesson_materials(rls_test.id('LP'), 100) -> 'materials') e WHERE e ->> 'original_name' = 'a.pdf'),
  'application/pdf|1000');
SELECT rls_test.is('...and walks the pages the same way', rls_test.walk('LP', 7), '3:' || :'full_order');
SELECT rls_test.is('...but sees nothing of a draft', rls_test.order_of('LD'), '');
SELECT rls_test.act('s2', 'a', '["student"]') \gset
SELECT rls_test.is('a student of another class sees nothing', rls_test.order_of('LP'), '');

SELECT rls_test.act('t2', 'a', '["teacher"]') \gset
SELECT rls_test.is('another teacher of the course sees a published lesson''s materials', rls_test.order_of('LP'), :'full_order');
SELECT rls_test.is('...but not a draft''s', rls_test.order_of('LD'), '');
SELECT rls_test.act('t3', 'a', '["teacher"]') \gset
SELECT rls_test.is('an unassigned teacher sees nothing', rls_test.order_of('LP') || rls_test.order_of('LD'), '');
SELECT rls_test.act('bt1', 'b', '["teacher"]') \gset
SELECT rls_test.is('a teacher of another school sees nothing', rls_test.order_of('LP') || rls_test.order_of('LD'), '');
SELECT rls_test.anon_caller() \gset
SELECT rls_test.is('signed-out callers have no right to call the list or the reorder at all',
  has_function_privilege('anon', 'public.list_lesson_materials(uuid, integer, text)', 'EXECUTE')::text || '|' ||
  has_function_privilege('anon', 'public.reorder_lesson_materials(uuid, uuid[])', 'EXECUTE')::text, 'false|false');
SELECT rls_test.is('signed-in users may call both',
  has_function_privilege('authenticated', 'public.list_lesson_materials(uuid, integer, text)', 'EXECUTE')::text || '|' ||
  has_function_privilege('authenticated', 'public.reorder_lesson_materials(uuid, uuid[])', 'EXECUTE')::text, 'true|true');
SELECT rls_test.refused('a signed-out caller cannot list materials', format('SELECT public.list_lesson_materials(%L)', rls_test.id('LP')), 'permission denied');

-- Publish and unpublish change who sees the materials
SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.is('the author unpublishes the lesson', rls_test.rows(format('UPDATE public.lessons SET status = ''draft'' WHERE id = %L', rls_test.id('LP'))), '1');
SELECT rls_test.is('...the author still sees the materials', rls_test.order_of('LP'), :'full_order');
SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.is('...the student no longer sees them', rls_test.order_of('LP'), '');
SELECT rls_test.act('t1', 'a', '["teacher"]') \gset
SELECT rls_test.is('the author publishes the lesson again', rls_test.rows(format('UPDATE public.lessons SET status = ''published'' WHERE id = %L', rls_test.id('LP'))), '1');
SELECT rls_test.act('s1', 'a', '["student"]') \gset
SELECT rls_test.is('...and the student sees them again, in the same order', rls_test.order_of('LP'), :'full_order');

SELECT rls_test.owner() \gset
\echo 'All 0044 tests passed. Rolling back.'
ROLLBACK;