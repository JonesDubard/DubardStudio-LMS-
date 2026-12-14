-- 0049: fix allocate_login_handle upsert alias reference
-- PostgreSQL rejects public.login_handle_seq.next_value in ON CONFLICT when the
-- target is aliased (invalid reference to FROM-clause entry).

BEGIN;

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

NOTIFY pgrst, 'reload schema';

COMMIT;
