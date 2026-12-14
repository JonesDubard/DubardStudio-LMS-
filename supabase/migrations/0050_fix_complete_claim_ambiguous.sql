-- 0050: fix complete_claim ambiguous tenant_id/role/login_handle
-- RETURNS TABLE output names clash with column refs in UPDATE ... WHERE.

BEGIN;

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

REVOKE ALL ON FUNCTION public.complete_claim(text, uuid, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.complete_claim(text, uuid, text, text) TO service_role;

NOTIFY pgrst, 'reload schema';

COMMIT;
