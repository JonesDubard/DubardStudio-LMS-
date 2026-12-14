-- 0047: who may open a lesson material's file, decided in one place.
--
--   lesson_material_file(p_material_id)
--     { "material_id", "name", "size_bytes", "mime_type", "storage_path" }
--     The app then signs a short-lived link for storage_path with the caller's own client, so the
--     storage rules (0009) are checked a second time when the link is made.
--
-- Who gets the file (each must still be an active member of the school in their token, checked in
-- the database because a removed member's token can last up to an hour):
--   school admin   any material of the school
--   teacher        materials of lessons in courses they are assigned to; a draft only if they wrote it
--                  (the same rule as the lesson_materials table, 0008)
--   student        materials of published lessons in their own classes (student_course_ids(), 0008)
--   parent         materials of published lessons in their children's classes (child_course_ids(), 0008)
-- Everyone else, a material with no file (a video link), a file blocked by the virus scan, and a
-- material that does not exist all get the same answer: not_found. So ids reveal nothing.
--
-- The course helpers the table and storage rules use (student_course_ids(), my_child_ids() and so
-- child_course_ids(), teacher_course_ids(), all from 0008) now also require an active membership, so a
-- removed member's token that is still valid can no longer read lesson files or their storage paths
-- through the tables either. Before, only the token's roles were checked there.
-- Still open (not lesson files, all of the school): the School Admin table rules check only the token,
-- so a removed School Admin keeps admin reads until their token expires (at most an hour).
--
-- Migration number: 0044 and 0045 are taken by open PRs (#181, #178), 0046 by US-062.
-- Safe to re-run. Needs 0008 and 0009.

BEGIN;

-- Is this person an active member of the school with this role, with an active profile?
-- (assert_active_teacher() and assert_active_student() check the same, and raise instead.)
CREATE OR REPLACE FUNCTION public.is_active_member(p_tenant uuid, p_uid uuid, p_role text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.memberships m
    JOIN public.profiles p ON p.id = m.profile_id AND p.tenant_id = m.tenant_id
    WHERE m.profile_id = p_uid AND m.tenant_id = p_tenant
      AND m.role::text = p_role AND m.status::text = 'active' AND p.status::text = 'active'
  )
$$;

REVOKE ALL ON FUNCTION public.is_active_member(uuid, uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.is_active_member(uuid, uuid, text) TO service_role;

CREATE OR REPLACE FUNCTION public.lesson_material_file(p_material_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_tenant uuid := public.jwt_tenant_id();
  v_uid uuid := auth.uid();
  r record;
  v_allowed boolean := false;
BEGIN
  IF v_tenant IS NOT NULL AND v_uid IS NOT NULL AND p_material_id IS NOT NULL THEN
    SELECT lm.id AS material_id, l.course_id, l.status::text AS lesson_status, l.created_by AS lesson_author,
           f.storage_path, f.original_name, f.size_bytes, f.mime_type, f.scan_status
    INTO r
    FROM public.lesson_materials lm
    JOIN public.lessons l ON l.id = lm.lesson_id AND l.tenant_id = lm.tenant_id
    JOIN public.files f ON f.id = lm.file_id AND f.tenant_id = lm.tenant_id
    WHERE lm.id = p_material_id AND lm.tenant_id = v_tenant;

    IF FOUND AND r.scan_status <> 'blocked' THEN
      v_allowed :=
        (public.jwt_has_role('school_admin') AND public.is_active_member(v_tenant, v_uid, 'school_admin'))
        OR (public.jwt_has_role('teacher') AND public.is_active_member(v_tenant, v_uid, 'teacher')
            AND r.course_id IN (SELECT public.teacher_course_ids())
            AND (r.lesson_status <> 'draft' OR r.lesson_author = v_uid))
        OR (r.lesson_status = 'published' AND public.jwt_has_role('student')
            AND public.is_active_member(v_tenant, v_uid, 'student')
            AND r.course_id IN (SELECT public.student_course_ids()))
        OR (r.lesson_status = 'published' AND public.jwt_has_role('parent')
            AND public.is_active_member(v_tenant, v_uid, 'parent')
            AND r.course_id IN (SELECT public.child_course_ids()));
    END IF;
  END IF;

  IF NOT v_allowed THEN
    RAISE EXCEPTION 'not_found: no such material' USING ERRCODE = 'no_data_found';
  END IF;

  RETURN jsonb_build_object(
    'material_id', r.material_id,
    'name', r.original_name,
    'size_bytes', r.size_bytes,
    'mime_type', r.mime_type,
    'storage_path', r.storage_path
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- The course helpers of 0008, now only for active members. Same answers otherwise.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.student_course_ids()
RETURNS SETOF uuid
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT public.enrolled_course_ids(ARRAY[(SELECT auth.uid())])
  WHERE public.is_active_member((SELECT public.jwt_tenant_id()), (SELECT auth.uid()), 'student')
$$;

CREATE OR REPLACE FUNCTION public.my_child_ids()
RETURNS SETOF uuid
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT pc.student_id
  FROM public.parent_children pc
  WHERE pc.parent_id = (SELECT auth.uid())
    AND pc.tenant_id = (SELECT public.jwt_tenant_id())
    AND public.is_active_member((SELECT public.jwt_tenant_id()), (SELECT auth.uid()), 'parent')
$$;

CREATE OR REPLACE FUNCTION public.teacher_course_ids()
RETURNS SETOF uuid
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT c.id
  FROM public.courses c
  JOIN public.teacher_assignments ta
    ON ta.class_subject_id = c.class_subject_id AND ta.tenant_id = c.tenant_id
  WHERE ta.teacher_id = (SELECT auth.uid())
    AND ta.tenant_id = (SELECT public.jwt_tenant_id())
    AND public.is_active_member((SELECT public.jwt_tenant_id()), (SELECT auth.uid()), 'teacher')
$$;

REVOKE ALL ON FUNCTION public.lesson_material_file(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.lesson_material_file(uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
