-- 0029: one general background-jobs table (NF-11b). Replaces import_jobs (0008).
--
-- Why: CSV import (US-032b), carry forward a course (US-053a) and the weekly parent
-- digest (US-080a) all need the same thing: save a big task as a job, cut it into
-- items, work through them in batches in the background, and show "x of y".
-- import_jobs only fitted CSV imports and nothing used it, so it is replaced now,
-- before any real data exists. Design: docs/background-jobs.md (NF-11a).
--
--   jobs        one row per job: kind, status, counters, who started it, details (jsonb)
--   job_items   one row per item (a CSV row, a lesson to copy, a parent to email):
--               payload, status, attempts, error, result
--   queue       pgmq queue "jobs". A message is only {job_id, from, to}, never names or emails.
--   timer       pg_cron, every 10 seconds, calls the worker only when the queue has work.
--
-- Who can do what
--   School Admins read their own school's jobs and items (progress and the report).
--   The person who started a job can read it too (for later kinds started by teachers).
--   Only the server writes (service role: the start request and the worker).
--
-- Needs 0008 (import_jobs, invitations). Refuses to run if import_jobs has rows.
-- Safe to re-run.

BEGIN;

-- ---------------------------------------------------------------------------
-- 0. Preflight: import_jobs must be empty (nothing uses it yet).
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF to_regclass('public.import_jobs') IS NOT NULL THEN
    IF EXISTS (SELECT 1 FROM public.import_jobs) THEN
      RAISE EXCEPTION '0029: import_jobs has rows. Move them by hand before replacing the table.';
    END IF;
  END IF;
END $$;

CREATE EXTENSION IF NOT EXISTS pgmq;
CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net;

-- ---------------------------------------------------------------------------
-- 1. Enums
-- ---------------------------------------------------------------------------
DO $$ BEGIN CREATE TYPE public.job_kind AS ENUM ('csv_import', 'course_carry_forward', 'parent_digest');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE TYPE public.job_status AS ENUM ('queued', 'processing', 'completed', 'failed');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE TYPE public.job_item_status AS ENUM ('pending', 'done', 'skipped', 'failed');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

-- ---------------------------------------------------------------------------
-- 2. jobs (replaces import_jobs)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.jobs (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id     uuid NOT NULL REFERENCES public.tenants (id),
  kind          public.job_kind NOT NULL,
  status        public.job_status NOT NULL DEFAULT 'queued',
  created_by    uuid,
  details       jsonb NOT NULL DEFAULT '{}'::jsonb,
  total_items   integer NOT NULL DEFAULT 0,
  done_items    integer NOT NULL DEFAULT 0,
  skipped_items integer NOT NULL DEFAULT 0,
  failed_items  integer NOT NULL DEFAULT 0,
  created_at    timestamptz NOT NULL DEFAULT now(),
  started_at    timestamptz,
  completed_at  timestamptz,
  CONSTRAINT jobs_id_tenant_id_key UNIQUE (id, tenant_id),
  CONSTRAINT jobs_created_by_tenant_fk
    FOREIGN KEY (created_by, tenant_id)
    REFERENCES public.profiles (id, tenant_id) ON DELETE SET NULL (created_by),
  CONSTRAINT jobs_details_is_object CHECK (jsonb_typeof(details) = 'object'),
  CONSTRAINT jobs_counts_valid CHECK (
    total_items >= 0 AND done_items >= 0 AND skipped_items >= 0 AND failed_items >= 0
    AND done_items + skipped_items + failed_items <= total_items)
);

CREATE INDEX IF NOT EXISTS jobs_tenant_created_idx ON public.jobs (tenant_id, created_at DESC);
CREATE INDEX IF NOT EXISTS jobs_created_by_idx ON public.jobs (created_by) WHERE created_by IS NOT NULL;

