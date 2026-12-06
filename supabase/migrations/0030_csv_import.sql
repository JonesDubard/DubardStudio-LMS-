-- 0030: CSV import runs as a background job (US-032b).
--
-- A School Admin confirms a checked CSV (US-032a). start_csv_import() saves it as a
-- 'csv_import' job (0029). The worker then calls import_csv_row() once per row:
--
--   teacher row   create an invitation (role teacher). If the row names a class and a
--                 subject, the teacher is assigned to that class subject on accept
--   student row   create an invitation (role student) that remembers the class and the
--                 current academic year, so the student is put in the class on accept
--   parent_email  reuse the parent if they are already in this school, or their open
--                 invite, or create ONE parent invite for the whole file. The parent is
--                 linked to each child. A bad parent_email is reported on that row and
--                 never blocks the student.
--
-- Invited people have no account yet, so enrolments and parent links can't be made at
-- import time. They are saved on the invitation / in pending_parent_links, and the
-- trigger at the bottom makes them when the invite is accepted (US-001's
-- accept_invitation() sets status = 'accepted' after the profile and membership exist).
--
-- Emails: import_csv_row() only writes to the database and says which invites to email.
-- The worker sends them with the shared invite email (US-008b) and then calls
-- mark_invitation_sent(). On a retry after a crash, an invite that was saved but never
-- emailed gets a new link (the old one never left the server) and is sent then.
--
-- Error codes at the start of messages: not_school_admin, invalid_people, invalid_rows,
-- too_many_items, job_not_found. Row outcomes (in job_items.error): see import_csv_row().
--
-- Needs 0008, 0016 (accept_invitation), 0029. Safe to re-run.
-- CSV columns (Tiky's import screen): first_name + last_name become name, class_name becomes
-- class, subject_name becomes subject (lib/import/csv-import-job.ts does the mapping).

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Where an invited student or teacher goes
-- ---------------------------------------------------------------------------
ALTER TABLE public.invitations ADD COLUMN IF NOT EXISTS class_id uuid;
ALTER TABLE public.invitations ADD COLUMN IF NOT EXISTS academic_year_id uuid;
ALTER TABLE public.invitations ADD COLUMN IF NOT EXISTS class_subject_id uuid;

ALTER TABLE public.invitations DROP CONSTRAINT IF EXISTS invitations_class_tenant_fk;
ALTER TABLE public.invitations ADD CONSTRAINT invitations_class_tenant_fk
  FOREIGN KEY (class_id, tenant_id) REFERENCES public.classes (id, tenant_id) ON DELETE SET NULL (class_id);
ALTER TABLE public.invitations DROP CONSTRAINT IF EXISTS invitations_academic_year_tenant_fk;
ALTER TABLE public.invitations ADD CONSTRAINT invitations_academic_year_tenant_fk
  FOREIGN KEY (academic_year_id, tenant_id) REFERENCES public.academic_years (id, tenant_id)
  ON DELETE SET NULL (academic_year_id);
ALTER TABLE public.invitations DROP CONSTRAINT IF EXISTS invitations_class_subject_tenant_fk;
ALTER TABLE public.invitations ADD CONSTRAINT invitations_class_subject_tenant_fk
  FOREIGN KEY (class_subject_id, tenant_id) REFERENCES public.class_subjects (id, tenant_id)
  ON DELETE SET NULL (class_subject_id);
ALTER TABLE public.invitations DROP CONSTRAINT IF EXISTS invitations_class_only_for_students;
ALTER TABLE public.invitations ADD CONSTRAINT invitations_class_only_for_students
  CHECK ((class_id IS NULL AND academic_year_id IS NULL) OR role = 'student');
ALTER TABLE public.invitations DROP CONSTRAINT IF EXISTS invitations_class_subject_only_for_teachers;
ALTER TABLE public.invitations ADD CONSTRAINT invitations_class_subject_only_for_teachers
  CHECK (class_subject_id IS NULL OR role = 'teacher');

-- ---------------------------------------------------------------------------
-- 2. Parent links waiting for an invite to be accepted
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.pending_parent_links (
  id                     uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id              uuid NOT NULL REFERENCES public.tenants (id),
  student_invitation_id  uuid NOT NULL,
  -- Exactly one of these: a parent already in the school, or the parent's invite.
  parent_id              uuid,
  parent_invitation_id   uuid,
  job_id                 uuid,
  -- true = this student's row created the parent invite, so this row sends its email.
  created_parent_invite  boolean NOT NULL DEFAULT false,
  created_at             timestamptz NOT NULL DEFAULT now(),
  linked_at              timestamptz,
  CONSTRAINT pending_parent_links_one_parent
    CHECK ((parent_id IS NULL) <> (parent_invitation_id IS NULL)),
  CONSTRAINT pending_parent_links_student_inv_fk
    FOREIGN KEY (student_invitation_id, tenant_id) REFERENCES public.invitations (id, tenant_id) ON DELETE CASCADE,
  CONSTRAINT pending_parent_links_parent_inv_fk
    FOREIGN KEY (parent_invitation_id, tenant_id) REFERENCES public.invitations (id, tenant_id) ON DELETE CASCADE,
  CONSTRAINT pending_parent_links_parent_fk
    FOREIGN KEY (parent_id, tenant_id) REFERENCES public.profiles (id, tenant_id) ON DELETE CASCADE,
  CONSTRAINT pending_parent_links_job_fk
    FOREIGN KEY (job_id, tenant_id) REFERENCES public.jobs (id, tenant_id) ON DELETE SET NULL (job_id)
);

-- One parent link per student invite (the CSV has one parent_email column).
CREATE UNIQUE INDEX IF NOT EXISTS pending_parent_links_one_per_student
  ON public.pending_parent_links (student_invitation_id);
CREATE INDEX IF NOT EXISTS pending_parent_links_tenant_id_idx ON public.pending_parent_links (tenant_id);
CREATE INDEX IF NOT EXISTS pending_parent_links_parent_inv_idx
  ON public.pending_parent_links (parent_invitation_id) WHERE parent_invitation_id IS NOT NULL;

ALTER TABLE public.pending_parent_links ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_isolation ON public.pending_parent_links;
CREATE POLICY tenant_isolation ON public.pending_parent_links AS RESTRICTIVE FOR ALL TO authenticated
  USING (tenant_id = (SELECT public.jwt_tenant_id()));
DROP POLICY IF EXISTS pending_parent_links_admin_read ON public.pending_parent_links;
CREATE POLICY pending_parent_links_admin_read ON public.pending_parent_links FOR SELECT TO authenticated
  USING ((SELECT public.jwt_has_role('school_admin')));

REVOKE ALL ON TABLE public.pending_parent_links FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.pending_parent_links TO authenticated;
GRANT ALL ON TABLE public.pending_parent_links TO service_role;

-- Users may read where an invited student goes (same as the other invitation columns).
GRANT SELECT (class_id, academic_year_id, class_subject_id) ON TABLE public.invitations TO authenticated;

-- ---------------------------------------------------------------------------
-- 2b. Two shared rules (used by the check before an import, the start, and each row),
--     so the preview and the worker can never disagree.
-- ---------------------------------------------------------------------------
-- An active School Admin of this school, with an active profile.
CREATE OR REPLACE FUNCTION public.csv_import_is_admin(p_tenant_id uuid, p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT p_user_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.memberships m
    JOIN public.profiles p ON p.id = m.profile_id AND p.tenant_id = m.tenant_id
    WHERE m.profile_id = p_user_id AND m.tenant_id = p_tenant_id
      AND m.role = 'school_admin' AND m.status = 'active' AND p.status = 'active');
$$;

-- Why this email gets no new invite for this role: already_member (in the school with this
-- role and not removed: the same rule as upsert_invitation, 0018), already_invited (an open
-- invite), or NULL (go ahead).
CREATE OR REPLACE FUNCTION public.csv_import_existing_reason(p_tenant_id uuid, p_email text, p_role public.user_role)
RETURNS text
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT CASE
    WHEN EXISTS (SELECT 1 FROM public.profiles p JOIN public.memberships m ON m.profile_id = p.id
                 WHERE p.tenant_id = p_tenant_id AND lower(p.email) = lower(btrim(p_email))
                   AND m.role = p_role AND m.status <> 'removed') THEN 'already_member'
    WHEN EXISTS (SELECT 1 FROM public.invitations i
                 WHERE i.tenant_id = p_tenant_id AND lower(i.email) = lower(btrim(p_email))
                   AND i.role = p_role AND i.status = 'pending') THEN 'already_invited'
  END;
$$;
REVOKE ALL ON FUNCTION public.csv_import_is_admin(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.csv_import_existing_reason(uuid, text, public.user_role) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.csv_import_is_admin(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.csv_import_existing_reason(uuid, text, public.user_role) TO service_role;

-- ---------------------------------------------------------------------------
-- 3. Start an import
-- ---------------------------------------------------------------------------
-- p_people: 'teachers' or 'students'. p_rows: JSON array of
--   students  {"name": "...", "email": "...", "class": "...", "parent_email": "..."}
--   teachers  {"name": "...", "email": "...", "class": "...", "subject": "..."}
-- parent_email is optional. A teacher's class and subject are optional, but go together. Rows are checked again row by row by
-- the worker, so a row that went bad since the preview is reported, not imported.
CREATE OR REPLACE FUNCTION public.start_csv_import(
  p_tenant_id uuid,
  p_created_by uuid,
  p_people text,
  p_file_name text,
  p_rows jsonb
)
RETURNS uuid
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF NOT public.csv_import_is_admin(p_tenant_id, p_created_by) THEN
    RAISE EXCEPTION 'not_school_admin: only an active School Admin of this school can import'
      USING ERRCODE = 'insufficient_privilege';
  END IF;
  IF p_people IS NULL OR p_people NOT IN ('teachers', 'students') THEN
    RAISE EXCEPTION 'invalid_people: %', p_people USING ERRCODE = 'check_violation';
  END IF;
  IF p_rows IS NULL OR jsonb_typeof(p_rows) <> 'array' OR jsonb_array_length(p_rows) = 0
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_rows) e WHERE jsonb_typeof(e) <> 'object') THEN
    RAISE EXCEPTION 'invalid_rows: a non-empty JSON array of rows is required' USING ERRCODE = 'check_violation';
  END IF;

  -- One import at a time per school: a second file waits until the first is finished.
  -- This also stops anyone from queueing thousands of invite emails at once. The lock makes
  -- two uploads at the same moment take turns, so they can't both pass the check.
  PERFORM pg_advisory_xact_lock(hashtextextended('csv_import:' || p_tenant_id::text, 0));
  IF EXISTS (SELECT 1 FROM public.jobs j
             WHERE j.tenant_id = p_tenant_id AND j.kind = 'csv_import'
               AND j.status IN ('queued', 'processing')) THEN
    RAISE EXCEPTION 'import_running: this school already has an import in progress'
      USING ERRCODE = 'check_violation';
  END IF;

  RETURN public.start_job(
    p_tenant_id, 'csv_import', p_created_by,
    jsonb_build_object('people', p_people, 'file_name', left(coalesce(p_file_name, ''), 200)),
    p_rows, 50);
END;
$$;

-- ---------------------------------------------------------------------------
-- 4. Import one row (called by the worker, inside claim/finish of the job item)
-- ---------------------------------------------------------------------------
-- Returns jsonb:
--   {"outcome": "done" | "skipped" | "failed", "reason": "...",
--    "invitation_id": "...", "send": true|false,          -- the person's own invite
--    "parent": {"outcome": "existing" | "invited" | "open_invite" | "failed",
--               "invitation_id": "...", "send": true|false, "reason": "..."}}
-- send = true: the worker must email that invite with the matching token (the hash
-- passed in here is now stored). Outcomes:
--   failed   invalid_email, missing_name, class_not_found, class_ambiguous,
--            no_current_year, subject_not_found, subject_not_in_class,
--            class_and_subject_go_together,
--            school_<status>, not_school_admin (the admin who started it was removed)
--   skipped  already_member, already_invited (an open invite from somewhere else)
CREATE OR REPLACE FUNCTION public.import_csv_row(
  p_job_id uuid,
  p_item_no integer,
  p_token_hash text,
  p_parent_token_hash text
)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_job      public.jobs%ROWTYPE;
  v_row      jsonb;
  v_role     public.user_role;
  v_email    text;
  v_name     text;
  v_class    text;
  v_pemail   text;
  v_status   public.subscription_status;
  v_class_id uuid;
  v_year_id  uuid;
  v_subject  text;
  v_cs_id    uuid;
  v_matches  integer;
  v_inv      public.invitations%ROWTYPE;
  v_send     boolean := false;
  v_parent   jsonb := NULL;
  v_pid      uuid;
  v_pinv     public.invitations%ROWTYPE;
  v_link     public.pending_parent_links%ROWTYPE;
  v_psend    boolean := false;
  v_existing text;
  v_created  boolean := false;
BEGIN
  SELECT * INTO v_job FROM public.jobs j WHERE j.id = p_job_id AND j.kind = 'csv_import';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'job_not_found: %', p_job_id USING ERRCODE = 'no_data_found';
  END IF;
  SELECT i.payload INTO v_row FROM public.job_items i WHERE i.job_id = p_job_id AND i.item_no = p_item_no;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'job_not_found: item % of %', p_item_no, p_job_id USING ERRCODE = 'no_data_found';
  END IF;
  IF coalesce(p_token_hash, '') !~ '^[0-9a-f]{64}$' OR coalesce(p_parent_token_hash, '') !~ '^[0-9a-f]{64}$'
     OR p_token_hash = p_parent_token_hash THEN
    RAISE EXCEPTION 'invalid_token_hash' USING ERRCODE = 'check_violation';
  END IF;

  v_role   := CASE v_job.details->>'people' WHEN 'teachers' THEN 'teacher' ELSE 'student' END::public.user_role;
  v_email  := lower(btrim(coalesce(v_row->>'email', '')));
  v_name   := btrim(coalesce(v_row->>'name', ''));
  v_class  := btrim(coalesce(v_row->>'class', ''));
  v_pemail := lower(btrim(coalesce(v_row->>'parent_email', '')));
  v_subject := btrim(coalesce(v_row->>'subject', ''));

  -- The school and the admin who started the import, checked again for every row.
  SELECT t.subscription_status INTO v_status FROM public.tenants t WHERE t.id = v_job.tenant_id;
  IF v_status IN ('suspended', 'cancelled') THEN
    RETURN jsonb_build_object('outcome', 'failed', 'reason', 'school_' || v_status::text);
  END IF;
  IF NOT public.csv_import_is_admin(v_job.tenant_id, v_job.created_by) THEN
    RETURN jsonb_build_object('outcome', 'failed', 'reason', 'not_school_admin');
  END IF;

  -- The row itself (US-032a checked it already; this catches anything that changed).
  IF v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' OR length(v_email) > 320 THEN
    RETURN jsonb_build_object('outcome', 'failed', 'reason', 'invalid_email');
  END IF;
  IF v_name = '' OR length(v_name) > 200 THEN
    RETURN jsonb_build_object('outcome', 'failed', 'reason', 'missing_name');
  END IF;
  IF v_role = 'teacher' AND (v_class = '') <> (v_subject = '') THEN
    RETURN jsonb_build_object('outcome', 'failed', 'reason', 'class_and_subject_go_together');
  END IF;
  IF v_role = 'student' OR v_class <> '' THEN
    SELECT count(*), min(c.id::text)::uuid INTO v_matches, v_class_id FROM public.classes c
    WHERE c.tenant_id = v_job.tenant_id AND lower(btrim(c.name)) = lower(v_class);
    IF v_matches = 0 THEN
      RETURN jsonb_build_object('outcome', 'failed', 'reason', 'class_not_found');
    ELSIF v_matches > 1 THEN
      RETURN jsonb_build_object('outcome', 'failed', 'reason', 'class_ambiguous');
    END IF;
  END IF;
  IF v_role = 'student' THEN
    SELECT y.id INTO v_year_id FROM public.academic_years y
    WHERE y.tenant_id = v_job.tenant_id AND y.is_current;
    IF v_year_id IS NULL THEN
      RETURN jsonb_build_object('outcome', 'failed', 'reason', 'no_current_year');
    END IF;
  ELSIF v_class_id IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.subjects s
                   WHERE s.tenant_id = v_job.tenant_id AND lower(btrim(s.name)) = lower(v_subject)) THEN
      RETURN jsonb_build_object('outcome', 'failed', 'reason', 'subject_not_found');
    END IF;
    SELECT cs.id INTO v_cs_id FROM public.class_subjects cs
    JOIN public.subjects s ON s.id = cs.subject_id
    WHERE cs.tenant_id = v_job.tenant_id AND cs.class_id = v_class_id
      AND lower(btrim(s.name)) = lower(v_subject)
    LIMIT 1;
    IF v_cs_id IS NULL THEN
      RETURN jsonb_build_object('outcome', 'failed', 'reason', 'subject_not_in_class');
    END IF;
    v_class_id := NULL; -- a teacher invite keeps the class subject, not the class
  END IF;

  -- A retry of this row: the invite this job made for this email is already there.
  SELECT * INTO v_inv FROM public.invitations i
  WHERE i.tenant_id = v_job.tenant_id AND i.job_id = p_job_id
    AND lower(i.email) = v_email AND i.role = v_role
  FOR UPDATE;

  IF FOUND THEN
    -- Revoked or expired since the last try: the admin closed it, so don't count it as invited.
    IF v_inv.status IN ('revoked', 'expired') THEN
      RETURN jsonb_build_object('outcome', 'skipped', 'reason', 'invite_closed');
    END IF;
    IF v_inv.sent_at IS NULL AND v_inv.status = 'pending' THEN
      UPDATE public.invitations SET token_hash = p_token_hash WHERE id = v_inv.id;
      v_send := true;
    END IF;
  ELSE
    -- The same rule as the check before the import (csv_import_existing).
    v_existing := public.csv_import_existing_reason(v_job.tenant_id, v_email, v_role);
    IF v_existing IS NOT NULL THEN
      RETURN jsonb_build_object('outcome', 'skipped', 'reason', v_existing);
    END IF;

    INSERT INTO public.invitations (tenant_id, email, role, invited_by, job_id, token_hash,
                                    class_id, academic_year_id, class_subject_id)
    VALUES (v_job.tenant_id, v_email, v_role, v_job.created_by, p_job_id, p_token_hash,
            v_class_id, v_year_id, v_cs_id)
    RETURNING * INTO v_inv;
    v_send := true;
  END IF;

  -- The parent (students only). Never blocks the student.
  IF v_role = 'student' AND v_pemail <> '' THEN
    SELECT * INTO v_link FROM public.pending_parent_links l WHERE l.student_invitation_id = v_inv.id;
    IF FOUND THEN
      -- Retry: the link is saved. Send the parent invite only if this row made it and it
      -- never went out.
      IF v_link.parent_id IS NOT NULL THEN
        v_parent := jsonb_build_object('outcome', 'existing');
      ELSE
        SELECT * INTO v_pinv FROM public.invitations i WHERE i.id = v_link.parent_invitation_id FOR UPDATE;
        IF v_link.created_parent_invite AND v_pinv.sent_at IS NULL AND v_pinv.status = 'pending' THEN
          UPDATE public.invitations SET token_hash = p_parent_token_hash WHERE id = v_pinv.id;
          v_psend := true;
        END IF;
        v_parent := jsonb_build_object(
          'outcome', CASE WHEN v_link.created_parent_invite THEN 'invited' ELSE 'open_invite' END,
          'invitation_id', v_pinv.id, 'send', v_psend);
      END IF;
    ELSIF v_pemail !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' OR length(v_pemail) > 320 THEN
      v_parent := jsonb_build_object('outcome', 'failed', 'reason', 'invalid_parent_email');
    ELSIF v_pemail = v_email THEN
      v_parent := jsonb_build_object('outcome', 'failed', 'reason', 'parent_email_is_student_email');
    ELSE
      -- Already a parent in this school?
      SELECT p.id INTO v_pid FROM public.profiles p JOIN public.memberships m ON m.profile_id = p.id
      WHERE p.tenant_id = v_job.tenant_id AND lower(p.email) = v_pemail
        AND m.role = 'parent' AND m.status = 'active'
      LIMIT 1;
      IF v_pid IS NOT NULL THEN
        INSERT INTO public.pending_parent_links (tenant_id, student_invitation_id, parent_id, job_id)
        VALUES (v_job.tenant_id, v_inv.id, v_pid, p_job_id);
        v_parent := jsonb_build_object('outcome', 'existing');
      ELSE
        -- An open parent invite (from an earlier row of this file, or from before)?
        -- If not, make one. The unique "one open invite per email and role" index makes
        -- two rows racing for the same parent end up on the same invite.
        INSERT INTO public.invitations (tenant_id, email, role, invited_by, job_id, token_hash)
        VALUES (v_job.tenant_id, v_pemail, 'parent', v_job.created_by, p_job_id, p_parent_token_hash)
        ON CONFLICT (tenant_id, lower(email), role) WHERE status = 'pending' AND email IS NOT NULL
        DO NOTHING
        RETURNING * INTO v_pinv;
        v_created := v_pinv.id IS NOT NULL;
        IF NOT v_created THEN
          SELECT * INTO v_pinv FROM public.invitations i
          WHERE i.tenant_id = v_job.tenant_id AND lower(i.email) = v_pemail
            AND i.role = 'parent' AND i.status = 'pending';
        END IF;
        INSERT INTO public.pending_parent_links (tenant_id, student_invitation_id, parent_invitation_id,
                                                 job_id, created_parent_invite)
        VALUES (v_job.tenant_id, v_inv.id, v_pinv.id, p_job_id, v_created);
        v_parent := jsonb_build_object(
          'outcome', CASE WHEN v_created THEN 'invited' ELSE 'open_invite' END,
          'invitation_id', v_pinv.id, 'send', v_created);
      END IF;
    END IF;
  END IF;

  RETURN jsonb_strip_nulls(jsonb_build_object(
    'outcome', 'done', 'invitation_id', v_inv.id, 'send', v_send, 'parent', v_parent));
