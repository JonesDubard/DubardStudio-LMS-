-- 0055: Lesson Checks. Practice only. These tables are not read by report cards,
-- assessments, submissions, or grades.
--
-- A lesson may have one check with 1 to 5 questions. A check with 0 questions is
-- treated as no check. Students never select lesson_check_questions directly.
-- Correct answers are returned only after the second submitted attempt.
--
-- Needs 0008, 0043 (assert_active_student), 0045 (assert_active_teacher),
-- 0051 (lesson_views), 0054 (assert_active_parent, parent_child_courses).

BEGIN;

DO $$
DECLARE
  missing text[] := '{}';
BEGIN
  IF to_regclass('public.lessons') IS NULL THEN missing := missing || '0003 (lessons)'::text; END IF;
  IF to_regclass('public.lesson_views') IS NULL THEN missing := missing || '0051 (lesson_views)'::text; END IF;
  IF to_regprocedure('public.assert_active_student()') IS NULL THEN
    missing := missing || '0043 (assert_active_student)'::text;
  END IF;
  IF to_regprocedure('public.assert_active_teacher()') IS NULL THEN
    missing := missing || '0045 (assert_active_teacher)'::text;
  END IF;
  IF to_regprocedure('public.assert_active_parent()') IS NULL THEN
    missing := missing || '0054 (assert_active_parent)'::text;
  END IF;
  IF to_regprocedure('public.parent_child_courses(uuid, uuid)') IS NULL THEN
    missing := missing || '0054 (parent_child_courses)'::text;
  END IF;
  IF array_length(missing, 1) > 0 THEN
    RAISE EXCEPTION '0055 needs these applied first: %', array_to_string(missing, ', ');
  END IF;
END $$;

ALTER TABLE public.lessons
  ADD COLUMN IF NOT EXISTS learning_objective text,
  ADD COLUMN IF NOT EXISTS key_summary text;

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.lesson_checks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES public.tenants (id) ON DELETE CASCADE,
  lesson_id uuid NOT NULL,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT lesson_checks_lesson_key UNIQUE (lesson_id),
  CONSTRAINT lesson_checks_id_tenant_key UNIQUE (id, tenant_id),
  CONSTRAINT lesson_checks_lesson_tenant_fk
    FOREIGN KEY (lesson_id, tenant_id) REFERENCES public.lessons (id, tenant_id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS public.lesson_check_questions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES public.tenants (id) ON DELETE CASCADE,
  check_id uuid NOT NULL,
  position smallint NOT NULL,
  prompt text NOT NULL,
  question_type text NOT NULL,
  options jsonb,
  correct_option_index smallint,
  accepted_answers text[],
  CONSTRAINT lesson_check_questions_position CHECK (position BETWEEN 1 AND 5),
  CONSTRAINT lesson_check_questions_type CHECK (question_type IN ('mcq', 'short_text')),
  CONSTRAINT lesson_check_questions_prompt CHECK (length(btrim(prompt)) > 0),
  CONSTRAINT lesson_check_questions_check_position_key UNIQUE (check_id, position),
  CONSTRAINT lesson_check_questions_check_tenant_fk
    FOREIGN KEY (check_id, tenant_id) REFERENCES public.lesson_checks (id, tenant_id) ON DELETE CASCADE,
  CONSTRAINT lesson_check_questions_shape CHECK (
    (
      question_type = 'mcq'
      AND options IS NOT NULL
      AND jsonb_typeof(options) = 'array'
      AND jsonb_array_length(options) BETWEEN 2 AND 6
      AND correct_option_index IS NOT NULL
      AND correct_option_index BETWEEN 0 AND jsonb_array_length(options) - 1
      AND accepted_answers IS NULL
    )
    OR (
      question_type = 'short_text'
      AND options IS NULL
      AND correct_option_index IS NULL
      AND accepted_answers IS NOT NULL
      AND cardinality(accepted_answers) >= 1
    )
  )
);

