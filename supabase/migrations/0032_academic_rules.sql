-- 0032: rules for the academic structure (US-026).
--   1. unique names      one year name per school, one term name per year
--   2. term dates        a term must sit inside its academic year, and a year's dates
--                        cannot move so that a term falls outside it
--   3. safe deletes      a year, term, class, subject, class link or course that is still
--                        in use is refused with a plain message that says what is in the way
--
-- Who may do what is NOT changed here: School Admins write, every member of the school
-- reads (0005). These rules apply to everyone, the service role included.
--
-- Messages start with a short code ("term_outside_year: ...") so the app can show the text
-- after the code as it is (see lib/academic/errors.ts). Refused deletes use the
-- foreign_key_violation error code (23503), like the plain foreign keys they sit in front of.
--
-- Rename this file to the next free number at merge time (check origin/main).
-- Needs 0006 and 0008 applied first. Safe to re-run.

BEGIN;

-- ---------------------------------------------------------------------------
-- 0. Preflight: existing data that would break a new rule is listed in one message
-- ---------------------------------------------------------------------------

DO $$
DECLARE
  problems text[] := '{}';
  n bigint;
BEGIN
  IF to_regclass('public.enrollments') IS NULL THEN
    RAISE EXCEPTION '0032 needs 0008 applied first (enrollments)';
  END IF;

  SELECT count(*) INTO n FROM (
    SELECT 1 FROM public.academic_years GROUP BY tenant_id, name HAVING count(*) > 1
  ) d;
  IF n > 0 THEN problems := problems || format('academic_years: %s duplicated name(s) within a school', n); END IF;

  SELECT count(*) INTO n FROM (
    SELECT 1 FROM public.terms GROUP BY academic_year_id, name HAVING count(*) > 1
  ) d;
  IF n > 0 THEN problems := problems || format('terms: %s duplicated name(s) within a year', n); END IF;

  SELECT count(*) INTO n
  FROM public.terms t
  JOIN public.academic_years y ON y.id = t.academic_year_id AND y.tenant_id = t.tenant_id
  WHERE t.start_date < y.start_date OR t.end_date > y.end_date;
  IF n > 0 THEN problems := problems || format('terms: %s term(s) fall outside their academic year', n); END IF;

  IF array_length(problems, 1) > 0 THEN
    RAISE EXCEPTION E'0032 preflight failed. Fix this data first, then re-run:\n - %',
      array_to_string(problems, E'\n - ');
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 1. Unique names for years and terms. Subjects and courses already have theirs (0006).
--    Class names are deliberately NOT unique: 0013_class_name_not_unique.sql dropped that rule.
-- ---------------------------------------------------------------------------

CREATE UNIQUE INDEX IF NOT EXISTS academic_years_tenant_name_key
  ON public.academic_years (tenant_id, name);

CREATE UNIQUE INDEX IF NOT EXISTS terms_year_name_key
  ON public.terms (academic_year_id, name);

-- ---------------------------------------------------------------------------
-- 2. Helpers for readable messages
-- ---------------------------------------------------------------------------

-- plural_count(3, 'term', 'terms') -> '3 terms'; plural_count(1, ...) -> '1 term'
CREATE OR REPLACE FUNCTION public.plural_count(n bigint, one_word text, many_word text)
RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = ''
AS $$ SELECT n::text || ' ' || CASE WHEN n = 1 THEN one_word ELSE many_word END $$;

-- join_parts({'1 student','2 lessons','3 links'}) -> '1 student, 2 lessons and 3 links'
CREATE OR REPLACE FUNCTION public.join_parts(parts text[])
RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = ''
AS $$
  SELECT CASE
    WHEN cardinality(parts) <= 1 THEN coalesce(parts[1], '')
    ELSE array_to_string(parts[1:cardinality(parts) - 1], ', ') || ' and ' || parts[cardinality(parts)]
  END
$$;

