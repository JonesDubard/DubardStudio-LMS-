-- 0057: a teacher records the marks for a paper quiz, test or exam for the whole class in one call (US-088).
--
--   save_paper_marks(assessment, marks, release)   what the app calls. marks is a JSON array of
--                                                  {"student_id": uuid, "score": number|null, "feedback": text|null}.
--                                                  Returns {"saved": n, "released": n, "skipped": n}.
--
-- Rules
--   - The caller must be an active teacher of the school in their token (assert_active_teacher(), 0045).
--   - The assessment must be one the caller teaches (teacher_assessment_ids(), 0009), and a quiz, test or exam.
--     Assignments are graded from each submission (US-059). Any other id answers assessment_not_found.
--   - Archived assessments can't take new marks. Marks can be released only once the assessment is published,
--     so students and parents never see a mark for an assessment they can't see.
--   - Every student must be actively enrolled in the class and year of the assessment's course
--     (teacher_can_grade_student(), 0009: the same rule the grades table uses).
--   - A score is 0 or more and at most max_score. The grades trigger (0009) checks this too.
--   - The grades have no submission (submission_id stays empty).
--   - A row with no score and no feedback is skipped. Releasing needs a score on every row that is saved.
--   - Releasing follows US-059: released_at is set by the database, never cleared, and keeps its first value.
--     Saving without releasing leaves already released marks released.
--   - All or nothing: if any row is refused, nothing is saved.
--   - At most 300 rows a call; the same student may appear only once.
--
-- Errors (the message starts with a code): invalid_input, assessment_not_found, not_paper, archived,
-- not_published, invalid_score, above_max, score_required, not_enrolled, not_teacher.
-- Needs 0009 and 0045 applied first. Safe to re-run.

BEGIN;

DO $$
DECLARE
  missing text[] := '{}';