CREATE TABLE IF NOT EXISTS public.lesson_check_attempts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES public.tenants (id) ON DELETE CASCADE,
  check_id uuid NOT NULL,
  student_id uuid NOT NULL,
  attempt_number smallint NOT NULL,
  answers jsonb NOT NULL,
  correct_count smallint NOT NULL,
  total_questions smallint NOT NULL,
  score_percent numeric(5, 2) NOT NULL,
  submitted_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT lesson_check_attempts_number CHECK (attempt_number IN (1, 2)),
  CONSTRAINT lesson_check_attempts_counts CHECK (
    total_questions BETWEEN 1 AND 5
    AND correct_count BETWEEN 0 AND total_questions
    AND score_percent BETWEEN 0 AND 100
  ),
  CONSTRAINT lesson_check_attempts_once UNIQUE (check_id, student_id, attempt_number),
  CONSTRAINT lesson_check_attempts_check_tenant_fk
    FOREIGN KEY (check_id, tenant_id) REFERENCES public.lesson_checks (id, tenant_id) ON DELETE CASCADE,
  CONSTRAINT lesson_check_attempts_student_tenant_fk
    FOREIGN KEY (student_id, tenant_id) REFERENCES public.profiles (id, tenant_id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS lesson_checks_tenant_id_idx ON public.lesson_checks (tenant_id);
CREATE INDEX IF NOT EXISTS lesson_check_questions_tenant_id_idx ON public.lesson_check_questions (tenant_id);
CREATE INDEX IF NOT EXISTS lesson_check_questions_check_id_idx ON public.lesson_check_questions (check_id);
CREATE INDEX IF NOT EXISTS lesson_check_attempts_tenant_id_idx ON public.lesson_check_attempts (tenant_id);
CREATE INDEX IF NOT EXISTS lesson_check_attempts_check_id_idx ON public.lesson_check_attempts (check_id);
CREATE INDEX IF NOT EXISTS lesson_check_attempts_student_id_idx ON public.lesson_check_attempts (student_id);

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.assert_active_school_admin()
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_tenant uuid := public.jwt_tenant_id();
  v_uid uuid := auth.uid();
BEGIN
  IF v_tenant IS NULL OR v_uid IS NULL OR NOT public.jwt_has_role('school_admin') OR NOT EXISTS (
    SELECT 1 FROM public.memberships m
    JOIN public.profiles p ON p.id = m.profile_id AND p.tenant_id = m.tenant_id
    WHERE m.profile_id = v_uid AND m.tenant_id = v_tenant
      AND m.role::text = 'school_admin' AND m.status::text = 'active' AND p.status::text = 'active'
  ) THEN
    RAISE EXCEPTION 'not_school_admin: only a school admin of this school can do this'
      USING ERRCODE = 'insufficient_privilege';
  END IF;
  RETURN v_tenant;
END;
$$;

CREATE OR REPLACE FUNCTION public.lesson_check_normalize(p_text text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT btrim(regexp_replace(regexp_replace(lower(coalesce(p_text, '')), '[[:punct:]]', '', 'g'), '\s+', ' ', 'g'));
$$;

CREATE OR REPLACE FUNCTION public.lesson_check_question_count(p_check_id uuid)
RETURNS integer
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT count(*)::integer FROM public.lesson_check_questions q WHERE q.check_id = p_check_id;
$$;

CREATE OR REPLACE FUNCTION public.lesson_check_best(p_check_id uuid, p_student_id uuid)
RETURNS TABLE (score_percent numeric, attempt_number smallint)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT a.score_percent, a.attempt_number
  FROM public.lesson_check_attempts a
  WHERE a.check_id = p_check_id AND a.student_id = p_student_id
  ORDER BY a.score_percent DESC, a.submitted_at ASC, a.attempt_number ASC
  LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.lesson_check_status(
  p_viewed boolean,
  p_has_check boolean,
  p_attempts integer,
  p_best numeric
)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT CASE
    WHEN NOT p_viewed THEN 'not_started'
    WHEN NOT p_has_check THEN 'completed'
    WHEN coalesce(p_attempts, 0) = 0 THEN 'in_progress'
    WHEN p_best < 60 THEN 'needs_support'
    ELSE 'completed'
  END;
$$;

-- A check with questions cannot be edited once any student has submitted.
-- Cascade deletes are allowed after the parent check or lesson is already gone.
CREATE OR REPLACE FUNCTION public.lesson_check_questions_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_check uuid := coalesce(NEW.check_id, OLD.check_id);
BEGIN
  IF TG_OP = 'DELETE' AND NOT EXISTS (
    SELECT 1 FROM public.lesson_checks c WHERE c.id = OLD.check_id
  ) THEN
    RETURN OLD;
  END IF;
  IF EXISTS (SELECT 1 FROM public.lesson_check_attempts a WHERE a.check_id = v_check) THEN
    RAISE EXCEPTION 'lesson_check_locked: students have started this check'
      USING ERRCODE = 'check_violation';
  END IF;
  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.lesson_check_questions_max()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF (SELECT count(*) FROM public.lesson_check_questions q WHERE q.check_id = NEW.check_id) >= 5 THEN
    RAISE EXCEPTION 'lesson_check_max_questions: a check can have at most 5 questions'
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.lesson_checks_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'DELETE' AND NOT EXISTS (
    SELECT 1 FROM public.lessons l WHERE l.id = OLD.lesson_id
  ) THEN
    RETURN OLD;
  END IF;
  -- Deleting the check is allowed after attempts: questions and attempts cascade.
  -- Updating the check row stays locked once a student has started.
  IF TG_OP = 'UPDATE' AND EXISTS (
    SELECT 1 FROM public.lesson_check_attempts a WHERE a.check_id = OLD.id
  ) THEN
    RAISE EXCEPTION 'lesson_check_locked: students have started this check'
      USING ERRCODE = 'check_violation';
  END IF;
  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS lesson_check_questions_max ON public.lesson_check_questions;
CREATE TRIGGER lesson_check_questions_max
  BEFORE INSERT ON public.lesson_check_questions
  FOR EACH ROW EXECUTE FUNCTION public.lesson_check_questions_max();

DROP TRIGGER IF EXISTS lesson_check_questions_guard ON public.lesson_check_questions;
CREATE TRIGGER lesson_check_questions_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.lesson_check_questions
  FOR EACH ROW EXECUTE FUNCTION public.lesson_check_questions_guard();

DROP TRIGGER IF EXISTS lesson_checks_guard ON public.lesson_checks;
CREATE TRIGGER lesson_checks_guard
  BEFORE UPDATE OR DELETE ON public.lesson_checks
  FOR EACH ROW EXECUTE FUNCTION public.lesson_checks_guard();

REVOKE ALL ON FUNCTION public.assert_active_school_admin() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lesson_check_normalize(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lesson_check_question_count(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lesson_check_best(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lesson_check_status(boolean, boolean, integer, numeric) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lesson_check_questions_guard() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lesson_check_questions_max() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lesson_checks_guard() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.assert_active_school_admin() TO service_role;
GRANT EXECUTE ON FUNCTION public.lesson_check_normalize(text) TO service_role;
GRANT EXECUTE ON FUNCTION public.lesson_check_question_count(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.lesson_check_best(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.lesson_check_status(boolean, boolean, integer, numeric) TO service_role;

-- ---------------------------------------------------------------------------
-- RLS
-- Students and parents cannot select questions. Attempts are readable by the
-- student, the linked parent, and the school admin. Teachers read progress
-- through the RPC, because they have no lesson_views policy.
-- ---------------------------------------------------------------------------

ALTER TABLE public.lesson_checks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lesson_check_questions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lesson_check_attempts ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS tenant_isolation ON public.lesson_checks;
CREATE POLICY tenant_isolation ON public.lesson_checks
  AS RESTRICTIVE FOR ALL TO authenticated
  USING (tenant_id = (SELECT public.jwt_tenant_id()))
  WITH CHECK (tenant_id = (SELECT public.jwt_tenant_id()));

DROP POLICY IF EXISTS tenant_isolation ON public.lesson_check_questions;
CREATE POLICY tenant_isolation ON public.lesson_check_questions
  AS RESTRICTIVE FOR ALL TO authenticated
  USING (tenant_id = (SELECT public.jwt_tenant_id()))
  WITH CHECK (tenant_id = (SELECT public.jwt_tenant_id()));

DROP POLICY IF EXISTS tenant_isolation ON public.lesson_check_attempts;
CREATE POLICY tenant_isolation ON public.lesson_check_attempts
  AS RESTRICTIVE FOR ALL TO authenticated
  USING (tenant_id = (SELECT public.jwt_tenant_id()))
  WITH CHECK (tenant_id = (SELECT public.jwt_tenant_id()));

DROP POLICY IF EXISTS lesson_checks_teacher_all ON public.lesson_checks;
CREATE POLICY lesson_checks_teacher_all ON public.lesson_checks
  FOR ALL TO authenticated
  USING (
    (SELECT public.jwt_has_role('teacher'))
    AND EXISTS (
      SELECT 1 FROM public.lessons l
      WHERE l.id = lesson_id
        AND l.tenant_id = lesson_checks.tenant_id
        AND l.created_by = (SELECT auth.uid())
        AND l.course_id IN (SELECT public.teacher_course_ids())
    )
  )
  WITH CHECK (
    (SELECT public.jwt_has_role('teacher'))
    AND EXISTS (
      SELECT 1 FROM public.lessons l
      WHERE l.id = lesson_id
        AND l.tenant_id = lesson_checks.tenant_id
        AND l.created_by = (SELECT auth.uid())
        AND l.course_id IN (SELECT public.teacher_course_ids())
    )
  );

DROP POLICY IF EXISTS lesson_checks_admin_all ON public.lesson_checks;
CREATE POLICY lesson_checks_admin_all ON public.lesson_checks
  FOR ALL TO authenticated
  USING ((SELECT public.jwt_has_role('school_admin')))
  WITH CHECK ((SELECT public.jwt_has_role('school_admin')));

DROP POLICY IF EXISTS lesson_check_questions_teacher_all ON public.lesson_check_questions;
CREATE POLICY lesson_check_questions_teacher_all ON public.lesson_check_questions
  FOR ALL TO authenticated
  USING (
    (SELECT public.jwt_has_role('teacher'))
    AND EXISTS (
      SELECT 1
      FROM public.lesson_checks c
      JOIN public.lessons l ON l.id = c.lesson_id AND l.tenant_id = c.tenant_id
      WHERE c.id = check_id
        AND l.created_by = (SELECT auth.uid())
        AND l.course_id IN (SELECT public.teacher_course_ids())
    )
  )
  WITH CHECK (
    (SELECT public.jwt_has_role('teacher'))
    AND EXISTS (
      SELECT 1
      FROM public.lesson_checks c
      JOIN public.lessons l ON l.id = c.lesson_id AND l.tenant_id = c.tenant_id
      WHERE c.id = check_id
        AND l.created_by = (SELECT auth.uid())
        AND l.course_id IN (SELECT public.teacher_course_ids())
    )
  );

DROP POLICY IF EXISTS lesson_check_questions_admin_all ON public.lesson_check_questions;
CREATE POLICY lesson_check_questions_admin_all ON public.lesson_check_questions
  FOR ALL TO authenticated
  USING ((SELECT public.jwt_has_role('school_admin')))
  WITH CHECK ((SELECT public.jwt_has_role('school_admin')));

DROP POLICY IF EXISTS lesson_check_attempts_student_select ON public.lesson_check_attempts;
CREATE POLICY lesson_check_attempts_student_select ON public.lesson_check_attempts
  FOR SELECT TO authenticated
  USING (
    (SELECT public.jwt_has_role('student'))
    AND student_id = (SELECT auth.uid())
  );

DROP POLICY IF EXISTS lesson_check_attempts_parent_select ON public.lesson_check_attempts;
CREATE POLICY lesson_check_attempts_parent_select ON public.lesson_check_attempts
  FOR SELECT TO authenticated
  USING (
    (SELECT public.jwt_has_role('parent'))
    AND student_id IN (SELECT public.my_child_ids())
  );

DROP POLICY IF EXISTS lesson_check_attempts_admin_select ON public.lesson_check_attempts;
CREATE POLICY lesson_check_attempts_admin_select ON public.lesson_check_attempts
  FOR SELECT TO authenticated
  USING ((SELECT public.jwt_has_role('school_admin')));

REVOKE ALL ON TABLE public.lesson_checks FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.lesson_check_questions FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.lesson_check_attempts FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.lesson_checks TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.lesson_check_questions TO authenticated;
GRANT SELECT ON TABLE public.lesson_check_attempts TO authenticated;
GRANT ALL ON TABLE public.lesson_checks TO service_role;
GRANT ALL ON TABLE public.lesson_check_questions TO service_role;
GRANT ALL ON TABLE public.lesson_check_attempts TO service_role;

-- ---------------------------------------------------------------------------
-- Student RPCs
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.lesson_check_reveal(p_check_id uuid, p_student_id uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'question_id', q.id,
    'position', q.position,
    'question_type', q.question_type,
    'correct_option_index', q.correct_option_index,
    'accepted_answers', to_jsonb(q.accepted_answers),
    'attempts', (
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'attempt_number', a.attempt_number,
        'answer', (
          SELECT ans
          FROM jsonb_array_elements(a.answers) ans
          WHERE ans ->> 'question_id' = q.id::text
        )
      ) ORDER BY a.attempt_number), '[]'::jsonb)
      FROM public.lesson_check_attempts a
      WHERE a.check_id = p_check_id AND a.student_id = p_student_id
    )
  ) ORDER BY q.position), '[]'::jsonb)
  FROM public.lesson_check_questions q
  WHERE q.check_id = p_check_id;
$$;

CREATE OR REPLACE FUNCTION public.get_student_lesson_check(p_lesson_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_tenant uuid := public.assert_active_student();
  v_uid uuid := auth.uid();
  v_check public.lesson_checks%ROWTYPE;
  v_count integer;
  v_used integer;
  v_best numeric;
  v_questions jsonb;
BEGIN
  IF p_lesson_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.lessons l
    WHERE l.id = p_lesson_id
      AND l.tenant_id = v_tenant
      AND l.status = 'published'
      AND l.course_id IN (SELECT public.student_course_ids())
  ) THEN
    RAISE EXCEPTION 'not_found: no such lesson' USING ERRCODE = 'no_data_found';
  END IF;

  SELECT * INTO v_check
  FROM public.lesson_checks c
  WHERE c.lesson_id = p_lesson_id AND c.tenant_id = v_tenant;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('has_check', false);
  END IF;

  v_count := public.lesson_check_question_count(v_check.id);
  IF v_count = 0 THEN
    RETURN jsonb_build_object('has_check', false);
  END IF;

  SELECT count(*)::integer INTO v_used
  FROM public.lesson_check_attempts a
  WHERE a.check_id = v_check.id AND a.student_id = v_uid;

  SELECT b.score_percent INTO v_best
  FROM public.lesson_check_best(v_check.id, v_uid) b;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id', q.id,
    'position', q.position,
    'prompt', q.prompt,
    'question_type', q.question_type,
    'options', q.options
  ) ORDER BY q.position), '[]'::jsonb)
  INTO v_questions
  FROM public.lesson_check_questions q
  WHERE q.check_id = v_check.id;

  RETURN jsonb_build_object(
    'has_check', true,
    'check_id', v_check.id,
    'lesson_id', p_lesson_id,
    'questions', v_questions,
    'attempts_used', v_used,
    'attempts_remaining', greatest(2 - v_used, 0),
    'best_score_percent', v_best,
    'reveal', CASE WHEN v_used >= 2 THEN public.lesson_check_reveal(v_check.id, v_uid) ELSE NULL END
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.submit_lesson_check_attempt(p_lesson_id uuid, p_answers jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_tenant uuid := public.assert_active_student();
  v_uid uuid := auth.uid();
  v_check public.lesson_checks%ROWTYPE;
  v_count integer;
  v_used integer;
  v_next smallint;
  v_correct integer := 0;
  v_score numeric(5, 2);
  v_best numeric;
  q record;
  v_answer jsonb;
  v_seen uuid[] := '{}';
  v_qid uuid;
BEGIN
  IF p_lesson_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.lessons l
    WHERE l.id = p_lesson_id
      AND l.tenant_id = v_tenant
      AND l.status = 'published'
      AND l.course_id IN (SELECT public.student_course_ids())
  ) THEN
    RAISE EXCEPTION 'not_found: no such lesson' USING ERRCODE = 'no_data_found';
  END IF;

  SELECT * INTO v_check
  FROM public.lesson_checks c
  WHERE c.lesson_id = p_lesson_id AND c.tenant_id = v_tenant
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found: this lesson has no check' USING ERRCODE = 'no_data_found';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(v_check.id::text || v_uid::text, 0));

  v_count := public.lesson_check_question_count(v_check.id);
  IF v_count = 0 THEN
    RAISE EXCEPTION 'not_found: this lesson has no check' USING ERRCODE = 'no_data_found';
  END IF;

  SELECT count(*)::integer INTO v_used
  FROM public.lesson_check_attempts a
  WHERE a.check_id = v_check.id AND a.student_id = v_uid;

  IF v_used >= 2 THEN
    RAISE EXCEPTION 'no_attempts_remaining: both attempts are already submitted'
      USING ERRCODE = 'check_violation';
  END IF;

  IF p_answers IS NULL OR jsonb_typeof(p_answers) <> 'array' OR jsonb_array_length(p_answers) <> v_count THEN
    RAISE EXCEPTION 'invalid_answers: answer every question once'
      USING ERRCODE = 'check_violation';
  END IF;

  IF (
    SELECT count(DISTINCT ans ->> 'question_id')
    FROM jsonb_array_elements(p_answers) ans
  ) <> v_count THEN
    RAISE EXCEPTION 'invalid_answers: answer every question once'
      USING ERRCODE = 'check_violation';
  END IF;

  FOR q IN
    SELECT * FROM public.lesson_check_questions
    WHERE check_id = v_check.id
    ORDER BY position
  LOOP
    SELECT ans INTO v_answer
    FROM jsonb_array_elements(p_answers) ans
    WHERE ans ->> 'question_id' = q.id::text;

    IF v_answer IS NULL THEN
      RAISE EXCEPTION 'invalid_answers: answer every question once'
        USING ERRCODE = 'check_violation';
    END IF;
    v_seen := v_seen || q.id;

    IF q.question_type = 'mcq' THEN
      IF jsonb_typeof(v_answer -> 'option_index') <> 'number'
         OR (v_answer ->> 'option_index') !~ '^[0-9]+$'
         OR (v_answer ->> 'option_index')::integer >= jsonb_array_length(q.options) THEN
        RAISE EXCEPTION 'invalid_answers: choose one option'
          USING ERRCODE = 'check_violation';
      END IF;
      IF (v_answer ->> 'option_index')::integer = q.correct_option_index THEN
        v_correct := v_correct + 1;
      END IF;
    ELSE
      IF jsonb_typeof(v_answer -> 'text') <> 'string' THEN
        RAISE EXCEPTION 'invalid_answers: write an answer'
          USING ERRCODE = 'check_violation';
      END IF;
      IF EXISTS (
        SELECT 1
        FROM unnest(q.accepted_answers) accepted
        WHERE public.lesson_check_normalize(accepted) = public.lesson_check_normalize(v_answer ->> 'text')
          AND public.lesson_check_normalize(accepted) <> ''
      ) THEN
        v_correct := v_correct + 1;
      END IF;
    END IF;
  END LOOP;

  IF cardinality(v_seen) <> v_count THEN
    RAISE EXCEPTION 'invalid_answers: answer every question once'
      USING ERRCODE = 'check_violation';
  END IF;

  v_next := (v_used + 1)::smallint;
  v_score := round((v_correct * 100.0) / v_count, 2);

  BEGIN
    INSERT INTO public.lesson_check_attempts (
      tenant_id, check_id, student_id, attempt_number, answers,
      correct_count, total_questions, score_percent
    ) VALUES (
      v_tenant, v_check.id, v_uid, v_next, p_answers,
      v_correct, v_count, v_score
    );
  EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'duplicate_submit: this attempt was already saved'
      USING ERRCODE = 'unique_violation';
  END;

  SELECT b.score_percent INTO v_best
  FROM public.lesson_check_best(v_check.id, v_uid) b;

  RETURN jsonb_build_object(
    'attempt_number', v_next,
    'correct_count', v_correct,
    'total_questions', v_count,
    'score_percent', v_score,
    'best_score_percent', v_best,
    'attempts_remaining', 2 - v_next,
    'is_final', v_next = 2,
    'reveal', CASE WHEN v_next = 2 THEN public.lesson_check_reveal(v_check.id, v_uid) ELSE NULL END
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- Teacher, school admin, and parent progress
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.lesson_check_progress_rows(p_lesson_id uuid, p_tenant uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'student_id', e.student_id,
    'student_name', coalesce(nullif(btrim(p.full_name), ''), 'Student'),
    'login_handle', p.login_handle,
    'viewed', v.student_id IS NOT NULL,
    'viewed_at', v.viewed_at,
    'has_check', coalesce(chk.has_check, false),
    'attempts_used', CASE WHEN coalesce(chk.has_check, false) THEN coalesce(att.attempts_used, 0) ELSE NULL END,
    'best_score_percent', CASE WHEN coalesce(chk.has_check, false) THEN best.score_percent ELSE NULL END,
    'status', public.lesson_check_status(
      v.student_id IS NOT NULL,
      coalesce(chk.has_check, false),
      coalesce(att.attempts_used, 0),
      best.score_percent
    ),
    'needs_support', public.lesson_check_status(
      v.student_id IS NOT NULL,
      coalesce(chk.has_check, false),
      coalesce(att.attempts_used, 0),
      best.score_percent
    ) = 'needs_support'
  ) ORDER BY p.full_name, e.student_id), '[]'::jsonb)
  FROM public.lessons l
  JOIN public.courses c ON c.id = l.course_id AND c.tenant_id = l.tenant_id
  JOIN public.class_subjects cs ON cs.id = c.class_subject_id AND cs.tenant_id = c.tenant_id
  JOIN public.terms t ON t.id = c.term_id AND t.tenant_id = c.tenant_id
  JOIN public.enrollments e
    ON e.class_id = cs.class_id
   AND e.academic_year_id = t.academic_year_id
   AND e.tenant_id = l.tenant_id
   AND e.status::text = 'active'
  JOIN public.memberships m
    ON m.profile_id = e.student_id AND m.tenant_id = e.tenant_id
   AND m.role::text = 'student' AND m.status::text = 'active'
  JOIN public.profiles p ON p.id = e.student_id AND p.tenant_id = e.tenant_id AND p.status::text = 'active'
  LEFT JOIN public.lesson_views v
    ON v.lesson_id = l.id AND v.student_id = e.student_id AND v.tenant_id = l.tenant_id
  LEFT JOIN LATERAL (
    SELECT c2.id AS check_id, public.lesson_check_question_count(c2.id) > 0 AS has_check
    FROM public.lesson_checks c2
    WHERE c2.lesson_id = l.id AND c2.tenant_id = l.tenant_id
  ) chk ON true
  LEFT JOIN LATERAL (
    SELECT count(*)::integer AS attempts_used
    FROM public.lesson_check_attempts a
    WHERE a.check_id = chk.check_id AND a.student_id = e.student_id
  ) att ON true
  LEFT JOIN LATERAL public.lesson_check_best(chk.check_id, e.student_id) best ON true
  WHERE l.id = p_lesson_id AND l.tenant_id = p_tenant;
