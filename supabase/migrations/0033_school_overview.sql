-- 0033: school overview for School Admins (US-038).
--   my_school_overview()   one call: counts for the admin's own school + setup progress
--
-- Returns one JSON object:
--   { "tenant_id": "<school>",
--     "counts": { "teachers": 0, "students": 0, "admins": 0, "published_lessons": 0, "assignments": 0 },
--     "setup":  <same object as my_school_setup(): onboarding_status + the four steps (US-010)> }
--
-- What each count means (all for the caller's school only):
--   teachers, students, admins  people with an active membership in that role AND an active profile
--                               (invited, suspended and removed people are not counted). A person who
--                               is both teacher and School Admin counts once in each.
--   published_lessons           lessons with status 'published' (drafts and archived are not counted)
--   assignments                 published assessments of type 'assignment' (quizzes, tests and exams
--                               are not counted, and neither are drafts)
--
-- Who may call it: a School Admin only. The school comes from the caller's token and is checked
-- against the database by assert_school_admin() (the school setup migration, US-010), so another school's admin, a teacher, a
-- student, a parent, a Platform Admin and a removed admin whose token is still valid are all
-- refused with "not_school_admin". There is no school parameter, so nobody can ask for another school.
-- It returns a few numbers, not a list, so the paging helper (NF-13) does not apply.
--
-- Needs the school setup migration (US-010; 0028_school_setup_steps.sql in the repo) applied first:
-- it defines assert_school_admin() and school_setup_report(). Safe to re-run.

BEGIN;

DO $$
BEGIN
  IF to_regprocedure('public.assert_school_admin()') IS NULL
     OR to_regprocedure('public.school_setup_report(uuid)') IS NULL THEN
    RAISE EXCEPTION '0033 needs the school setup migration (US-010: assert_school_admin, school_setup_report) applied first';
  END IF;
END $$;

-- Not STABLE: the setup report refreshes tenants.onboarding_status when it is out of date.
CREATE OR REPLACE FUNCTION public.my_school_overview()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_tenant uuid := public.assert_school_admin();
BEGIN
  RETURN jsonb_build_object(
    'tenant_id', v_tenant,
    'counts', jsonb_build_object(
      'teachers', (
        SELECT count(*) FROM public.memberships m
        JOIN public.profiles p ON p.id = m.profile_id AND p.tenant_id = m.tenant_id
        WHERE m.tenant_id = v_tenant AND m.role::text = 'teacher'
          AND m.status::text = 'active' AND p.status::text = 'active'),
      'students', (
        SELECT count(*) FROM public.memberships m
        JOIN public.profiles p ON p.id = m.profile_id AND p.tenant_id = m.tenant_id
        WHERE m.tenant_id = v_tenant AND m.role::text = 'student'
          AND m.status::text = 'active' AND p.status::text = 'active'),
      'admins', (
        SELECT count(*) FROM public.memberships m
        JOIN public.profiles p ON p.id = m.profile_id AND p.tenant_id = m.tenant_id
        WHERE m.tenant_id = v_tenant AND m.role::text = 'school_admin'
          AND m.status::text = 'active' AND p.status::text = 'active'),
      'published_lessons', (
        SELECT count(*) FROM public.lessons l
        WHERE l.tenant_id = v_tenant AND l.status::text = 'published'),
      'assignments', (
        SELECT count(*) FROM public.assessments a
        WHERE a.tenant_id = v_tenant AND a.type::text = 'assignment' AND a.status::text = 'published')
    ),
    'setup', public.school_setup_report(v_tenant)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.my_school_overview() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_school_overview() TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;