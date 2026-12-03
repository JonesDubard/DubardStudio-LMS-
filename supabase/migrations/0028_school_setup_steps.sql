-- 0020: which setup steps a school has done, skipped or still has to do (US-010).
--   1. onboarding_status    now not_started | in_progress | complete (was the six values of 0006)
--   2. school_setup_steps() the four steps worked out from the data, never stored (US-010.1, US-010.2)
--   3. school_setup_skips   the steps a School Admin chose to skip, one row per school and step (US-010.3)
--   4. School Admin API     my_school_setup(), set_setup_step_skipped(): the school and the role
--                           come from the caller's token and the database, never from a parameter
--   5. Platform Admin API   school_setup_report(tenant): called by the admin-school-setup Edge
--                           Function with the service role, which writes the audit entry (US-010.4)
--   6. tenants.onboarding_status is recomputed from the steps by triggers, so the US-009 list is
--      never behind (US-010.5), and nobody can set it directly.
--
-- The steps
--   branding               done when a logo, header logo or favicon is set, or a colour differs
--                          from the defaults (school_default_colors())
--   academic_setup         done when the school has at least one academic year, term and class
--   first_teacher_invited  done when a teacher invitation was sent (sent_at is set) or accepted
--   first_lesson_published done when at least one lesson is published
--   A step is "done" if its data says so, otherwise "skipped" if a skip is saved, otherwise "to_do".
--   Finishing a skipped step therefore shows "done"; the skip row is kept and ignored.
--
-- The status
--   not_started   all four steps are to do (nothing done, nothing skipped)
--   complete      no step is left to do (each is done or skipped)
--   in_progress   anything in between
--
-- Existing schools are recomputed at the end of this migration. Schools that 0006 marked
-- "complete" without any data now show what their data says.
-- Needs 0006, 0008, 0010 and 0017 applied first. Safe to re-run.
-- Same PR: tests that insert tenants with onboarding_status 'provisioning' must use 'not_started'.

BEGIN;

-- ---------------------------------------------------------------------------
-- 0. Preflight
-- ---------------------------------------------------------------------------

DO $$
DECLARE
  missing text[] := '{}';
  spec record;
BEGIN
  FOR spec IN
    SELECT * FROM (VALUES
      ('tenants', 'onboarding_status'), ('tenants', 'logo_url'), ('tenants', 'header_logo_url'),
      ('tenants', 'favicon_url'), ('tenants', 'primary_color'), ('tenants', 'secondary_color'),
      ('academic_years', 'tenant_id'), ('terms', 'tenant_id'), ('classes', 'tenant_id'),
      ('lessons', 'tenant_id'), ('lessons', 'status'),
      ('invitations', 'tenant_id'), ('invitations', 'role'), ('invitations', 'status'), ('invitations', 'sent_at'),
      ('memberships', 'profile_id'), ('memberships', 'tenant_id'), ('memberships', 'role'), ('memberships', 'status')
    ) AS v(tbl, col)
  LOOP
    IF NOT EXISTS (
      SELECT 1 FROM information_schema.columns c
      WHERE c.table_schema = 'public' AND c.table_name = spec.tbl AND c.column_name = spec.col
    ) THEN
      missing := missing || (spec.tbl || '.' || spec.col);
    END IF;
  END LOOP;
  IF to_regprocedure('public.jwt_has_role(text)') IS NULL THEN missing := missing || 'jwt_has_role()'::text; END IF;
  IF to_regprocedure('public.jwt_tenant_id()') IS NULL THEN missing := missing || 'jwt_tenant_id()'::text; END IF;
  IF to_regclass('public.audit_log') IS NULL THEN missing := missing || 'audit_log (0010)'::text; END IF;
  IF array_length(missing, 1) > 0 THEN
    RAISE EXCEPTION '0020 needs these first: %', array_to_string(missing, ', ');
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 1. onboarding_status: not_started | in_progress | complete
--    A Postgres enum cannot lose values, so the column moves to a new type.
--    The old type is left in place (nothing else is known to use it).
-- ---------------------------------------------------------------------------

DO $$
BEGIN
  CREATE TYPE public.onboarding_state AS ENUM ('not_started', 'in_progress', 'complete');
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'tenants'
      AND column_name = 'onboarding_status' AND udt_name = 'onboard_status'
  ) THEN
    ALTER TABLE public.tenants ALTER COLUMN onboarding_status DROP DEFAULT;
    -- A rough map; every school is recomputed from its data at the end of this file.
    ALTER TABLE public.tenants ALTER COLUMN onboarding_status TYPE public.onboarding_state
      USING (CASE onboarding_status::text
               WHEN 'provisioning' THEN 'not_started'
               WHEN 'invited'      THEN 'not_started'
               WHEN 'complete'     THEN 'complete'
               ELSE 'in_progress'
             END)::public.onboarding_state;
  END IF;
  ALTER TABLE public.tenants ALTER COLUMN onboarding_status SET DEFAULT 'not_started';
