-- 0048: admin-created accounts with one-time claim codes (no email required)
--   profiles.login_handle, must_change_password
--   invitations.delivery / login_handle / profile_id
--   allocate_login_handle, create_claim_invitation, check_claim, complete_claim, regenerate_claim_invitation
--   custom_access_token_hook emits must_change_password
-- Needs 0005, 0008, 0010, 0016. Safe to re-run.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. profiles: login handle + password gate
-- ---------------------------------------------------------------------------

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS login_handle text,
  ADD COLUMN IF NOT EXISTS must_change_password boolean NOT NULL DEFAULT false;

CREATE UNIQUE INDEX IF NOT EXISTS profiles_login_handle_lower_uidx
  ON public.profiles (lower(login_handle))
  WHERE login_handle IS NOT NULL;

-- ---------------------------------------------------------------------------
-- 2. invitations: claim delivery
-- ---------------------------------------------------------------------------

ALTER TABLE public.invitations
  ADD COLUMN IF NOT EXISTS delivery text NOT NULL DEFAULT 'email',
  ADD COLUMN IF NOT EXISTS login_handle text,
  ADD COLUMN IF NOT EXISTS profile_id uuid REFERENCES public.profiles (id);

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'invitations_delivery_check'
      AND conrelid = 'public.invitations'::regclass
  ) THEN
    ALTER TABLE public.invitations
      ADD CONSTRAINT invitations_delivery_check
      CHECK (delivery IN ('email', 'claim_code'));
  END IF;
END $$;

ALTER TABLE public.invitations DROP CONSTRAINT IF EXISTS invitations_email_or_phone;
ALTER TABLE public.invitations DROP CONSTRAINT IF EXISTS invitations_contact_present;
ALTER TABLE public.invitations
  ADD CONSTRAINT invitations_contact_present CHECK (
    email IS NOT NULL OR phone IS NOT NULL OR login_handle IS NOT NULL
  );

CREATE UNIQUE INDEX IF NOT EXISTS invitations_one_pending_claim
  ON public.invitations (tenant_id, lower(login_handle), role)
  WHERE status = 'pending' AND delivery = 'claim_code' AND login_handle IS NOT NULL;

-- ---------------------------------------------------------------------------
-- 3. login handle sequence
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.login_handle_seq (
  tenant_id uuid PRIMARY KEY REFERENCES public.tenants (id) ON DELETE CASCADE,
  next_value integer NOT NULL DEFAULT 1
);

ALTER TABLE public.login_handle_seq ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.login_handle_seq FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.login_handle_seq TO service_role;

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
  IF p_role IS NULL OR p_role NOT IN ('school_admin', 'teacher', 'student', 'parent') THEN
    RAISE EXCEPTION 'invalid_role: %', p_role USING ERRCODE = 'check_violation';
  END IF;
  v_letter := CASE p_role
    WHEN 'teacher' THEN 't'
    WHEN 'student' THEN 's'
    WHEN 'parent' THEN 'p'
    ELSE 'a'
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
-- 4. create_claim_invitation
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
  IF p_role IS NULL OR p_role NOT IN ('school_admin', 'teacher', 'student', 'parent') THEN
    RAISE EXCEPTION 'invalid_role: %', p_role USING ERRCODE = 'check_violation';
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
-- 5. check_claim / complete_claim / regenerate_claim_invitation
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.check_claim(p_token text)
RETURNS TABLE (
  invitation_id uuid,
  tenant_id uuid,
  school_name text,
  school_subdomain text,
  role text,
  login_handle text,
  full_name text,
  problem text
)
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
DECLARE
  v_inv public.invitations%ROWTYPE;
  v_school public.tenants%ROWTYPE;
  v_name text;
