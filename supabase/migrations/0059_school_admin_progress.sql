-- 0059: School Admin Lesson Check progress. Practice only.
-- school_admin_lesson_check_progress filters by class, subject, and term
-- for the caller's school. Needs 0058.

BEGIN;

DO $$
BEGIN
  IF to_regprocedure('public.assert_active_school_admin()') IS NULL THEN
    RAISE EXCEPTION '0059 needs 0058 (assert_active_school_admin)';
  END IF;
  IF to_regprocedure('public.lesson_check_progress_rows(uuid, uuid)') IS NULL THEN
    RAISE EXCEPTION '0059 needs 0058 (lesson_check_progress_rows)';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.school_admin_lesson_check_progress(
  p_class_id uuid,
  p_subject_id uuid,
  p_term_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_tenant uuid := public.assert_active_school_admin();
BEGIN
  RETURN jsonb_build_object(
    'rows', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'class_id', cl.id,
        'class_name', cl.name,
        'subject_id', s.id,
        'subject_name', s.name,
        'term_id', t.id,
        'term_name', t.name,
        'lesson_id', l.id,
        'lesson_title', l.title,
        'learning_objective', l.learning_objective,
        'student_id', st.student ->> 'student_id',
        'student_name', st.student ->> 'student_name',
        'login_handle', st.student ->> 'login_handle',
        'viewed', (st.student ->> 'viewed')::boolean,
        'viewed_at', st.student ->> 'viewed_at',
        'has_check', (st.student ->> 'has_check')::boolean,
        'attempts_used', st.student -> 'attempts_used',
        'best_score_percent', st.student -> 'best_score_percent',
        'status', st.student ->> 'status',
        'needs_support', (st.student ->> 'needs_support')::boolean
      ) ORDER BY cl.name, s.name, l.title, st.student ->> 'student_name', st.student ->> 'student_id')
      FROM public.lessons l
      JOIN public.courses c ON c.id = l.course_id AND c.tenant_id = l.tenant_id
      JOIN public.class_subjects cs ON cs.id = c.class_subject_id AND cs.tenant_id = c.tenant_id
      JOIN public.classes cl ON cl.id = cs.class_id AND cl.tenant_id = cs.tenant_id
      JOIN public.subjects s ON s.id = cs.subject_id AND s.tenant_id = cs.tenant_id
      JOIN public.terms t ON t.id = c.term_id AND t.tenant_id = c.tenant_id
      CROSS JOIN LATERAL jsonb_array_elements(public.lesson_check_progress_rows(l.id, v_tenant)) AS st(student)
      WHERE l.tenant_id = v_tenant
        AND l.status = 'published'
        AND (p_class_id IS NULL OR cl.id = p_class_id)
        AND (p_subject_id IS NULL OR s.id = p_subject_id)
        AND (p_term_id IS NULL OR t.id = p_term_id)
    ), '[]'::jsonb)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.school_admin_lesson_check_progress(uuid, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.school_admin_lesson_check_progress(uuid, uuid, uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
