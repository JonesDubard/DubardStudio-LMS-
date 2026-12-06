-- 0031: an index for browsing the audit log by date (US-015.1).
--   admin-list-audit shows the newest entries first and can filter on a date range alone. 0010 already
--   indexes (tenant, date), (admin, date) and (action, date), but nothing serves "all entries, newest first"
--   or "this date range" on its own, so those would read and sort the whole log as it grows.
--   This index serves both, and the id keeps the order stable when two entries share a moment.
--
-- Use the next free migration number for this file. Safe to re-run. Needs 0010 (audit_log).

BEGIN;

DO $$
BEGIN
  IF to_regclass('public.audit_log') IS NULL THEN
    RAISE EXCEPTION '0031 needs 0010 (audit_log) applied first';
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS audit_log_created_idx
  ON public.audit_log (created_at DESC, id DESC);

NOTIFY pgrst, 'reload schema';

COMMIT;