BEGIN
  IF to_regclass('public.grades') IS NULL THEN missing := missing || '0009 (grades)'::text; END IF;
  IF to_regprocedure('public.teacher_can_grade_student(uuid, uuid)') IS NULL THEN
    missing := missing || '0009 (teacher_can_grade_student)'::text;
  END IF;
  IF to_regprocedure('public.teacher_assessment_ids()') IS NULL THEN
    missing := missing || '0009 (teacher_assessment_ids)'::text;
  END IF;
  IF to_regprocedure('public.assert_active_teacher()') IS NULL THEN
    missing := missing || '0045 (assert_active_teacher)'::text;
  END IF;
  IF array_length(missing, 1) > 0 THEN
    RAISE EXCEPTION '0057 needs these applied first: %', array_to_string(missing, ', ');
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.save_paper_marks(
  p_assessment_id uuid,
  p_marks jsonb,
  p_release boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_tenant uuid := public.assert_active_teacher();
  v_assessment record;
  v_row jsonb;
  v_n integer;
  v_student uuid;
  v_score numeric;
  v_feedback text;
  v_seen uuid[] := '{}';
  v_saved integer := 0;
  v_released integer := 0;
  v_skipped integer := 0;
  v_released_at timestamptz;
BEGIN
  IF p_assessment_id IS NULL OR p_marks IS NULL OR jsonb_typeof(p_marks) <> 'array' THEN
    RAISE EXCEPTION 'invalid_input: give the assessment and a list of marks' USING ERRCODE = 'check_violation';
  END IF;
  IF jsonb_array_length(p_marks) = 0 OR jsonb_array_length(p_marks) > 300 THEN
    RAISE EXCEPTION 'invalid_input: give between 1 and 300 marks' USING ERRCODE = 'check_violation';
  END IF;

  -- The assessment: in this school and taught by the caller. Locked so max_score can't change under us.
  SELECT a.id, a.type::text AS type, a.status::text AS status, a.max_score
    INTO v_assessment
  FROM public.assessments a
  WHERE a.id = p_assessment_id
    AND a.tenant_id = v_tenant
    AND a.id IN (SELECT public.teacher_assessment_ids())
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'assessment_not_found: no such assessment, or you do not teach it' USING ERRCODE = 'no_data_found';
  END IF;
  IF v_assessment.type = 'assignment' THEN
    RAISE EXCEPTION 'not_paper: assignments are graded from each submission' USING ERRCODE = 'check_violation';
  END IF;
  IF v_assessment.status = 'archived' THEN
    RAISE EXCEPTION 'archived: this assessment is archived' USING ERRCODE = 'check_violation';
  END IF;
  IF p_release AND v_assessment.status <> 'published' THEN
    RAISE EXCEPTION 'not_published: publish the assessment before releasing marks' USING ERRCODE = 'check_violation';
  END IF;

  FOR v_row, v_n IN SELECT e, o FROM jsonb_array_elements(p_marks) WITH ORDINALITY AS x(e, o) LOOP
    IF jsonb_typeof(v_row) <> 'object'
       OR coalesce(v_row ->> 'student_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
      RAISE EXCEPTION 'invalid_input: row % has no valid student_id', v_n USING ERRCODE = 'check_violation';
    END IF;
    v_student := (v_row ->> 'student_id')::uuid;
    IF v_student = ANY (v_seen) THEN
      RAISE EXCEPTION 'invalid_input: a student is listed more than once' USING ERRCODE = 'check_violation';
    END IF;
    v_seen := v_seen || v_student;

    -- Score: a number, a numeric string, an empty string or null.
    v_score := NULL;
    IF jsonb_typeof(v_row -> 'score') = 'number' THEN
      v_score := (v_row ->> 'score')::numeric;
    ELSIF jsonb_typeof(v_row -> 'score') = 'string' AND btrim(v_row ->> 'score') <> '' THEN
      BEGIN
        v_score := btrim(v_row ->> 'score')::numeric;
      EXCEPTION WHEN invalid_text_representation THEN
        RAISE EXCEPTION 'invalid_score: row % has a score that is not a number', v_n USING ERRCODE = 'check_violation';
      END;
    ELSIF v_row ? 'score' AND jsonb_typeof(v_row -> 'score') NOT IN ('null', 'string') THEN
      RAISE EXCEPTION 'invalid_score: row % has a score that is not a number', v_n USING ERRCODE = 'check_violation';
    END IF;
    IF v_score IS NOT NULL AND (v_score < 0 OR v_score = 'NaN'::numeric) THEN
      RAISE EXCEPTION 'invalid_score: a score must be 0 or more' USING ERRCODE = 'check_violation';
    END IF;
    IF v_score IS NOT NULL AND v_score > v_assessment.max_score THEN
      RAISE EXCEPTION 'above_max: score % is above the maximum of %', v_score, v_assessment.max_score
        USING ERRCODE = 'check_violation';
    END IF;

    v_feedback := nullif(btrim(CASE WHEN jsonb_typeof(v_row -> 'feedback') = 'string' THEN v_row ->> 'feedback' END), '');
    IF length(v_feedback) > 2000 THEN
      RAISE EXCEPTION 'invalid_input: feedback must be 2000 characters or fewer' USING ERRCODE = 'check_violation';
    END IF;

    IF v_score IS NULL AND v_feedback IS NULL THEN
      v_skipped := v_skipped + 1;
      CONTINUE;
    END IF;
    IF p_release AND v_score IS NULL THEN
      RAISE EXCEPTION 'score_required: enter a score for every student before releasing' USING ERRCODE = 'check_violation';
    END IF;
    IF NOT public.teacher_can_grade_student(p_assessment_id, v_student) THEN
      RAISE EXCEPTION 'not_enrolled: a student is not actively enrolled in the class for this assessment'
        USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- released_at: the trigger (0009) replaces any value with now(), keeps the first release, refuses unrelease.
    INSERT INTO public.grades AS g (tenant_id, assessment_id, student_id, submission_id, score, feedback, released_at)
    VALUES (v_tenant, p_assessment_id, v_student, NULL, v_score, v_feedback, CASE WHEN p_release THEN now() END)
    ON CONFLICT (assessment_id, student_id) DO UPDATE
      SET score = EXCLUDED.score,
          feedback = EXCLUDED.feedback,
          released_at = coalesce(g.released_at, EXCLUDED.released_at)
    RETURNING g.released_at INTO v_released_at;

    v_saved := v_saved + 1;
    IF v_released_at IS NOT NULL THEN v_released := v_released + 1; END IF;
  END LOOP;

  IF v_saved = 0 THEN
    RAISE EXCEPTION 'invalid_input: enter at least one score' USING ERRCODE = 'check_violation';
  END IF;

  RETURN jsonb_build_object('saved', v_saved, 'released', v_released, 'skipped', v_skipped);
END;
$$;

REVOKE ALL ON FUNCTION public.save_paper_marks(uuid, jsonb, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_paper_marks(uuid, jsonb, boolean) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
