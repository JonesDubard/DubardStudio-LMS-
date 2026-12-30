-- 0055: a parent sees their child's released grades and teacher feedback (US-078), read-only.
--
--   released_grades_for(tenant, student, size, after_t, after_id)   internal: one page of a student's
--                                       released grades, newest release first. Shared on purpose:
--                                       the student's own grades (US-073) and a School Admin's view of
--                                       one student (US-040.3) can call it after their own checks.
--   parent_child_grades(child, page_size, cursor)   what the app calls.
--
-- Who may call: an active parent of the school in their token (assert_active_parent(), 0054).
-- Which child: only the caller's own linked child, still an active student of the school
-- (parent_child_courses(), 0054). Any other child id gets the same answer: not_found.
-- Which grades: released ones only (released_at set), with a score, feedback or both. Grades that
-- are not released yet are never returned, whatever the course or year.
-- Paging (NF-13): clamp_page_size() (default 20, at most 100), and a cursor tied to this list and
-- this child (parent_cursor_decode(), 0054).
-- Parents can't change anything: the function only reads, and the table rules give parents no
-- insert, update or delete on grades (checked in tests/rls/0055_parent_grades_tests.sql).

BEGIN;

DO $$
DECLARE
  missing text[] := '{}';
BEGIN
  IF to_regprocedure('public.assert_active_parent()') IS NULL THEN missing := missing || '0054 (assert_active_parent)'::text; END IF;
  IF to_regprocedure('public.parent_child_courses(uuid, uuid)') IS NULL THEN missing := missing || '0054 (parent_child_courses)'::text; END IF;
  IF to_regprocedure('public.parent_cursor_decode(text, text, uuid)') IS NULL THEN missing := missing || '0054 (parent cursors)'::text; END IF;
  IF to_regprocedure('public.clamp_page_size(integer)') IS NULL THEN missing := missing || '0021 (clamp_page_size)'::text; END IF;
  IF array_length(missing, 1) > 0 THEN
    RAISE EXCEPTION '0055 needs these applied first: %', array_to_string(missing, ', ');
  END IF;
END $$;

-- One student's released grades, newest first, read straight from this index.
CREATE INDEX IF NOT EXISTS grades_student_released_idx
  ON public.grades (tenant_id, student_id, released_at DESC, id DESC)
  WHERE released_at IS NOT NULL;

-- ---------------------------------------------------------------------------
-- 1. released_grades_for(): internal, no caller checks of its own. Only call it after checking
--    that the caller may see this student.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.released_grades_for(
  p_tenant uuid,
  p_student uuid,
  p_limit integer,
  p_after_t timestamptz DEFAULT NULL,
  p_after_id uuid DEFAULT NULL
)
RETURNS TABLE (
  id uuid,
  assessment_id uuid,
  title text,
  type text,
  score numeric,
  max_score numeric,
  feedback text,
  released_at timestamptz,
  course_id uuid,
  class_name text,
  subject_name text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT g.id, g.assessment_id, a.title::text, a.type::text, g.score, a.max_score,
         nullif(btrim(g.feedback), ''), g.released_at,
         c.id, cl.name::text, s.name::text
  FROM public.grades g
  JOIN public.assessments a ON a.id = g.assessment_id AND a.tenant_id = g.tenant_id
  JOIN public.courses c ON c.id = a.course_id AND c.tenant_id = a.tenant_id
  JOIN public.class_subjects cs ON cs.id = c.class_subject_id AND cs.tenant_id = c.tenant_id
  JOIN public.classes cl ON cl.id = cs.class_id AND cl.tenant_id = cs.tenant_id
  JOIN public.subjects s ON s.id = cs.subject_id AND s.tenant_id = cs.tenant_id
  WHERE g.tenant_id = p_tenant
    AND g.student_id = p_student
    AND g.released_at IS NOT NULL
    AND (g.score IS NOT NULL OR nullif(btrim(g.feedback), '') IS NOT NULL)
    AND (p_after_id IS NULL OR (g.released_at, g.id) < (p_after_t, p_after_id))
  ORDER BY g.released_at DESC, g.id DESC
  LIMIT greatest(p_limit, 1)
$$;

REVOKE ALL ON FUNCTION public.released_grades_for(uuid, uuid, integer, timestamptz, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.released_grades_for(uuid, uuid, integer, timestamptz, uuid) TO service_role;

-- ---------------------------------------------------------------------------
-- 2. parent_child_grades()
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.parent_child_grades(
  p_child_id uuid,
  p_page_size integer DEFAULT NULL,
  p_cursor text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_tenant uuid := public.assert_active_parent();
  v_size integer := public.clamp_page_size(p_page_size);
  v_cur jsonb;
  v_after_t timestamptz;
  v_after_id uuid;
  v_items jsonb := '[]'::jsonb;
  v_n integer := 0;
  v_more boolean := false;
  v_last_t timestamptz;
  v_last_id uuid;
  v_next text;
  r record;
BEGIN
  -- Raises not_found unless this is the caller's own child, an active student of this school.
  PERFORM public.parent_child_courses(v_tenant, p_child_id);

  v_cur := public.parent_cursor_decode(p_cursor, 'parent_grades', p_child_id);
  IF v_cur IS NOT NULL THEN
    IF v_cur ->> 't' IS NULL THEN
      RAISE EXCEPTION 'invalid_cursor: cursor is not valid' USING ERRCODE = 'check_violation';
    END IF;
    v_after_t := (v_cur ->> 't')::timestamptz;
    v_after_id := (v_cur ->> 'i')::uuid;
  END IF;

  FOR r IN
    SELECT * FROM public.released_grades_for(v_tenant, p_child_id, v_size + 1, v_after_t, v_after_id)
  LOOP
    v_n := v_n + 1;
    IF v_n <= v_size THEN
      v_items := v_items || to_jsonb(r);
      v_last_t := r.released_at;
      v_last_id := r.id;
    ELSE
      v_more := true;
    END IF;
  END LOOP;

  IF v_more THEN
    v_next := public.parent_cursor_encode(jsonb_build_object(
      't', to_char(v_last_t AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
      'i', v_last_id, 'ch', p_child_id, 'd', 'parent_grades'));
  END IF;

  RETURN jsonb_build_object(
    'items', v_items,
    'paging', jsonb_build_object('page_size', v_size, 'next_cursor', v_next));
END;
$$;

REVOKE ALL ON FUNCTION public.parent_child_grades(uuid, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.parent_child_grades(uuid, integer, text) TO authenticated;

COMMIT;