END $$;

-- provision_tenant() (0010, 0017) inserts the literal 'provisioning'. Re-create it from its own
-- current definition with the new value, so nothing else about it can drift from 0017.
DO $$
DECLARE
  r record;
  patched int := 0;
  stale text;
BEGIN
  FOR r IN
    SELECT p.oid FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace
      AND p.proname = 'provision_tenant'
      AND p.prosrc LIKE '%''provisioning''%'
  LOOP
    EXECUTE replace(pg_get_functiondef(r.oid), '''provisioning''', '''not_started''');
    patched := patched + 1;
  END LOOP;

  -- Fail loudly if any other function still writes an old value: it would break at runtime.
  SELECT string_agg(p.proname, ', ') INTO stale
  FROM pg_proc p
  WHERE p.pronamespace = 'public'::regnamespace
    AND p.prosrc ~ '''(provisioning|branding_set|teachers_invited|first_lesson)'''
    AND p.proname <> 'school_setup_steps';
  IF stale IS NOT NULL THEN
    RAISE EXCEPTION '0020: these functions still use an old onboarding_status value: %. Update them to not_started / in_progress / complete.', stale;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 2. The default colours, in one place
--    provision_tenant() (0010) sets the same two values when it creates a school. A test
--    (tests/rls/0020_school_setup_tests.sql) fails if the two ever differ.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.school_default_colors()
RETURNS TABLE (primary_color text, secondary_color text)
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$ SELECT '#1F3A5F'::text, '#F2A900'::text $$;

REVOKE ALL ON FUNCTION public.school_default_colors() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.school_default_colors() TO service_role;

-- ---------------------------------------------------------------------------
-- 3. Skipped steps: one row per school and step
--    Users never touch the table: they go through set_setup_step_skipped().
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.school_setup_skips (
  tenant_id uuid NOT NULL REFERENCES public.tenants (id),
  step text NOT NULL,
  skipped_by uuid,
  skipped_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (tenant_id, step),
  CONSTRAINT school_setup_skips_step_valid
    CHECK (step IN ('branding', 'academic_setup', 'first_teacher_invited', 'first_lesson_published'))
);

ALTER TABLE public.school_setup_skips ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS tenant_isolation ON public.school_setup_skips;
CREATE POLICY tenant_isolation ON public.school_setup_skips
  AS RESTRICTIVE FOR ALL TO authenticated
  USING (tenant_id = (SELECT public.jwt_tenant_id()));

REVOKE ALL ON TABLE public.school_setup_skips FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, DELETE ON TABLE public.school_setup_skips TO service_role;

