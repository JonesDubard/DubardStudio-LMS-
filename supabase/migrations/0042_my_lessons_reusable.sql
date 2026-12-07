-- 0042: my_lessons() also returns is_reusable (follows 0036)
--
-- The teacher's Library page lists the lessons marked reusable. Since 0036 it reads them through
-- my_lessons(), which did not return is_reusable, so the Library was always empty.
-- Same function as 0036 otherwise; the answer gets one more field per lesson.
--
-- Safe to re-run. Needs 0036.

BEGIN;

CREATE OR REPLACE FUNCTION public.my_lessons(
  p_class_id uuid DEFAULT NULL,
  p_subject_id uuid DEFAULT NULL,
  p_term_id uuid DEFAULT NULL,
  p_status text DEFAULT NULL,
  p_page_size integer DEFAULT NULL,
  p_cursor text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_tenant uuid := public.assert_active_teacher();
  v_uid uuid := auth.uid();
  v_size integer := public.clamp_page_size(p_page_size);
  v_status public.lesson_status;
  v_after_at timestamptz;
  v_after_id uuid;
  v_cursor jsonb;
  v_rows jsonb := '[]'::jsonb;
  v_n integer := 0;
  v_more boolean := false;
  v_last_at timestamptz;
  v_last_id uuid;
  r record;
  v_next text;
BEGIN
  IF nullif(btrim(p_status), '') IS NOT NULL THEN
    IF btrim(p_status) NOT IN ('draft', 'published', 'archived') THEN
      RAISE EXCEPTION 'invalid_status: use draft, published or archived' USING ERRCODE = 'check_violation';
    END IF;
    v_status := btrim(p_status)::public.lesson_status;
  END IF;

  IF nullif(p_cursor, '') IS NOT NULL THEN
    BEGIN
      v_cursor := convert_from(
        decode(translate(p_cursor, '-_', '+/') || repeat('=', (4 - length(p_cursor) % 4) % 4), 'base64'),
        'UTF8')::jsonb;
      IF v_cursor ->> 'd' IS DISTINCT FROM 'newest'
         OR coalesce(v_cursor ->> 'c', '') !~ '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(\.\d{1,6})?(Z|[+-]\d{2}(:?\d{2})?)$'
         OR coalesce(v_cursor ->> 'i', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
        RAISE EXCEPTION 'bad cursor';
      END IF;
      v_after_at := (v_cursor ->> 'c')::timestamptz;
      v_after_id := (v_cursor ->> 'i')::uuid;
    EXCEPTION WHEN OTHERS THEN
      RAISE EXCEPTION 'invalid_cursor: cursor is not valid' USING ERRCODE = 'check_violation';
    END;
  END IF;

  FOR r IN
    SELECT l.id, l.title, l.description, l.status, l.is_reusable, l.published_at, l.created_at, l.updated_at,
           c.id AS course_id, c.name AS course_name,
           cl.id AS class_id, cl.name AS class_name,
           s.id AS subject_id, s.name AS subject_name,
           t.id AS term_id, t.name AS term_name
    FROM public.lessons l
    JOIN public.courses c ON c.id = l.course_id AND c.tenant_id = l.tenant_id
    JOIN public.class_subjects cs ON cs.id = c.class_subject_id AND cs.tenant_id = c.tenant_id
    JOIN public.classes cl ON cl.id = cs.class_id AND cl.tenant_id = cs.tenant_id
    JOIN public.subjects s ON s.id = cs.subject_id AND s.tenant_id = cs.tenant_id
    JOIN public.terms t ON t.id = c.term_id AND t.tenant_id = c.tenant_id
    WHERE l.tenant_id = v_tenant
      AND l.created_by = v_uid
      AND (p_class_id IS NULL OR cs.class_id = p_class_id)
      AND (p_subject_id IS NULL OR cs.subject_id = p_subject_id)
      AND (p_term_id IS NULL OR c.term_id = p_term_id)
      AND (v_status IS NULL OR l.status = v_status)
      AND (v_after_id IS NULL OR (l.created_at, l.id) < (v_after_at, v_after_id))
    ORDER BY l.created_at DESC, l.id DESC
    LIMIT v_size + 1
  LOOP
    v_n := v_n + 1;
    IF v_n <= v_size THEN
      v_rows := v_rows || to_jsonb(r);
      v_last_at := r.created_at;
      v_last_id := r.id;
    ELSE
      v_more := true;
    END IF;
  END LOOP;

  IF v_more THEN
    v_next := rtrim(translate(replace(encode(convert_to(jsonb_build_object(
      'c', to_char(v_last_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
      'i', v_last_id,
      'd', 'newest')::text, 'UTF8'), 'base64'), E'\n', ''), '+/', '-_'), '=');
  END IF;

  RETURN jsonb_build_object(
    'lessons', v_rows,
    'paging', jsonb_build_object('page_size', v_size, 'next_cursor', v_next)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.my_lessons(uuid, uuid, uuid, text, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_lessons(uuid, uuid, uuid, text, integer, text) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