BEGIN
  IF p_token IS NULL OR length(upper(regexp_replace(p_token, '[^A-Za-z0-9]', '', 'g'))) < 10 THEN
    RETURN QUERY SELECT NULL::uuid, NULL::uuid, NULL::text, NULL::text, NULL::text, NULL::text, NULL::text, 'invite_unknown'::text;
    RETURN;
  END IF;

  -- Codes are hashed after normalizing to uppercase A-Z0-9 (dashes/spaces stripped).
  SELECT * INTO v_inv FROM public.invitations i
  WHERE i.delivery = 'claim_code'
    AND i.token_hash = public.invitation_token_hash(
      upper(regexp_replace(p_token, '[^A-Za-z0-9]', '', 'g'))
    );
  IF NOT FOUND THEN
    RETURN QUERY SELECT NULL::uuid, NULL::uuid, NULL::text, NULL::text, NULL::text, NULL::text, NULL::text, 'invite_unknown'::text;
    RETURN;
  END IF;

  IF v_inv.delivery IS DISTINCT FROM 'claim_code' THEN
    RETURN QUERY SELECT NULL::uuid, NULL::uuid, NULL::text, NULL::text, NULL::text, NULL::text, NULL::text, 'invite_unknown'::text;
    RETURN;
  END IF;

  SELECT * INTO v_school FROM public.tenants t WHERE t.id = v_inv.tenant_id;
  SELECT p.full_name INTO v_name FROM public.profiles p WHERE p.id = v_inv.profile_id;

  RETURN QUERY SELECT
    v_inv.id,
    v_inv.tenant_id,
    v_school.name,
    v_school.subdomain,
    v_inv.role::text,
    v_inv.login_handle,
    v_name,
    CASE
      WHEN v_inv.status = 'accepted' THEN 'invite_used'
      WHEN v_inv.status = 'revoked' THEN 'invite_revoked'
      WHEN v_inv.status = 'expired' OR v_inv.expires_at <= now() THEN 'invite_expired'
      WHEN v_school.subscription_status IN ('suspended', 'cancelled')
        THEN 'school_' || v_school.subscription_status::text
      ELSE NULL
    END;
END;
$$;