-- ---------------------------------------------------------------------------
-- 4. school_setup_steps(): the four steps for one school (US-010.1)
--    Always read from the data. "done" is never stored.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.school_setup_steps(p_tenant_id uuid)
RETURNS TABLE (step text, ord integer, state text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  WITH d AS (
    SELECT c.primary_color AS p, c.secondary_color AS s FROM public.school_default_colors() c
  ),
  f AS (
    SELECT v.step, v.ord, coalesce(v.done, false) AS done
    FROM public.tenants t
    CROSS JOIN d
    CROSS JOIN LATERAL (VALUES
      ('branding', 1,
        nullif(btrim(t.logo_url), '') IS NOT NULL
        OR nullif(btrim(t.header_logo_url), '') IS NOT NULL
        OR nullif(btrim(t.favicon_url), '') IS NOT NULL
        OR (t.primary_color IS NOT NULL AND lower(btrim(t.primary_color)) <> lower(d.p))
        OR (t.secondary_color IS NOT NULL AND lower(btrim(t.secondary_color)) <> lower(d.s))),
      ('academic_setup', 2,
        EXISTS (SELECT 1 FROM public.academic_years y WHERE y.tenant_id = t.id)
        AND EXISTS (SELECT 1 FROM public.terms m WHERE m.tenant_id = t.id)
        AND EXISTS (SELECT 1 FROM public.classes c WHERE c.tenant_id = t.id)),
      ('first_teacher_invited', 3,
        EXISTS (SELECT 1 FROM public.invitations i
                WHERE i.tenant_id = t.id AND i.role::text = 'teacher'
                  AND (i.sent_at IS NOT NULL OR i.status::text = 'accepted'))),
      ('first_lesson_published', 4,
        EXISTS (SELECT 1 FROM public.lessons l WHERE l.tenant_id = t.id AND l.status::text = 'published'))
    ) AS v(step, ord, done)
    WHERE t.id = p_tenant_id
  )
  SELECT f.step,
         f.ord,
         CASE
           WHEN f.done THEN 'done'
           WHEN EXISTS (SELECT 1 FROM public.school_setup_skips k
                        WHERE k.tenant_id = p_tenant_id AND k.step = f.step) THEN 'skipped'
           ELSE 'to_do'
         END
  FROM f
  ORDER BY f.ord
$$;

REVOKE ALL ON FUNCTION public.school_setup_steps(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.school_setup_steps(uuid) TO service_role;

-- ---------------------------------------------------------------------------
-- 5. refresh_onboarding_status(): the same result sets tenants.onboarding_status (US-010.5)
--    Returns the status, or NULL when the school does not exist.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.refresh_onboarding_status(p_tenant_id uuid)
RETURNS public.onboarding_state
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_total integer;
  v_todo integer;
  v_state public.onboarding_state;
BEGIN
  SELECT count(*), count(*) FILTER (WHERE s.state = 'to_do')
    INTO v_total, v_todo
  FROM public.school_setup_steps(p_tenant_id) s;

  IF v_total = 0 THEN
    RETURN NULL;
  END IF;

  v_state := CASE
    WHEN v_todo = v_total THEN 'not_started'
    WHEN v_todo = 0       THEN 'complete'
    ELSE 'in_progress'
  END;

  UPDATE public.tenants t
  SET onboarding_status = v_state
  WHERE t.id = p_tenant_id AND t.onboarding_status IS DISTINCT FROM v_state;

  RETURN v_state;
END;
$$;

REVOKE ALL ON FUNCTION public.refresh_onboarding_status(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.refresh_onboarding_status(uuid) TO service_role;

-- ---------------------------------------------------------------------------
-- 6. school_setup_report(): status plus the four steps, as one JSON object
--    {"tenant_id": ..., "onboarding_status": ..., "steps": [{"step": ..., "state": ...}, ...]}
--    Used by the Platform Admin Edge Function and by the School Admin functions below.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.school_setup_report(p_tenant_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_state public.onboarding_state;
BEGIN
  v_state := public.refresh_onboarding_status(p_tenant_id);
  IF v_state IS NULL THEN
    RAISE EXCEPTION 'school_not_found: no such school' USING ERRCODE = 'no_data_found';
  END IF;

  RETURN jsonb_build_object(
    'tenant_id', p_tenant_id,
    'onboarding_status', v_state,
    'steps', (
      SELECT jsonb_agg(jsonb_build_object('step', s.step, 'state', s.state) ORDER BY s.ord)
      FROM public.school_setup_steps(p_tenant_id) s
    )
  );
END;
$$;

REVOKE ALL ON FUNCTION public.school_setup_report(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.school_setup_report(uuid) TO service_role;

-- ---------------------------------------------------------------------------
-- 7. School Admin: read, and skip / un-skip (US-010.3)
--    The school is the one in the caller's token. The caller must also still be an active
--    School Admin in the database, so a removed admin's token (valid up to an hour) stops working.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.assert_school_admin()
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
    WHERE m.profile_id = v_uid AND m.tenant_id = v_tenant
      AND m.role::text = 'school_admin' AND m.status::text = 'active'
  ) THEN
    RAISE EXCEPTION 'not_school_admin: only a School Admin of this school can do this'
      USING ERRCODE = 'insufficient_privilege';
  END IF;
  RETURN v_tenant;
END;
$$;

REVOKE ALL ON FUNCTION public.assert_school_admin() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.assert_school_admin() TO service_role;

CREATE OR REPLACE FUNCTION public.my_school_setup()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  RETURN public.school_setup_report(public.assert_school_admin());
END;
$$;

CREATE OR REPLACE FUNCTION public.set_setup_step_skipped(p_step text, p_skipped boolean)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_tenant uuid := public.assert_school_admin();
  v_changed integer;
BEGIN
  IF p_step IS NULL OR p_step NOT IN ('branding', 'academic_setup', 'first_teacher_invited', 'first_lesson_published') THEN
    RAISE EXCEPTION 'invalid_step: unknown setup step' USING ERRCODE = 'check_violation';
  END IF;
  IF p_skipped IS NULL THEN
    RAISE EXCEPTION 'invalid_skipped: say true to skip or false to un-skip' USING ERRCODE = 'check_violation';
  END IF;

  IF p_skipped THEN
    IF EXISTS (SELECT 1 FROM public.school_setup_steps(v_tenant) s WHERE s.step = p_step AND s.state = 'done') THEN
      RAISE EXCEPTION 'step_already_done: this step is already done' USING ERRCODE = 'check_violation';
    END IF;
    INSERT INTO public.school_setup_skips (tenant_id, step, skipped_by)
    VALUES (v_tenant, p_step, auth.uid())
    ON CONFLICT (tenant_id, step) DO NOTHING;
  ELSE
    DELETE FROM public.school_setup_skips k WHERE k.tenant_id = v_tenant AND k.step = p_step;
  END IF;
  GET DIAGNOSTICS v_changed = ROW_COUNT;

  IF v_changed > 0 THEN
    INSERT INTO public.audit_log (actor_id, actor_kind, tenant_id, action, resource_type, resource_id, details)
    VALUES (auth.uid(), 'user', v_tenant,
            CASE WHEN p_skipped THEN 'setup.skip' ELSE 'setup.unskip' END,
            'tenant', v_tenant, jsonb_build_object('step', p_step));
  END IF;

  RETURN public.school_setup_report(v_tenant);
END;
$$;

REVOKE ALL ON FUNCTION public.my_school_setup() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.set_setup_step_skipped(text, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_school_setup() TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_setup_step_skipped(text, boolean) TO authenticated;

-- ---------------------------------------------------------------------------
-- 8. Keep tenants.onboarding_status up to date (US-010.5)
--    Any change to the data behind a step recomputes that school's status. academic_years has no
--    trigger of its own: a term cannot exist without its year, so the terms trigger covers it.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.refresh_onboarding_status_trigger()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_tenant uuid;
BEGIN
  IF TG_TABLE_NAME = 'tenants' THEN
    v_tenant := NEW.id;
  ELSIF TG_OP = 'DELETE' THEN
    v_tenant := OLD.tenant_id;
  ELSE
    v_tenant := NEW.tenant_id;
  END IF;
  PERFORM public.refresh_onboarding_status(v_tenant);
  RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.refresh_onboarding_status_trigger() FROM PUBLIC, anon, authenticated;

DO $$
DECLARE
  tbl text;
BEGIN
  FOREACH tbl IN ARRAY ARRAY['terms', 'classes', 'invitations', 'lessons', 'school_setup_skips'] LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS refresh_onboarding_status ON public.%I', tbl);
    EXECUTE format(
      'CREATE TRIGGER refresh_onboarding_status AFTER INSERT OR UPDATE OR DELETE ON public.%I '
      || 'FOR EACH ROW EXECUTE FUNCTION public.refresh_onboarding_status_trigger()', tbl);
  END LOOP;
END $$;

-- Only the columns the branding step reads, so the refresh itself (which writes
-- onboarding_status) does not start it again.
DROP TRIGGER IF EXISTS refresh_onboarding_status ON public.tenants;
CREATE TRIGGER refresh_onboarding_status
  AFTER INSERT OR UPDATE OF logo_url, header_logo_url, favicon_url, primary_color, secondary_color
  ON public.tenants
  FOR EACH ROW EXECUTE FUNCTION public.refresh_onboarding_status_trigger();

-- School Admins may update their own tenant row (0003), which includes this column.
-- Refuse a direct change from a signed-in user; the functions above run as the table owner.
CREATE OR REPLACE FUNCTION public.tenants_guard_onboarding_status()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF NEW.onboarding_status IS DISTINCT FROM OLD.onboarding_status
     AND current_user IN ('authenticated', 'anon') THEN
    RAISE EXCEPTION 'onboarding_status is worked out from the setup steps and cannot be set directly'
      USING ERRCODE = 'insufficient_privilege';
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.tenants_guard_onboarding_status() FROM PUBLIC;

DROP TRIGGER IF EXISTS tenants_guard_onboarding_status ON public.tenants;
CREATE TRIGGER tenants_guard_onboarding_status
  BEFORE UPDATE OF onboarding_status ON public.tenants
  FOR EACH ROW EXECUTE FUNCTION public.tenants_guard_onboarding_status();

-- ---------------------------------------------------------------------------
-- 9. Every existing school gets the status its data says
-- ---------------------------------------------------------------------------

SELECT public.refresh_onboarding_status(t.id) FROM public.tenants t;

NOTIFY pgrst, 'reload schema';

COMMIT;