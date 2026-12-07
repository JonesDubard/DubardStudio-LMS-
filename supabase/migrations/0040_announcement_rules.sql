-- 0040: announcements, who sees and changes what, in the database (follows 0039)
--
-- 0039 let every member of the school read every announcement (the audience was filtered only
-- in the app), and let any teacher edit or delete anyone's announcement, with any author_id.
-- Now:
--   read    School Admin: all. Everyone: their own, and "all". Teachers: "teachers".
--           Students: "students". Parents: "parents".
--   create  a School Admin or teacher, as themselves (author_id = the signed-in user)
--   change  a School Admin: any announcement in the school. A teacher: only their own,
--   delete  and the author cannot be changed to someone else.
-- The school check (tenant_isolation, RESTRICTIVE) from 0039 stays as it is.
--
-- Safe to re-run. Needs 0039.

BEGIN;

DO $$
BEGIN
  IF to_regclass('public.announcements') IS NULL THEN
    RAISE EXCEPTION '0040 needs 0039 (announcements) applied first';
  END IF;
END $$;

DROP POLICY IF EXISTS announcements_select ON public.announcements;
CREATE POLICY announcements_select ON public.announcements
  FOR SELECT TO authenticated
  USING (
    (SELECT public.jwt_has_role('school_admin'))
    OR author_id = (SELECT auth.uid())
    OR audience = 'all'
    OR (audience = 'teachers' AND (SELECT public.jwt_has_role('teacher')))
    OR (audience = 'students' AND (SELECT public.jwt_has_role('student')))
    OR (audience = 'parents'  AND (SELECT public.jwt_has_role('parent')))
  );

DROP POLICY IF EXISTS announcements_admin_teacher_insert ON public.announcements;
CREATE POLICY announcements_admin_teacher_insert ON public.announcements
  FOR INSERT TO authenticated
  WITH CHECK (
    ((SELECT public.jwt_has_role('school_admin')) OR (SELECT public.jwt_has_role('teacher')))
    AND author_id = (SELECT auth.uid())
  );

DROP POLICY IF EXISTS announcements_admin_teacher_update ON public.announcements;
CREATE POLICY announcements_admin_teacher_update ON public.announcements
  FOR UPDATE TO authenticated
  USING (
    (SELECT public.jwt_has_role('school_admin'))
    OR ((SELECT public.jwt_has_role('teacher')) AND author_id = (SELECT auth.uid()))
  )
  WITH CHECK (
    (SELECT public.jwt_has_role('school_admin'))
    OR ((SELECT public.jwt_has_role('teacher')) AND author_id = (SELECT auth.uid()))
  );

DROP POLICY IF EXISTS announcements_admin_teacher_delete ON public.announcements;
CREATE POLICY announcements_admin_teacher_delete ON public.announcements
  FOR DELETE TO authenticated
  USING (
    (SELECT public.jwt_has_role('school_admin'))
    OR ((SELECT public.jwt_has_role('teacher')) AND author_id = (SELECT auth.uid()))
  );

-- The author of an announcement never changes, whoever edits it.
CREATE OR REPLACE FUNCTION public.announcements_keep_author()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF NEW.author_id IS DISTINCT FROM OLD.author_id THEN
    RAISE EXCEPTION 'author_id cannot be changed' USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.announcements_keep_author() FROM PUBLIC;

DROP TRIGGER IF EXISTS announcements_keep_author ON public.announcements;
CREATE TRIGGER announcements_keep_author
  BEFORE UPDATE OF author_id ON public.announcements
  FOR EACH ROW EXECUTE FUNCTION public.announcements_keep_author();

NOTIFY pgrst, 'reload schema';

COMMIT;
