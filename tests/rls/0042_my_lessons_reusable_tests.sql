-- Tests for 0042: my_lessons() returns is_reusable, so the teacher's Library page can filter on it.
-- Rolled back at the end.
\pset tuples_only on
\pset format unaligned
BEGIN;

DO $$
BEGIN
  IF position('l.is_reusable' IN pg_get_functiondef(
       'public.my_lessons(uuid, uuid, uuid, text, integer, text)'::regprocedure)) = 0 THEN
    RAISE EXCEPTION 'FAIL - my_lessons() does not return is_reusable';
  END IF;
  RAISE NOTICE 'ok - my_lessons() returns is_reusable';

  IF has_function_privilege('anon', 'public.my_lessons(uuid, uuid, uuid, text, integer, text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL - anon can call my_lessons()';
  END IF;
  RAISE NOTICE 'ok - still not callable signed out';
END $$;

\echo 'All 0042 tests passed. Rolling back.'
ROLLBACK;