-- ---------------------------------------------------------------------------
-- 3. job_items: one row per unit of work. This is what lets a retried batch
--    skip items that are already finished, and what the final report reads.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.job_items (
  id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  tenant_id  uuid NOT NULL REFERENCES public.tenants (id),
  job_id     uuid NOT NULL,
  item_no    integer NOT NULL,
  payload    jsonb NOT NULL,
  status     public.job_item_status NOT NULL DEFAULT 'pending',
  attempts   smallint NOT NULL DEFAULT 0,
  lease_until timestamptz,
  error      text,
  result     jsonb,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT job_items_job_item_no_key UNIQUE (job_id, item_no),
  CONSTRAINT job_items_item_no_positive CHECK (item_no > 0),
  CONSTRAINT job_items_job_tenant_fk
    FOREIGN KEY (job_id, tenant_id) REFERENCES public.jobs (id, tenant_id) ON DELETE CASCADE,
  -- A failed or skipped item always says why.
  CONSTRAINT job_items_reason_when_not_done
    CHECK (status NOT IN ('failed', 'skipped') OR coalesce(error, '') <> '')
);

ALTER TABLE public.job_items ADD COLUMN IF NOT EXISTS lease_until timestamptz;

CREATE INDEX IF NOT EXISTS job_items_tenant_id_idx ON public.job_items (tenant_id);
CREATE INDEX IF NOT EXISTS job_items_job_status_idx ON public.job_items (job_id, status, item_no);

-- ---------------------------------------------------------------------------
-- 4. invitations.import_job_id -> invitations.job_id, then drop import_jobs
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns
             WHERE table_schema = 'public' AND table_name = 'invitations' AND column_name = 'import_job_id') THEN
    ALTER TABLE public.invitations DROP CONSTRAINT IF EXISTS invitations_import_job_tenant_fk;
    DROP INDEX IF EXISTS public.invitations_import_job_id_idx;
    ALTER TABLE public.invitations RENAME COLUMN import_job_id TO job_id;
  END IF;
END $$;

ALTER TABLE public.invitations DROP CONSTRAINT IF EXISTS invitations_job_tenant_fk;
ALTER TABLE public.invitations
  ADD CONSTRAINT invitations_job_tenant_fk
  FOREIGN KEY (job_id, tenant_id) REFERENCES public.jobs (id, tenant_id) ON DELETE SET NULL (job_id);
CREATE INDEX IF NOT EXISTS invitations_job_id_idx ON public.invitations (job_id) WHERE job_id IS NOT NULL;

DROP TABLE IF EXISTS public.import_jobs;
DROP TYPE IF EXISTS public.import_status;
DROP TYPE IF EXISTS public.import_kind;


-- ---------------------------------------------------------------------------
-- 5. RLS and grants
-- ---------------------------------------------------------------------------
ALTER TABLE public.jobs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.job_items ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS tenant_isolation ON public.jobs;
CREATE POLICY tenant_isolation ON public.jobs AS RESTRICTIVE FOR ALL TO authenticated
  USING (tenant_id = (SELECT public.jwt_tenant_id()));
DROP POLICY IF EXISTS tenant_isolation ON public.job_items;
CREATE POLICY tenant_isolation ON public.job_items AS RESTRICTIVE FOR ALL TO authenticated
  USING (tenant_id = (SELECT public.jwt_tenant_id()));

DROP POLICY IF EXISTS jobs_read ON public.jobs;
CREATE POLICY jobs_read ON public.jobs FOR SELECT TO authenticated
  USING ((SELECT public.jwt_has_role('school_admin')) OR created_by = (SELECT auth.uid()));

DROP POLICY IF EXISTS job_items_read ON public.job_items;
CREATE POLICY job_items_read ON public.job_items FOR SELECT TO authenticated
  USING ((SELECT public.jwt_has_role('school_admin'))
         OR job_id IN (SELECT j.id FROM public.jobs j WHERE j.created_by = (SELECT auth.uid())));

REVOKE ALL ON TABLE public.jobs, public.job_items FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.jobs, public.job_items TO authenticated;
GRANT ALL ON TABLE public.jobs, public.job_items TO service_role;