CREATE OR REPLACE FUNCTION public.complete_claim(
  p_token text,
  p_user_id uuid,
  p_contact_email text DEFAULT NULL,
  p_contact_phone text DEFAULT NULL
)
RETURNS TABLE (tenant_id uuid, role text, login_handle text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_inv public.invitations%ROWTYPE;
  v_status public.subscription_status;
  v_norm text := upper(regexp_replace(coalesce(p_token, ''), '[^A-Za-z0-9]', '', 'g'));
  v_email text;
  v_phone text;
BEGIN
  IF p_user_id IS NULL THEN
    RAISE EXCEPTION 'invite_unknown: no user' USING ERRCODE = 'invalid_parameter_value';
  END IF;
  IF length(v_norm) < 10 THEN
    RAISE EXCEPTION 'invite_unknown' USING ERRCODE = 'no_data_found';
  END IF;

  SELECT * INTO v_inv FROM public.invitations i
  WHERE i.delivery = 'claim_code'
    AND i.token_hash = public.invitation_token_hash(v_norm)
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'invite_unknown' USING ERRCODE = 'no_data_found';
  END IF;

  IF v_inv.status = 'accepted' THEN
    RAISE EXCEPTION 'invite_used' USING ERRCODE = 'check_violation';
  ELSIF v_inv.status = 'revoked' THEN
    RAISE EXCEPTION 'invite_revoked' USING ERRCODE = 'check_violation';
  ELSIF v_inv.status = 'expired' OR v_inv.expires_at <= now() THEN
    RAISE EXCEPTION 'invite_expired' USING ERRCODE = 'check_violation';
  END IF;

  IF v_inv.profile_id IS DISTINCT FROM p_user_id THEN
    RAISE EXCEPTION 'invite_unknown' USING ERRCODE = 'check_violation';
  END IF;

  SELECT t.subscription_status INTO v_status
  FROM public.tenants t WHERE t.id = v_inv.tenant_id FOR SHARE;
  IF v_status IN ('suspended', 'cancelled') THEN
    RAISE EXCEPTION 'school_%', v_status::text USING ERRCODE = 'insufficient_privilege';
  END IF;

  v_email := NULLIF(lower(btrim(coalesce(p_contact_email, ''))), '');
  IF v_email IS NOT NULL THEN
    IF v_email LIKE '%@no-email.terralearn.internal' THEN
      RAISE EXCEPTION 'invalid_email: reserved domain' USING ERRCODE = 'check_violation';
    END IF;
    IF v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' OR length(v_email) > 320 THEN
      RAISE EXCEPTION 'invalid_email' USING ERRCODE = 'check_violation';
    END IF;
  END IF;
  v_phone := NULLIF(btrim(coalesce(p_contact_phone, '')), '');

  -- Qualify columns: RETURNS TABLE names (tenant_id, role, login_handle) shadow bare refs.
  UPDATE public.profiles AS p
  SET status = 'active',
      must_change_password = false,
      email = COALESCE(v_email, p.email),
      phone = COALESCE(v_phone, p.phone),
      updated_at = now()
  WHERE p.id = p_user_id AND p.tenant_id = v_inv.tenant_id;

  UPDATE public.memberships AS m
  SET status = 'active'
  WHERE m.profile_id = p_user_id
    AND m.tenant_id = v_inv.tenant_id
    AND m.role = v_inv.role;

  UPDATE public.invitations AS i
  SET status = 'accepted',
      accepted_user_id = p_user_id,
      sent_at = coalesce(i.sent_at, now())
  WHERE i.id = v_inv.id;

  INSERT INTO public.audit_log (actor_id, actor_kind, tenant_id, action, resource_type, resource_id, details)
  VALUES (
    p_user_id, 'user', v_inv.tenant_id, 'person.claimed', 'invitation', v_inv.id,
    jsonb_build_object('role', v_inv.role::text, 'login_handle', v_inv.login_handle)
  );

  RETURN QUERY SELECT v_inv.tenant_id, v_inv.role::text, v_inv.login_handle;
END;
$$;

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

REVOKE ALL ON FUNCTION public.check_claim(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.complete_claim(text, uuid, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.regenerate_claim_invitation(uuid, uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.check_claim(text) TO service_role;
GRANT EXECUTE ON FUNCTION public.complete_claim(text, uuid, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.regenerate_claim_invitation(uuid, uuid, text) TO service_role;

-- ---------------------------------------------------------------------------
-- 6. JWT hook: keep 0010 school/platform safeguards; add must_change_password
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.custom_access_token_hook(event jsonb)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
DECLARE
  -- Start clean: only this hook decides tenant_id and app_roles.
  claims jsonb := (event->'claims') - 'tenant_id' - 'app_roles' - 'must_change_password';
  uid uuid := (event->>'user_id')::uuid;
  v_admin_active boolean;
  v_tenant uuid;
  v_status public.subscription_status;
  v_roles text[];
  v_must_change boolean := false;
BEGIN
  -- Platform admins: no tenant, no profile, no memberships.
  SELECT pa.is_active INTO v_admin_active FROM public.platform_admins pa WHERE pa.id = uid;
  IF FOUND THEN
    IF NOT v_admin_active THEN
      RETURN jsonb_build_object('error', jsonb_build_object(
        'http_code', 403, 'message', 'platform_admin_inactive'));
    END IF;
    claims := jsonb_set(claims, '{app_roles}', '["platform_admin"]');
    claims := jsonb_set(claims, '{must_change_password}', 'false');
    RETURN jsonb_set(event, '{claims}', claims);
  END IF;

  SELECT p.tenant_id,
         t.subscription_status,
         array_agg(m.role::text ORDER BY m.role::text),
         bool_or(p.must_change_password)
    INTO v_tenant, v_status, v_roles, v_must_change
  FROM public.profiles p
  JOIN public.tenants t ON t.id = p.tenant_id
  JOIN public.memberships m
    ON m.profile_id = p.id AND m.tenant_id = p.tenant_id
  WHERE p.id = uid
    AND p.status = 'active'
    AND m.status = 'active'
  GROUP BY p.tenant_id, t.subscription_status;

  IF v_status IN ('suspended', 'cancelled') THEN
    RETURN jsonb_build_object('error', jsonb_build_object(
      'http_code', 403, 'message', 'school_' || v_status::text));
  END IF;

  -- No active membership => no tenant_id and no roles => RLS denies everything.
  IF v_tenant IS NOT NULL THEN
    claims := jsonb_set(claims, '{tenant_id}', to_jsonb(v_tenant));
    claims := jsonb_set(claims, '{app_roles}', to_jsonb(v_roles));
    claims := jsonb_set(claims, '{must_change_password}', to_jsonb(coalesce(v_must_change, false)));
  ELSE
    claims := jsonb_set(claims, '{must_change_password}', 'false');
  END IF;

  RETURN jsonb_set(event, '{claims}', claims);
END;
$$;

GRANT EXECUTE ON FUNCTION public.custom_access_token_hook(jsonb)
  TO supabase_auth_admin;
REVOKE EXECUTE ON FUNCTION public.custom_access_token_hook(jsonb)
  FROM PUBLIC, anon, authenticated;

-- Reject reserved synthetic Auth domain on invitation emails (CSV + invite flows).
-- profiles may still store the synthetic Auth address for handle-only accounts.
CREATE OR REPLACE FUNCTION public.reject_synthetic_invitation_email()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF NEW.email IS NOT NULL AND NEW.email ~* '@no-email\.terralearn\.internal$' THEN
    RAISE EXCEPTION 'invalid_email: reserved domain' USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS invitations_reject_synthetic_email ON public.invitations;
CREATE TRIGGER invitations_reject_synthetic_email
  BEFORE INSERT OR UPDATE OF email ON public.invitations
  FOR EACH ROW
  EXECUTE FUNCTION public.reject_synthetic_invitation_email();

NOTIFY pgrst, 'reload schema';

COMMIT;