$$;

CREATE OR REPLACE FUNCTION public.teacher_lesson_check_progress(p_lesson_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_tenant uuid;
  v_lesson public.lessons%ROWTYPE;
BEGIN
  IF public.jwt_has_role('school_admin') THEN
    v_tenant := public.assert_active_school_admin();
  ELSIF public.jwt_has_role('teacher') THEN
    v_tenant := public.assert_active_teacher();
  ELSE
    RAISE EXCEPTION 'not_allowed: only a teacher or school admin can read check progress'
      USING ERRCODE = 'insufficient_privilege';
  END IF;

  SELECT * INTO v_lesson
  FROM public.lessons l
  WHERE l.id = p_lesson_id AND l.tenant_id = v_tenant;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found: no such lesson' USING ERRCODE = 'no_data_found';
  END IF;

  IF public.jwt_has_role('teacher') AND NOT public.jwt_has_role('school_admin')
     AND v_lesson.course_id NOT IN (SELECT public.teacher_course_ids()) THEN
    RAISE EXCEPTION 'not_found: no such lesson' USING ERRCODE = 'no_data_found';
  END IF;

  RETURN jsonb_build_object(
    'lesson_id', v_lesson.id,
    'learning_objective', v_lesson.learning_objective,
    'key_summary', v_lesson.key_summary,
    'students', public.lesson_check_progress_rows(v_lesson.id, v_tenant)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.parent_child_progress(p_child_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_tenant uuid := public.assert_active_parent();
  v_courses uuid[];
BEGIN
  v_courses := public.parent_child_courses(v_tenant, p_child_id);

  RETURN jsonb_build_object(
    'child_id', p_child_id,
    'lessons', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'lesson_id', l.id,
        'title', l.title,
        'learning_objective', l.learning_objective,
        'key_summary', l.key_summary,
        'class_name', cl.name,
        'subject_name', s.name,
        'viewed', v.student_id IS NOT NULL,
        'viewed_at', v.viewed_at,
        'has_check', coalesce(chk.has_check, false),
        'attempts_used', CASE WHEN coalesce(chk.has_check, false) THEN coalesce(att.attempts_used, 0) ELSE NULL END,
        'best_score_percent', CASE WHEN coalesce(chk.has_check, false) THEN best.score_percent ELSE NULL END,
        'status', public.lesson_check_status(
          v.student_id IS NOT NULL,
          coalesce(chk.has_check, false),
          coalesce(att.attempts_used, 0),
          best.score_percent
        )
      ) ORDER BY l.published_at DESC, l.id DESC)
      FROM public.lessons l
      JOIN public.courses c ON c.id = l.course_id AND c.tenant_id = l.tenant_id
      JOIN public.class_subjects cs ON cs.id = c.class_subject_id AND cs.tenant_id = c.tenant_id
      JOIN public.classes cl ON cl.id = cs.class_id AND cl.tenant_id = cs.tenant_id
      JOIN public.subjects s ON s.id = cs.subject_id AND s.tenant_id = cs.tenant_id
      LEFT JOIN public.lesson_views v
        ON v.lesson_id = l.id AND v.student_id = p_child_id AND v.tenant_id = l.tenant_id
      LEFT JOIN LATERAL (
        SELECT c2.id AS check_id, public.lesson_check_question_count(c2.id) > 0 AS has_check
        FROM public.lesson_checks c2
        WHERE c2.lesson_id = l.id AND c2.tenant_id = l.tenant_id
      ) chk ON true
      LEFT JOIN LATERAL (
        SELECT count(*)::integer AS attempts_used
        FROM public.lesson_check_attempts a
        WHERE a.check_id = chk.check_id AND a.student_id = p_child_id
      ) att ON true
      LEFT JOIN LATERAL public.lesson_check_best(chk.check_id, p_child_id) best ON true
      WHERE l.tenant_id = v_tenant
        AND l.course_id = ANY (v_courses)
        AND l.status = 'published'
    ), '[]'::jsonb)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.lesson_check_reveal(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lesson_check_progress_rows(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.lesson_check_reveal(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.lesson_check_progress_rows(uuid, uuid) TO service_role;

REVOKE ALL ON FUNCTION public.get_student_lesson_check(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.submit_lesson_check_attempt(uuid, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.teacher_lesson_check_progress(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.parent_child_progress(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_student_lesson_check(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.submit_lesson_check_attempt(uuid, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.teacher_lesson_check_progress(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.parent_child_progress(uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
