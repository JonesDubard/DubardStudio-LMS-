-- 0056: a student sees their own released grades and teacher feedback (US-073), read-only.
--
--   student_my_grades(page_size, cursor)   what the app calls. One page of the caller's own released
--                                          grades, newest release first, with the assessment, score,
--                                          maximum, feedback, class and subject of each.
--
-- Who may call: an active student of the school in their token (assert_active_student(), 0043).
-- Whose grades: only the caller's own (auth.uid()). There is no student id argument, so there is no
-- way to ask for someone else's.
-- Which grades: the same rule as the parent view, from the shared query released_grades_for() (0055):
-- released only, with a score, feedback or both.
-- Paging (NF-13): clamp_page_size() (default 20, at most 100). The cursor reuses the 0054 cursor
-- helpers with its own tag ("student_grades"), tied to the caller, so a parent's or another list's
-- cursor is refused.

BEGIN;

DO $$
DECLARE
  missing text[] := '{}';
BEGIN
  IF to_regprocedure('public.assert_active_student()') IS NULL THEN missing := missing || '0043 (assert_active_student)'::text; END IF;
  IF to_regprocedure('public.released_grades_for(uuid, uuid, integer, timestamptz, uuid)') IS NULL THEN missing := missing || '0055 (released_grades_for)'::text; END IF;
  IF to_regprocedure('public.parent_cursor_decode(text, text, uuid)') IS NULL THEN missing := missing || '0054 (cursor helpers)'::text; END IF;
  IF array_length(missing, 1) > 0 THEN
    RAISE EXCEPTION '0056 needs these applied first: %', array_to_string(missing, ', ');
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.student_my_grades(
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
  v_tenant uuid := public.assert_active_student();
  v_me uuid := auth.uid();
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
  v_cur := public.parent_cursor_decode(p_cursor, 'student_grades', v_me);
  IF v_cur IS NOT NULL THEN
    IF v_cur ->> 't' IS NULL THEN
      RAISE EXCEPTION 'invalid_cursor: cursor is not valid' USING ERRCODE = 'check_violation';
    END IF;
    v_after_t := (v_cur ->> 't')::timestamptz;
    v_after_id := (v_cur ->> 'i')::uuid;
  END IF;

  FOR r IN
    SELECT * FROM public.released_grades_for(v_tenant, v_me, v_size + 1, v_after_t, v_after_id)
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
      'i', v_last_id, 'ch', v_me, 'd', 'student_grades'));
  END IF;

  RETURN jsonb_build_object(
    'items', v_items,
    'paging', jsonb_build_object('page_size', v_size, 'next_cursor', v_next));
END;
$$;

REVOKE ALL ON FUNCTION public.student_my_grades(integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.student_my_grades(integer, text) TO authenticated;

COMMIT;