END;
$$;

REVOKE ALL ON FUNCTION public.start_csv_import(uuid, uuid, text, text, jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.import_csv_row(uuid, integer, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.start_csv_import(uuid, uuid, text, text, jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.import_csv_row(uuid, integer, text, text) TO service_role;

-- For the check before an import starts (US-032a): which emails in the file are already in
-- the school with this role, or already have an open invite (the same rule as each row uses).
-- The caller must be an active School Admin of the school, like start_csv_import.
-- Returns one JSON object {email: "already_member" | "already_invited"}, so a 5,000-row
-- file is answered in one call and is not cut by the API's 100-row maximum.
DROP FUNCTION IF EXISTS public.csv_import_existing(uuid, text, text[]);
CREATE OR REPLACE FUNCTION public.csv_import_existing(p_tenant_id uuid, p_caller uuid, p_people text, p_emails text[])
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
DECLARE
  v_role public.user_role;
  v_out jsonb;
BEGIN
  IF NOT public.csv_import_is_admin(p_tenant_id, p_caller) THEN
    RAISE EXCEPTION 'not_school_admin: only an active School Admin of this school can import'
      USING ERRCODE = 'insufficient_privilege';
  END IF;
  IF p_people IS NULL OR p_people NOT IN ('teachers', 'students') THEN
    RAISE EXCEPTION 'invalid_people: %', p_people USING ERRCODE = 'check_violation';
  END IF;
  v_role := (CASE p_people WHEN 'teachers' THEN 'teacher' ELSE 'student' END)::public.user_role;
  SELECT coalesce(jsonb_object_agg(f.email, f.reason), '{}'::jsonb) INTO v_out
  FROM (
    SELECT e.email, public.csv_import_existing_reason(p_tenant_id, e.email, v_role) AS reason
    FROM (SELECT DISTINCT lower(btrim(x)) AS email FROM unnest(coalesce(p_emails, '{}'::text[])) x) e
  ) f
  WHERE f.reason IS NOT NULL;
  RETURN v_out;
END;
$$;
REVOKE ALL ON FUNCTION public.csv_import_existing(uuid, uuid, text, text[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.csv_import_existing(uuid, uuid, text, text[]) TO service_role;

-- ---------------------------------------------------------------------------
-- 5. On accept: put the student in the class, assign the teacher, make the parent links
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION private.apply_invitation_placements()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_link public.pending_parent_links%ROWTYPE;
  v_parent uuid;
  v_student uuid;
BEGIN
  IF NEW.role = 'student' AND NEW.class_id IS NOT NULL AND NEW.academic_year_id IS NOT NULL THEN
    INSERT INTO public.enrollments (tenant_id, student_id, class_id, academic_year_id)
    VALUES (NEW.tenant_id, NEW.accepted_user_id, NEW.class_id, NEW.academic_year_id)
    ON CONFLICT (student_id, class_id, academic_year_id) DO NOTHING;
  END IF;

  IF NEW.role = 'teacher' AND NEW.class_subject_id IS NOT NULL THEN
    INSERT INTO public.teacher_assignments (tenant_id, teacher_id, class_subject_id)
    VALUES (NEW.tenant_id, NEW.accepted_user_id, NEW.class_subject_id)
    ON CONFLICT (teacher_id, class_subject_id) DO NOTHING;
  END IF;

  FOR v_link IN
    SELECT * FROM public.pending_parent_links l
    WHERE l.linked_at IS NULL
      AND (l.student_invitation_id = NEW.id OR l.parent_invitation_id = NEW.id)
    FOR UPDATE
  LOOP
    SELECT i.accepted_user_id INTO v_student FROM public.invitations i
    WHERE i.id = v_link.student_invitation_id AND i.status = 'accepted';
    v_parent := v_link.parent_id;
    IF v_parent IS NULL THEN
      SELECT i.accepted_user_id INTO v_parent FROM public.invitations i
      WHERE i.id = v_link.parent_invitation_id AND i.status = 'accepted';
    END IF;
    IF v_student IS NOT NULL AND v_parent IS NOT NULL AND v_student <> v_parent THEN
      INSERT INTO public.parent_children (tenant_id, parent_id, student_id)
      VALUES (v_link.tenant_id, v_parent, v_student)
      ON CONFLICT (parent_id, student_id) DO NOTHING;
      UPDATE public.pending_parent_links SET linked_at = now() WHERE id = v_link.id;
    END IF;
  END LOOP;
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION private.apply_invitation_placements() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS invitations_apply_placements ON public.invitations;
CREATE TRIGGER invitations_apply_placements
  AFTER UPDATE OF status ON public.invitations
  FOR EACH ROW
  WHEN (NEW.status = 'accepted' AND OLD.status IS DISTINCT FROM 'accepted' AND NEW.accepted_user_id IS NOT NULL)
  EXECUTE FUNCTION private.apply_invitation_placements();

-- A link waiting on an invite that was revoked or expired can never be made: remove it,
-- so pending_parent_links only holds links that can still happen. (Linked rows stay as a record.)
CREATE OR REPLACE FUNCTION private.drop_dead_parent_links()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  DELETE FROM public.pending_parent_links l
  WHERE l.linked_at IS NULL
    AND (l.student_invitation_id = NEW.id OR l.parent_invitation_id = NEW.id);
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION private.drop_dead_parent_links() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS invitations_drop_dead_parent_links ON public.invitations;
CREATE TRIGGER invitations_drop_dead_parent_links
  AFTER UPDATE OF status ON public.invitations
  FOR EACH ROW
  WHEN (NEW.status IN ('revoked', 'expired') AND OLD.status = 'pending')
  EXECUTE FUNCTION private.drop_dead_parent_links();

COMMIT;