REVOKE ALL ON FUNCTION public.plural_count(bigint, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.join_parts(text[]) FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. A term must sit inside its academic year
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.terms_check_dates()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  y record;
BEGIN
  -- Only a year of the same school counts. A year of another school is left to the
  -- foreign key, so this message never shows another school's dates.
  SELECT a.name, a.start_date, a.end_date INTO y
  FROM public.academic_years a
  WHERE a.id = NEW.academic_year_id AND a.tenant_id = NEW.tenant_id;

  IF FOUND AND (NEW.start_date < y.start_date OR NEW.end_date > y.end_date) THEN
    RAISE EXCEPTION 'term_outside_year: % (% to %) must be inside % (% to %).',
      NEW.name,
      to_char(NEW.start_date, 'FMDD Mon YYYY'), to_char(NEW.end_date, 'FMDD Mon YYYY'),
      y.name,
      to_char(y.start_date, 'FMDD Mon YYYY'), to_char(y.end_date, 'FMDD Mon YYYY')
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.terms_check_dates() FROM PUBLIC;

DROP TRIGGER IF EXISTS terms_check_dates ON public.terms;
CREATE TRIGGER terms_check_dates
  BEFORE INSERT OR UPDATE OF academic_year_id, start_date, end_date ON public.terms
  FOR EACH ROW EXECUTE FUNCTION public.terms_check_dates();

-- ...and a year's dates cannot move so that one of its terms falls outside it.
CREATE OR REPLACE FUNCTION public.academic_years_check_dates()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  n bigint;
  first_name text;
BEGIN
  SELECT count(*), min(t.name) INTO n, first_name
  FROM public.terms t
  WHERE t.academic_year_id = NEW.id
    AND t.tenant_id = NEW.tenant_id
    AND (t.start_date < NEW.start_date OR t.end_date > NEW.end_date);

  IF n > 0 THEN
    RAISE EXCEPTION 'year_excludes_terms: These dates would leave % outside %, starting with %. Change those terms first.',
      public.plural_count(n, 'term', 'terms'), NEW.name, first_name
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.academic_years_check_dates() FROM PUBLIC;

DROP TRIGGER IF EXISTS academic_years_check_dates ON public.academic_years;
CREATE TRIGGER academic_years_check_dates
  BEFORE UPDATE OF start_date, end_date ON public.academic_years
  FOR EACH ROW EXECUTE FUNCTION public.academic_years_check_dates();

-- ---------------------------------------------------------------------------
-- 4. Deletes that would orphan data are refused with a clear message (US-026.7)
--    The counts only look at the row's own school. SECURITY DEFINER so they are
--    right whatever the caller's row-level security can see.
-- ---------------------------------------------------------------------------

-- Academic year: refused while it has terms or student enrolments.
CREATE OR REPLACE FUNCTION public.guard_academic_year_delete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  n_terms bigint;
  n_students bigint;
  parts text[] := '{}';
BEGIN
  SELECT count(*) INTO n_terms FROM public.terms t
  WHERE t.academic_year_id = OLD.id AND t.tenant_id = OLD.tenant_id;
  SELECT count(*) INTO n_students FROM public.enrollments e
  WHERE e.academic_year_id = OLD.id AND e.tenant_id = OLD.tenant_id;

  IF n_terms > 0 THEN parts := parts || public.plural_count(n_terms, 'term', 'terms'); END IF;
  IF n_students > 0 THEN parts := parts || public.plural_count(n_students, 'student enrolment', 'student enrolments'); END IF;

  IF cardinality(parts) > 0 THEN
    RAISE EXCEPTION 'year_in_use: % still has %. Remove them before deleting the year.',
      OLD.name, public.join_parts(parts) USING ERRCODE = 'foreign_key_violation';
  END IF;
  RETURN OLD;
END;
$$;

-- Term: refused while it has courses (and says how many lessons they hold).
CREATE OR REPLACE FUNCTION public.guard_term_delete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  n_courses bigint;
  n_lessons bigint;
  parts text[] := '{}';
BEGIN
  SELECT count(*) INTO n_courses FROM public.courses c
  WHERE c.term_id = OLD.id AND c.tenant_id = OLD.tenant_id;
  SELECT count(*) INTO n_lessons FROM public.lessons l
  JOIN public.courses c ON c.id = l.course_id AND c.tenant_id = l.tenant_id
  WHERE c.term_id = OLD.id AND l.tenant_id = OLD.tenant_id;

  IF n_courses > 0 THEN parts := parts || public.plural_count(n_courses, 'course', 'courses'); END IF;
  IF n_lessons > 0 THEN parts := parts || public.plural_count(n_lessons, 'lesson', 'lessons'); END IF;

  IF cardinality(parts) > 0 THEN
    RAISE EXCEPTION 'term_in_use: % still has %. Delete the courses (and their lessons) before deleting the term.',
      OLD.name, public.join_parts(parts) USING ERRCODE = 'foreign_key_violation';
  END IF;
  RETURN OLD;
END;
$$;

-- Class: refused while it has students, lessons or linked subjects.
CREATE OR REPLACE FUNCTION public.guard_class_delete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  n_students bigint;
  n_lessons bigint;
  n_links bigint;
  parts text[] := '{}';
BEGIN
  SELECT count(DISTINCT e.student_id) INTO n_students FROM public.enrollments e
  WHERE e.class_id = OLD.id AND e.tenant_id = OLD.tenant_id;
  SELECT count(*) INTO n_lessons FROM public.lessons l
  JOIN public.courses c ON c.id = l.course_id AND c.tenant_id = l.tenant_id
  JOIN public.class_subjects cs ON cs.id = c.class_subject_id AND cs.tenant_id = c.tenant_id
  WHERE cs.class_id = OLD.id AND l.tenant_id = OLD.tenant_id;
  SELECT count(*) INTO n_links FROM public.class_subjects cs
  WHERE cs.class_id = OLD.id AND cs.tenant_id = OLD.tenant_id;

  IF n_students > 0 THEN parts := parts || public.plural_count(n_students, 'student', 'students'); END IF;
  IF n_lessons > 0 THEN parts := parts || public.plural_count(n_lessons, 'lesson', 'lessons'); END IF;
  IF n_links > 0 THEN parts := parts || public.plural_count(n_links, 'linked subject', 'linked subjects'); END IF;

  IF cardinality(parts) > 0 THEN
    RAISE EXCEPTION 'class_in_use: % still has %. Remove or move them before deleting the class.',
      OLD.name, public.join_parts(parts) USING ERRCODE = 'foreign_key_violation';
  END IF;
  RETURN OLD;
END;
$$;

-- Subject: refused while it is linked to classes or has lessons.
CREATE OR REPLACE FUNCTION public.guard_subject_delete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  n_links bigint;
  n_lessons bigint;
  parts text[] := '{}';
BEGIN
  SELECT count(*) INTO n_links FROM public.class_subjects cs
  WHERE cs.subject_id = OLD.id AND cs.tenant_id = OLD.tenant_id;
  SELECT count(*) INTO n_lessons FROM public.lessons l
  JOIN public.courses c ON c.id = l.course_id AND c.tenant_id = l.tenant_id
  JOIN public.class_subjects cs ON cs.id = c.class_subject_id AND cs.tenant_id = c.tenant_id
  WHERE cs.subject_id = OLD.id AND l.tenant_id = OLD.tenant_id;

  IF n_links > 0 THEN parts := parts || public.plural_count(n_links, 'linked class', 'linked classes'); END IF;
  IF n_lessons > 0 THEN parts := parts || public.plural_count(n_lessons, 'lesson', 'lessons'); END IF;

  IF cardinality(parts) > 0 THEN
    RAISE EXCEPTION 'subject_in_use: % still has %. Remove them before deleting the subject.',
      OLD.name, public.join_parts(parts) USING ERRCODE = 'foreign_key_violation';
  END IF;
  RETURN OLD;
END;
$$;

-- Class-subject link (unlinking): refused while courses use it.
CREATE OR REPLACE FUNCTION public.guard_class_subject_delete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  n_courses bigint;
  n_lessons bigint;
  parts text[] := '{}';
BEGIN
  SELECT count(*) INTO n_courses FROM public.courses c
  WHERE c.class_subject_id = OLD.id AND c.tenant_id = OLD.tenant_id;
  SELECT count(*) INTO n_lessons FROM public.lessons l
  JOIN public.courses c ON c.id = l.course_id AND c.tenant_id = l.tenant_id
  WHERE c.class_subject_id = OLD.id AND l.tenant_id = OLD.tenant_id;

  IF n_courses > 0 THEN parts := parts || public.plural_count(n_courses, 'course', 'courses'); END IF;
  IF n_lessons > 0 THEN parts := parts || public.plural_count(n_lessons, 'lesson', 'lessons'); END IF;

  IF cardinality(parts) > 0 THEN
    RAISE EXCEPTION 'class_subject_in_use: This subject is taught in this class through %. Delete the courses before unlinking it.',
      public.join_parts(parts) USING ERRCODE = 'foreign_key_violation';
  END IF;
  RETURN OLD;
END;
$$;

-- Course: refused while it has lessons or assessments. Its (then unused) gradebook
-- categories go with it, so an empty course can be deleted in one step.
CREATE OR REPLACE FUNCTION public.guard_course_delete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  n_lessons bigint;
  n_assessments bigint;
  parts text[] := '{}';
BEGIN
  SELECT count(*) INTO n_lessons FROM public.lessons l
  WHERE l.course_id = OLD.id AND l.tenant_id = OLD.tenant_id;
  SELECT count(*) INTO n_assessments FROM public.assessments a
  WHERE a.course_id = OLD.id AND a.tenant_id = OLD.tenant_id;

  IF n_lessons > 0 THEN parts := parts || public.plural_count(n_lessons, 'lesson', 'lessons'); END IF;
  IF n_assessments > 0 THEN parts := parts || public.plural_count(n_assessments, 'assessment', 'assessments'); END IF;

  IF cardinality(parts) > 0 THEN
    RAISE EXCEPTION 'course_in_use: This course still has %. Remove them before deleting the course.',
      public.join_parts(parts) USING ERRCODE = 'foreign_key_violation';
  END IF;

  DELETE FROM public.gradebook_categories g
  WHERE g.course_id = OLD.id AND g.tenant_id = OLD.tenant_id;
  RETURN OLD;
END;
$$;

DO $$
DECLARE
  f text;
BEGIN
  FOREACH f IN ARRAY ARRAY[
    'guard_academic_year_delete()', 'guard_term_delete()', 'guard_class_delete()',
    'guard_subject_delete()', 'guard_class_subject_delete()', 'guard_course_delete()'
  ] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC', f);
  END LOOP;
END $$;

DROP TRIGGER IF EXISTS academic_years_delete_guard ON public.academic_years;
CREATE TRIGGER academic_years_delete_guard
  BEFORE DELETE ON public.academic_years
  FOR EACH ROW EXECUTE FUNCTION public.guard_academic_year_delete();

DROP TRIGGER IF EXISTS terms_delete_guard ON public.terms;
CREATE TRIGGER terms_delete_guard
  BEFORE DELETE ON public.terms
  FOR EACH ROW EXECUTE FUNCTION public.guard_term_delete();

DROP TRIGGER IF EXISTS classes_delete_guard ON public.classes;
CREATE TRIGGER classes_delete_guard
  BEFORE DELETE ON public.classes
  FOR EACH ROW EXECUTE FUNCTION public.guard_class_delete();

DROP TRIGGER IF EXISTS subjects_delete_guard ON public.subjects;
CREATE TRIGGER subjects_delete_guard
  BEFORE DELETE ON public.subjects
  FOR EACH ROW EXECUTE FUNCTION public.guard_subject_delete();

DROP TRIGGER IF EXISTS class_subjects_delete_guard ON public.class_subjects;
CREATE TRIGGER class_subjects_delete_guard
  BEFORE DELETE ON public.class_subjects
  FOR EACH ROW EXECUTE FUNCTION public.guard_class_subject_delete();

DROP TRIGGER IF EXISTS courses_delete_guard ON public.courses;
CREATE TRIGGER courses_delete_guard
  BEFORE DELETE ON public.courses
  FOR EACH ROW EXECUTE FUNCTION public.guard_course_delete();

NOTIFY pgrst, 'reload schema';

COMMIT;