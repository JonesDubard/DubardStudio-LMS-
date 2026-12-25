-- 0052: claim codes are only for teachers, students and parents.
-- School Admins are invited by email from the platform tools; the database now refuses a
-- school_admin claim even if a caller skips the app checks.
--   allocate_login_handle       refuses school_admin (no "a" Login ID)
--   create_claim_invitation     refuses school_admin
--   regenerate_claim_invitation refuses to re-issue a code for a school_admin invitation
-- Signatures, settings and grants are unchanged from 0048 / 0049. Needs 0048 and 0049. Safe to re-run.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. allocate_login_handle (body from 0049)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.allocate_login_handle(
  p_tenant_id uuid,
  p_role text
)
RETURNS text
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_sub text;
  v_letter text;
  v_n integer;
  v_handle text;
BEGIN
  IF p_role IS NULL OR p_role NOT IN ('teacher', 'student', 'parent') THEN
    RAISE EXCEPTION 'invalid claim role: %', p_role USING ERRCODE = 'check_violation';
  END IF;
  v_letter := CASE p_role
    WHEN 'teacher' THEN 't'
    WHEN 'student' THEN 's'
    WHEN 'parent' THEN 'p'
  END;

  SELECT lower(btrim(t.subdomain)) INTO v_sub FROM public.tenants t WHERE t.id = p_tenant_id;
  IF v_sub IS NULL OR v_sub = '' THEN
    RAISE EXCEPTION 'school_not_found' USING ERRCODE = 'no_data_found';
  END IF;

  INSERT INTO public.login_handle_seq AS s (tenant_id, next_value)
  VALUES (p_tenant_id, 2)
  ON CONFLICT (tenant_id) DO UPDATE
    SET next_value = s.next_value + 1
  RETURNING s.next_value - 1 INTO v_n;

  v_handle := v_sub || '-' || v_letter || '-' || v_n::text;

  IF EXISTS (
    SELECT 1 FROM public.profiles p WHERE lower(p.login_handle) = lower(v_handle)
  ) THEN
    RAISE EXCEPTION 'login_handle_taken: %', v_handle USING ERRCODE = 'unique_violation';
  END IF;

  RETURN v_handle;
END;
$$;

REVOKE ALL ON FUNCTION public.allocate_login_handle(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.allocate_login_handle(uuid, text) TO service_role;

-- ---------------------------------------------------------------------------
-- 2. create_claim_invitation (body from 0048)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.create_claim_invitation(
  p_tenant_id uuid,
  p_role text,
  p_login_handle text,
  p_profile_id uuid,
  p_invited_by uuid,
  p_token_hash text
)
RETURNS uuid
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_role public.user_role;
  v_status public.subscription_status;
  v_handle text := lower(btrim(p_login_handle));
  v_id uuid;
BEGIN
  IF p_role IS NULL OR p_role NOT IN ('teacher', 'student', 'parent') THEN
    RAISE EXCEPTION 'invalid claim role: %', p_role USING ERRCODE = 'check_violation';
  END IF;
  v_role := p_role::public.user_role;
  IF coalesce(v_handle, '') = '' OR length(v_handle) > 64 THEN
    RAISE EXCEPTION 'invalid_login_handle' USING ERRCODE = 'check_violation';
  END IF;
  IF coalesce(p_token_hash, '') !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'invalid_token_hash' USING ERRCODE = 'check_violation';
  END IF;
  IF p_profile_id IS NULL THEN
    RAISE EXCEPTION 'invalid_profile' USING ERRCODE = 'check_violation';
  END IF;

  SELECT t.subscription_status INTO v_status FROM public.tenants t WHERE t.id = p_tenant_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'school_not_found' USING ERRCODE = 'no_data_found';
  END IF;
  IF v_status IN ('suspended', 'cancelled') THEN
    RAISE EXCEPTION 'school_%', v_status::text USING ERRCODE = 'insufficient_privilege';
  END IF;

  INSERT INTO public.invitations (
    tenant_id, email, role, invited_by, token_hash, status, delivery, login_handle, profile_id
  ) VALUES (
    p_tenant_id, NULL, v_role, p_invited_by, p_token_hash, 'pending', 'claim_code', v_handle, p_profile_id
  )
  RETURNING id INTO v_id;

  INSERT INTO public.audit_log (actor_id, actor_kind, tenant_id, action, resource_type, resource_id, details)
  VALUES (
    p_invited_by, 'user', p_tenant_id, 'person.claim_created', 'invitation', v_id,
    jsonb_build_object('role', v_role::text, 'login_handle', v_handle, 'profile_id', p_profile_id)
  );

  RETURN v_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_claim_invitation(uuid, text, text, uuid, uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_claim_invitation(uuid, text, text, uuid, uuid, text)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 3. regenerate_claim_invitation (body from 0048)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.regenerate_claim_invitation(
  p_invitation_id uuid,
  p_actor_id uuid,
  p_token_hash text
)
RETURNS uuid
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_inv public.invitations%ROWTYPE;
BEGIN
  IF coalesce(p_token_hash, '') !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'invalid_token_hash' USING ERRCODE = 'check_violation';
  END IF;

  SELECT * INTO v_inv FROM public.invitations i WHERE i.id = p_invitation_id FOR UPDATE;
  IF NOT FOUND OR v_inv.delivery IS DISTINCT FROM 'claim_code' THEN
    RAISE EXCEPTION 'no_open_invite' USING ERRCODE = 'no_data_found';
  END IF;
  IF v_inv.status <> 'pending' THEN
    RAISE EXCEPTION 'no_open_invite' USING ERRCODE = 'check_violation';
  END IF;
  IF v_inv.role::text NOT IN ('teacher', 'student', 'parent') THEN
    RAISE EXCEPTION 'invalid claim role: %', v_inv.role::text USING ERRCODE = 'check_violation';
  END IF;

  UPDATE public.invitations
  SET token_hash = p_token_hash,
      expires_at = now() + interval '7 days',
      sent_at = NULL
  WHERE id = v_inv.id;

  INSERT INTO public.audit_log (actor_id, actor_kind, tenant_id, action, resource_type, resource_id, details)
  VALUES (
    p_actor_id, 'user', v_inv.tenant_id, 'person.claim_regenerated', 'invitation', v_inv.id,
    jsonb_build_object('role', v_inv.role::text, 'login_handle', v_inv.login_handle, 'profile_id', v_inv.profile_id)
  );

  RETURN v_inv.id;
END;
$$;

REVOKE ALL ON FUNCTION public.regenerate_claim_invitation(uuid, uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.regenerate_claim_invitation(uuid, uuid, text) TO service_role;

NOTIFY pgrst, 'reload schema';

COMMIT;