-- ---------------------------------------------------------------------------
-- 6. Functions the start request and the worker call (service role only)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.start_job(
  p_tenant_id uuid,
  p_kind text,
  p_created_by uuid,
  p_details jsonb,
  p_items jsonb,
  p_batch_size integer DEFAULT 50
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER -- pgmq.send: the service role has no rights on the pgmq schema
SET search_path = ''
AS $$
DECLARE
  v_id uuid;
  v_total integer;
  v_from integer := 1;
BEGIN
  IF p_kind IS NULL OR p_kind NOT IN ('csv_import', 'course_carry_forward', 'parent_digest') THEN
    RAISE EXCEPTION 'invalid_kind: %', p_kind USING ERRCODE = 'check_violation';
  END IF;
  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'invalid_items: a non-empty JSON array is required' USING ERRCODE = 'check_violation';
  END IF;
  v_total := jsonb_array_length(p_items);
  IF v_total > 5000 THEN
    RAISE EXCEPTION 'too_many_items: % (at most 5000 per job)', v_total USING ERRCODE = 'check_violation';
  END IF;
  IF p_batch_size IS NULL OR p_batch_size NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'invalid_items: batch size must be 1 to 500' USING ERRCODE = 'check_violation';
  END IF;

  INSERT INTO public.jobs (tenant_id, kind, created_by, details, total_items)
  VALUES (p_tenant_id, p_kind::public.job_kind, p_created_by, coalesce(p_details, '{}'::jsonb), v_total)
  RETURNING id INTO v_id;

  INSERT INTO public.job_items (tenant_id, job_id, item_no, payload)
  SELECT p_tenant_id, v_id, e.ord::integer, e.value
  FROM jsonb_array_elements(p_items) WITH ORDINALITY AS e(value, ord);

  WHILE v_from <= v_total LOOP
    PERFORM pgmq.send('jobs', jsonb_build_object(
      'job_id', v_id, 'from', v_from, 'to', least(v_from + p_batch_size - 1, v_total)));
    v_from := v_from + p_batch_size;
  END LOOP;

  RETURN v_id;
END;
$$;


DROP FUNCTION IF EXISTS public.claim_job_item(uuid, integer);
CREATE OR REPLACE FUNCTION public.claim_job_item(p_job_id uuid, p_item_no integer, p_lease_seconds integer DEFAULT 120)
RETURNS TABLE (go boolean, busy boolean, tenant_id uuid, kind text, details jsonb, payload jsonb, attempts smallint)
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_item public.job_items%ROWTYPE;
  v_job  public.jobs%ROWTYPE;
BEGIN
  SELECT * INTO v_job FROM public.jobs j WHERE j.id = p_job_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'job_not_found: %', p_job_id USING ERRCODE = 'no_data_found';
  END IF;

  SELECT * INTO v_item FROM public.job_items i
  WHERE i.job_id = p_job_id AND i.item_no = p_item_no
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'job_not_found: item % of %', p_item_no, p_job_id USING ERRCODE = 'no_data_found';
  END IF;

  IF v_item.status <> 'pending' THEN
    RETURN QUERY SELECT false, false, v_job.tenant_id, v_job.kind::text, v_job.details, v_item.payload, v_item.attempts;
    RETURN;
  END IF;

  IF v_item.lease_until > now() THEN
    RETURN QUERY SELECT false, true, v_job.tenant_id, v_job.kind::text, v_job.details, v_item.payload, v_item.attempts;
    RETURN;
  END IF;

  IF v_item.attempts >= 3 THEN
    PERFORM public.finish_job_item(p_job_id, p_item_no, 'failed',
      'crashed the worker 3 times, skipped', NULL);
    RETURN QUERY SELECT false, false, v_job.tenant_id, v_job.kind::text, v_job.details, v_item.payload, v_item.attempts;
    RETURN;
  END IF;

  UPDATE public.job_items i
  SET attempts = i.attempts + 1,
      lease_until = now() + make_interval(secs => greatest(coalesce(p_lease_seconds, 120), 0)),
      updated_at = now()
  WHERE i.id = v_item.id;

  UPDATE public.jobs j SET status = 'processing', started_at = coalesce(j.started_at, now())
  WHERE j.id = p_job_id AND j.status = 'queued';

  RETURN QUERY SELECT true, false, v_job.tenant_id, v_job.kind::text, v_job.details, v_item.payload,
    (v_item.attempts + 1)::smallint;
END;
$$;


CREATE OR REPLACE FUNCTION public.finish_job_item(
  p_job_id uuid,
  p_item_no integer,
  p_status text,
  p_error text,
  p_result jsonb
)
RETURNS boolean
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_status public.job_item_status;
BEGIN
  IF p_status IS NULL OR p_status NOT IN ('done', 'skipped', 'failed') THEN
    RAISE EXCEPTION 'invalid_status: %', p_status USING ERRCODE = 'check_violation';
  END IF;
  v_status := p_status::public.job_item_status;

  UPDATE public.job_items i
  SET status = v_status, error = left(p_error, 500), result = p_result, lease_until = NULL, updated_at = now()
  WHERE i.job_id = p_job_id AND i.item_no = p_item_no AND i.status = 'pending';
  IF NOT FOUND THEN
    RETURN false;
  END IF;

  UPDATE public.jobs j SET
    done_items    = j.done_items    + (v_status = 'done')::integer,
    skipped_items = j.skipped_items + (v_status = 'skipped')::integer,
    failed_items  = j.failed_items  + (v_status = 'failed')::integer,
    status = CASE WHEN j.done_items + j.skipped_items + j.failed_items + 1 = j.total_items
                  THEN 'completed'::public.job_status ELSE 'processing'::public.job_status END,
    started_at = coalesce(j.started_at, now()),
    completed_at = CASE WHEN j.done_items + j.skipped_items + j.failed_items + 1 = j.total_items
                        THEN now() ELSE NULL END
  WHERE j.id = p_job_id;
  RETURN true;
END;
$$;


DROP FUNCTION IF EXISTS public.give_up_job_batch(uuid, integer, integer, text);
CREATE OR REPLACE FUNCTION public.give_up_job_batch(
  p_job_id uuid, p_from integer, p_to integer, p_reason text
)
RETURNS TABLE (failed integer, held integer)
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_no integer;
  v_count integer := 0;
  v_held integer;
BEGIN
  FOR v_no IN
    SELECT i.item_no FROM public.job_items i
    WHERE i.job_id = p_job_id AND i.item_no BETWEEN p_from AND p_to AND i.status = 'pending'
      AND (i.lease_until IS NULL OR i.lease_until <= now())
    ORDER BY i.item_no
  LOOP
    IF public.finish_job_item(p_job_id, v_no, 'failed', coalesce(p_reason, 'batch given up'), NULL) THEN
      v_count := v_count + 1;
    END IF;
  END LOOP;
  SELECT count(*) INTO v_held FROM public.job_items i
  WHERE i.job_id = p_job_id AND i.item_no BETWEEN p_from AND p_to AND i.status = 'pending';
  RETURN QUERY SELECT v_count, v_held;
END;
$$;

REVOKE ALL ON FUNCTION public.start_job(uuid, text, uuid, jsonb, jsonb, integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.claim_job_item(uuid, integer, integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.finish_job_item(uuid, integer, text, text, jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.give_up_job_batch(uuid, integer, integer, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.start_job(uuid, text, uuid, jsonb, jsonb, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.claim_job_item(uuid, integer, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.finish_job_item(uuid, integer, text, text, jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.give_up_job_batch(uuid, integer, integer, text) TO service_role;

-- ---------------------------------------------------------------------------
-- 7. Queue and timer
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  PERFORM pgmq.create('jobs');
EXCEPTION WHEN duplicate_table OR duplicate_object THEN NULL;
END $$;


CREATE OR REPLACE FUNCTION public.read_job_batches(p_count integer DEFAULT 1, p_hide_seconds integer DEFAULT 60)
RETURNS TABLE (msg_id bigint, read_ct integer, message jsonb)
LANGUAGE sql
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT r.msg_id, r.read_ct, r.message FROM pgmq.read('jobs', p_hide_seconds, p_count) r;
$$;

CREATE OR REPLACE FUNCTION public.delete_job_batch(p_msg_id bigint)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT pgmq.delete('jobs', p_msg_id);
$$;

CREATE OR REPLACE FUNCTION public.release_job_batch(p_msg_id bigint)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  PERFORM pgmq.set_vt('jobs', p_msg_id, 0);
END;
$$;

REVOKE ALL ON FUNCTION public.read_job_batches(integer, integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.release_job_batch(bigint) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.release_job_batch(bigint) TO service_role;
REVOKE ALL ON FUNCTION public.delete_job_batch(bigint) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.read_job_batches(integer, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.delete_job_batch(bigint) TO service_role;


CREATE SCHEMA IF NOT EXISTS private;
CREATE OR REPLACE FUNCTION private.kick_jobs_worker()
RETURNS void
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_url text;
  v_token text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pgmq.q_jobs WHERE vt <= now()) THEN
    RETURN;
  END IF;
  SELECT s.decrypted_secret INTO v_url FROM vault.decrypted_secrets s WHERE s.name = 'background_worker_url';
  SELECT s.decrypted_secret INTO v_token FROM vault.decrypted_secrets s WHERE s.name = 'background_worker_auth_token';
  IF v_url IS NULL OR v_token IS NULL THEN
    RAISE WARNING 'jobs are waiting but Vault has no %',
      CASE WHEN v_url IS NULL THEN 'background_worker_url' ELSE 'background_worker_auth_token' END;
    RETURN;
  END IF;
  PERFORM net.http_post(
    url := v_url,
    body := '{}'::jsonb,
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_token),
    timeout_milliseconds := 5000);
END;
$$;
REVOKE ALL ON FUNCTION private.kick_jobs_worker() FROM PUBLIC, anon, authenticated;


CREATE OR REPLACE FUNCTION private.sweep_stale_jobs()
RETURNS integer
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_job uuid;
  v_no integer;
  v_count integer := 0;
BEGIN
  FOR v_job IN
    SELECT j.id FROM public.jobs j
    WHERE j.status IN ('queued', 'processing')
      AND j.created_at < now() - interval '10 minutes'
      AND NOT EXISTS (SELECT 1 FROM pgmq.q_jobs q WHERE q.message->>'job_id' = j.id::text)
      AND NOT EXISTS (SELECT 1 FROM public.job_items i
                      WHERE i.job_id = j.id
                        AND (i.updated_at > now() - interval '10 minutes' OR i.lease_until > now()))
  LOOP
    FOR v_no IN
      SELECT i.item_no FROM public.job_items i WHERE i.job_id = v_job AND i.status = 'pending'
    LOOP
      IF public.finish_job_item(v_job, v_no, 'failed', 'the import stopped before this row; upload it again', NULL) THEN
        v_count := v_count + 1;
      END IF;
    END LOOP;
    UPDATE public.jobs SET status = 'failed', completed_at = now()
    WHERE id = v_job AND status IN ('queued', 'processing');
  END LOOP;
  RETURN v_count;
END;
$$;
REVOKE ALL ON FUNCTION private.sweep_stale_jobs() FROM PUBLIC, anon, authenticated;

DO $$ BEGIN
  PERFORM cron.schedule('jobs-worker', '10 seconds', 'SELECT private.kick_jobs_worker()');
  PERFORM cron.schedule('jobs-sweep', '*/5 * * * *', 'SELECT private.sweep_stale_jobs()');
END $$;

COMMIT;
