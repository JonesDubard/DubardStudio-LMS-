-- Tests for 0031: the audit log has an index for "newest first" and for a date range alone.
-- Run on a database with 0001-0031 applied; rolled back at the end.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f tests/rls/0031_audit_log_browse_index_tests.sql
\pset tuples_only on
\pset format unaligned
BEGIN;
CREATE SCHEMA rls_test;
CREATE FUNCTION rls_test.is(label text, got text, want text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF got IS DISTINCT FROM want THEN RAISE EXCEPTION 'FAIL - % (got %, want %)', label, got, want; END IF;
  RAISE NOTICE 'ok - %', label;
END $$;

SELECT rls_test.is('the browse index exists and is on (created_at DESC, id DESC)',
  (SELECT pg_get_indexdef(i.indexrelid) FROM pg_index i
   WHERE i.indexrelid = 'public.audit_log_created_idx'::regclass),
  'CREATE INDEX audit_log_created_idx ON public.audit_log USING btree (created_at DESC, id DESC)');

-- The query the admin-list-audit function runs, on enough rows for the planner to care: with a
-- sequential scan off, it must be answered from this index with no separate sort.
CREATE FUNCTION rls_test.plan(q text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE line text; out text := '';
BEGIN
  FOR line IN EXECUTE 'EXPLAIN ' || q LOOP out := out || line || E'\n'; END LOOP;
  RETURN out;
END $$;

INSERT INTO public.audit_log (actor_kind, action, resource_type, created_at)
SELECT 'system', 'test.row', 'test', now() - (g || ' minutes')::interval FROM generate_series(1, 2000) g;
ANALYZE public.audit_log;
SET LOCAL enable_seqscan = off;

SELECT rls_test.is('newest-first paging reads the index',
  (rls_test.plan($q$SELECT id FROM public.audit_log ORDER BY created_at DESC, id DESC LIMIT 25$q$)
     LIKE '%audit_log_created_idx%')::text, 'true');
SELECT rls_test.is('newest-first paging needs no separate sort',
  (rls_test.plan($q$SELECT id FROM public.audit_log ORDER BY created_at DESC, id DESC LIMIT 25$q$)
     LIKE '%Sort%')::text, 'false');
SELECT rls_test.is('a date range alone reads the index',
  (rls_test.plan($q$SELECT id FROM public.audit_log
      WHERE created_at >= now() - interval '1 hour' AND created_at < now()
      ORDER BY created_at DESC, id DESC LIMIT 25$q$) LIKE '%audit_log_created_idx%')::text, 'true');

\echo 'All 0031 tests passed. Rolling back.'
ROLLBACK;