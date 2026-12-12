-- 0035: lesson materials (US-046)
--   1. sort_order        materials of a lesson have the numbers 1, 2, 3... with no repeats; a new one goes last
--   2. video links       an https link from YouTube, Vimeo or Google Drive only (US-046.4)
--   3. file type         a file attached as pdf / doc / image must really be that kind of file (US-046.1)
--   4. reorder_lesson_materials()   put a lesson's materials in a new order in one step (US-046.3)
--   5. list_lesson_materials()      a lesson's materials in order, paged (NF-13)
--
-- What is NOT in this file, because earlier migrations already do it:
--   - the bucket 'tenant-files' is private, limited to 10 MB, and accepts only PDF, JPEG, PNG, WebP, Word and
--     PowerPoint files (0007, 0022). Videos are refused by the bucket. PowerPoint is kept on purpose (0022).
--   - who can attach: School Admins, and teachers assigned to the lesson's course (the author, or any
--     assigned teacher once the lesson is published). Students and parents only read materials of published
--     lessons in their classes (0008). A student's submission file cannot become a material (0009).
--   tests/rls/0035_lesson_materials_tests.sql checks these too.
--
-- Image sizes (US-046.2) are not part of this migration: Supabase image transformations need the Pro plan.
--
-- Rules for the video link (kept the same as lib/lessons/video-link.ts, which gives the clear message):
--   https only, no user name or port, one of these hosts, and a real path (not the site's front page),
--   at most 2048 characters, no spaces or control characters.
--   Hosts: youtube.com, www.youtube.com, m.youtube.com, youtu.be, youtube-nocookie.com,
--          www.youtube-nocookie.com, vimeo.com, www.vimeo.com, player.vimeo.com, drive.google.com
--   The rule is added NOT VALID (rows saved earlier are left alone, new and changed rows are checked) and is
--   validated here when no old row breaks it. If you change the hosts, change both files.
--
-- sort_order: starts at 1. A material saved without a sort_order (the default 0) goes last.
--   Two materials of one lesson can never share a number (the check waits until the end of the statement,
--   so a reorder can swap numbers in one update).
--
-- Errors (the message starts with a code): material_type, material_kind, invalid_order, not_allowed, invalid_cursor.
-- Needs 0007, 0008, 0009 and 0021 applied first. Safe to re-run.

BEGIN;

DO $$
DECLARE
  missing text[] := '{}';
BEGIN
  IF to_regclass('public.lesson_materials') IS NULL OR to_regclass('public.files') IS NULL THEN
    missing := missing || '0007 (files, lesson_materials)'::text;
  END IF;
  IF to_regprocedure('public.clamp_page_size(integer)') IS NULL THEN missing := missing || '0021 (clamp_page_size)'::text; END IF;
  IF to_regprocedure('public.lesson_materials_before_write()') IS NULL THEN missing := missing || '0009 (lesson_materials_before_write)'::text; END IF;
  IF array_length(missing, 1) > 0 THEN
    RAISE EXCEPTION '0035 needs these applied first: %', array_to_string(missing, ', ');
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 1. sort_order: number the materials of each lesson 1, 2, 3... (old rows all had 0), then forbid repeats
-- ---------------------------------------------------------------------------

UPDATE public.lesson_materials m
SET sort_order = r.n
FROM (
  SELECT id, row_number() OVER (PARTITION BY lesson_id ORDER BY sort_order, created_at, id)::integer AS n
  FROM public.lesson_materials
) r
WHERE r.id = m.id AND m.sort_order IS DISTINCT FROM r.n;

DO $$
BEGIN
  ALTER TABLE public.lesson_materials
    ADD CONSTRAINT lesson_materials_order_key UNIQUE (lesson_id, sort_order) DEFERRABLE INITIALLY IMMEDIATE;
EXCEPTION
  WHEN duplicate_object OR duplicate_table THEN NULL;
END $$;

-- A new material goes last. The lock keeps two teachers adding at the same moment from getting the same number.
CREATE OR REPLACE FUNCTION public.lesson_materials_set_order()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF NEW.sort_order IS NULL OR NEW.sort_order = 0 THEN
    PERFORM pg_advisory_xact_lock(hashtextextended(NEW.lesson_id::text, 45));
    SELECT coalesce(max(m.sort_order), 0) + 1 INTO NEW.sort_order
    FROM public.lesson_materials m
    WHERE m.lesson_id = NEW.lesson_id AND m.tenant_id = NEW.tenant_id;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.lesson_materials_set_order() FROM PUBLIC;
DROP TRIGGER IF EXISTS lesson_materials_set_order ON public.lesson_materials;
CREATE TRIGGER lesson_materials_set_order
  BEFORE INSERT ON public.lesson_materials
  FOR EACH ROW EXECUTE FUNCTION public.lesson_materials_set_order();

-- ---------------------------------------------------------------------------
-- 2. Video links
-- ---------------------------------------------------------------------------

ALTER TABLE public.lesson_materials DROP CONSTRAINT IF EXISTS lesson_materials_video_link_ok;
ALTER TABLE public.lesson_materials
  ADD CONSTRAINT lesson_materials_video_link_ok CHECK (
    external_url IS NULL OR (
      length(external_url) <= 2048
      AND external_url ~* '^https://(youtube\.com|www\.youtube\.com|m\.youtube\.com|youtu\.be|youtube-nocookie\.com|www\.youtube-nocookie\.com|vimeo\.com|www\.vimeo\.com|player\.vimeo\.com|drive\.google\.com)/[^[:space:][:cntrl:]#][^[:space:][:cntrl:]]*$'
    )
  ) NOT VALID;

DO $$
DECLARE
  bad integer;
BEGIN
  SELECT count(*) INTO bad FROM public.lesson_materials
  WHERE NOT (
    external_url IS NULL OR (
      length(external_url) <= 2048
      AND external_url ~* '^https://(youtube\.com|www\.youtube\.com|m\.youtube\.com|youtu\.be|youtube-nocookie\.com|www\.youtube-nocookie\.com|vimeo\.com|www\.vimeo\.com|player\.vimeo\.com|drive\.google\.com)/[^[:space:][:cntrl:]#][^[:space:][:cntrl:]]*$'
    )
  );
  IF bad = 0 THEN
    ALTER TABLE public.lesson_materials VALIDATE CONSTRAINT lesson_materials_video_link_ok;
  ELSE
    RAISE NOTICE '0035: % saved video link(s) do not follow the new rule; they stay, new and changed links are checked', bad;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 3. A material of kind pdf / doc / image must be a file of that kind
--    Same function as 0009 (a student's submission file cannot be a material), plus the file type check.
--    The bucket already refuses other types when the file is uploaded; this keeps a files row that says
--    "video/mp4", or a PDF filed as an image, from being attached.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.lesson_materials_before_write()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  f record;
  v_kinds text;
BEGIN
  IF NEW.file_id IS NOT NULL THEN
    SELECT x.mime_type, x.storage_path, x.tenant_id INTO f
    FROM public.files x
    WHERE x.id = NEW.file_id AND x.tenant_id = NEW.tenant_id;

    IF FOUND THEN
      IF f.storage_path LIKE f.tenant_id::text || '/submissions/%' THEN
        RAISE EXCEPTION 'a student submission file cannot be used as lesson material'
          USING ERRCODE = 'check_violation';
      END IF;

      v_kinds := CASE
        WHEN f.mime_type = 'application/pdf' THEN 'pdf'
        WHEN f.mime_type IN ('application/msword',
                             'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
                             'application/vnd.openxmlformats-officedocument.presentationml.presentation') THEN 'doc'
        WHEN f.mime_type IN ('image/jpeg', 'image/png', 'image/webp') THEN 'image'
        ELSE NULL END;

      IF v_kinds IS NULL THEN
        RAISE EXCEPTION 'material_type: this file type cannot be attached. Use a PDF, a Word or PowerPoint file, or a JPEG, PNG or WebP image (videos: paste a link)'
          USING ERRCODE = 'check_violation';
      ELSIF v_kinds <> NEW.kind THEN
        RAISE EXCEPTION 'material_kind: this file is a %, so the material must be of kind "%"', v_kinds, v_kinds
          USING ERRCODE = 'check_violation';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.lesson_materials_before_write() FROM PUBLIC;
DROP TRIGGER IF EXISTS lesson_materials_before_write ON public.lesson_materials;
CREATE TRIGGER lesson_materials_before_write
  BEFORE INSERT OR UPDATE OF file_id, kind ON public.lesson_materials
  FOR EACH ROW EXECUTE FUNCTION public.lesson_materials_before_write();

-- ---------------------------------------------------------------------------
-- 4. reorder_lesson_materials(lesson, [material ids in the new order])
--    Runs as the caller, so the same row-level rules as any edit apply: only the people who may edit
--    the lesson's materials can reorder them. The list must name every material of the lesson once.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.reorder_lesson_materials(p_lesson_id uuid, p_ids uuid[])
RETURNS integer
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_n integer := coalesce(array_length(p_ids, 1), 0);
  v_total integer;
  v_known integer;
  v_changed integer;
BEGIN
  IF p_lesson_id IS NULL OR p_ids IS NULL OR array_position(p_ids, NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'invalid_order: send the lesson and the ids of its materials' USING ERRCODE = 'check_violation';
  END IF;
  IF (SELECT count(DISTINCT i) FROM unnest(p_ids) i) <> v_n THEN
    RAISE EXCEPTION 'invalid_order: each material can appear only once' USING ERRCODE = 'check_violation';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_lesson_id::text, 45));

  SELECT count(*), count(*) FILTER (WHERE m.id = ANY (p_ids))
    INTO v_total, v_known
  FROM public.lesson_materials m
  WHERE m.lesson_id = p_lesson_id;

  IF v_total <> v_n OR v_known <> v_n THEN
    RAISE EXCEPTION 'invalid_order: send every material of this lesson once, and nothing else' USING ERRCODE = 'check_violation';
  END IF;

  UPDATE public.lesson_materials m
  SET sort_order = o.n::integer
  FROM unnest(p_ids) WITH ORDINALITY AS o(id, n)
  WHERE m.id = o.id AND m.lesson_id = p_lesson_id;
  GET DIAGNOSTICS v_changed = ROW_COUNT;

  IF v_changed <> v_n THEN
    RAISE EXCEPTION 'not_allowed: you cannot change the materials of this lesson' USING ERRCODE = 'insufficient_privilege';
  END IF;
  RETURN v_changed;
END;
$$;

REVOKE ALL ON FUNCTION public.reorder_lesson_materials(uuid, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reorder_lesson_materials(uuid, uuid[]) TO authenticated;

-- ---------------------------------------------------------------------------
-- 5. list_lesson_materials(lesson, page size, cursor): the materials the caller may see, in order, paged
--    Runs as the caller: a student sees them only while the lesson is published in their class; a draft's
--    materials are seen by its author only. A lesson the caller cannot see gives an empty list.
--    Cursor: base64url of {"c":"<sort_order>","i":"<material id>","d":"oldest"} (same shape as the paging helper's).
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.list_lesson_materials(
  p_lesson_id uuid,
  p_page_size integer DEFAULT NULL,
  p_cursor text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
DECLARE
  v_size integer := public.clamp_page_size(p_page_size);
  v_after_order integer;
  v_after_id uuid;
  v_cursor jsonb;
  v_rows jsonb := '[]'::jsonb;
  v_n integer := 0;
  v_more boolean := false;
  v_last_order integer;
  v_last_id uuid;
  v_next text;
  r record;
BEGIN
  IF nullif(p_cursor, '') IS NOT NULL THEN
    BEGIN
      v_cursor := convert_from(
        decode(translate(p_cursor, '-_', '+/') || repeat('=', (4 - length(p_cursor) % 4) % 4), 'base64'),
        'UTF8')::jsonb;
      IF v_cursor ->> 'd' IS DISTINCT FROM 'oldest'
         OR coalesce(v_cursor ->> 'c', '') !~ '^\d{1,9}$'
         OR coalesce(v_cursor ->> 'i', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
        RAISE EXCEPTION 'bad cursor';
      END IF;
      v_after_order := (v_cursor ->> 'c')::integer;
      v_after_id := (v_cursor ->> 'i')::uuid;
    EXCEPTION WHEN OTHERS THEN
      RAISE EXCEPTION 'invalid_cursor: cursor is not valid' USING ERRCODE = 'check_violation';
    END;
  END IF;

  FOR r IN
    SELECT m.id, m.lesson_id, m.kind, m.sort_order, m.external_url, m.created_at,
           f.id AS file_id, f.original_name, f.mime_type, f.size_bytes
    FROM public.lesson_materials m
    LEFT JOIN public.files f ON f.id = m.file_id AND f.tenant_id = m.tenant_id
    WHERE m.lesson_id = p_lesson_id
      AND (v_after_id IS NULL OR (m.sort_order, m.id) > (v_after_order, v_after_id))
    ORDER BY m.sort_order, m.id
    LIMIT v_size + 1
  LOOP
    v_n := v_n + 1;
    IF v_n <= v_size THEN
      v_rows := v_rows || to_jsonb(r);
      v_last_order := r.sort_order;
      v_last_id := r.id;
    ELSE
      v_more := true;
    END IF;
  END LOOP;

  IF v_more THEN
    v_next := rtrim(translate(replace(encode(convert_to(jsonb_build_object(
      'c', v_last_order::text, 'i', v_last_id, 'd', 'oldest')::text, 'UTF8'), 'base64'), E'\n', ''), '+/', '-_'), '=');
  END IF;

  RETURN jsonb_build_object(
    'materials', v_rows,
    'paging', jsonb_build_object('page_size', v_size, 'next_cursor', v_next)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.list_lesson_materials(uuid, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_lesson_materials(uuid, integer, text) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;