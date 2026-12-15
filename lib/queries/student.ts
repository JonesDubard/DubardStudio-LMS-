/**
 * Student feed and lesson reads.
 * RLS applies the JWT tenant and the student's enrollments.
 * Do not filter student_id or tenant_id here.
 */
import type { SupabaseClient } from "@supabase/supabase-js";

type QueryError = { message: string };

const FEED_PAGE_SIZE = 20;
const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export type StudentFeedLesson = {
  kind: "lesson";
  id: string;
  eyebrow: string;
  title: string;
  meta: string;
  description: string;
  actionLabel: string;
  at: string;
};

export type StudentFeedAssignment = {
  kind: "assignment";
  id: string;
  eyebrow: string;
  title: string;
  meta: string;
  dueDate: string | null;
  actionLabel: string;
  at: string;
};

export type StudentFeedItem = StudentFeedLesson | StudentFeedAssignment;

export type StudentFeed = {
  enrolled: boolean;
  eyebrow: string;
  greeting: string;
  className: string | null;
  todayLabel: string;
  todayDate: string;
  items: StudentFeedItem[];
  /** Pass to getStudentFeed() for the next page of lessons; null on the last page. */
  nextCursor: string | null;
};

export type StudentLessonMaterial = {
  id: string;
  kind: string;
  name: string;
  sizeBytes: number | null;
  externalUrl: string | null;
  downloadable: boolean;
};

export type StudentLessonDetails = {
  id: string;
  title: string;
  description: string | null;
  publishedAt: string | null;
  className: string;
  subjectName: string;
  courseName: string | null;
  materials: StudentLessonMaterial[];
};

type EnrollmentRow = {
  class_id: string;
  academic_year_id: string;
  status: string;
};

type ClassSubjectRow = {
  id: string;
  class_id: string;
  subject_id: string;
};

type CourseRow = {
  id: string;
  class_subject_id: string;
  term_id: string;
  name: string | null;
};

type TermRow = { id: string; academic_year_id: string };
type NamedRow = { id: string; name: string };

type EnrolledCourse = {
  id: string;
  classId: string;
  className: string;
  subjectName: string;
  courseName: string | null;
};

type MaterialRow = {
  id: string;
  kind: string;
  file_id: string | null;
  external_url: string | null;
  sort_order: number;
};

type FileRow = {
  id: string;
  original_name: string;
  size_bytes: number;
  mime_type: string;
};

function unwrap<T>(
  table: string,
  result: { data: T[] | null; error: QueryError | null },
): T[] {
  if (result.error) {
    throw new Error(`${table}: ${result.error.message}`);
  }
  return result.data ?? [];
}

function unique(values: string[]): string[] {
  return [...new Set(values)];
}

function isUuid(value: string): boolean {
  return UUID_RE.test(value);
}

function greetingFor(name: string, now: Date): string {
  const hour = now.getHours();
  const hello =
    hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening";
  const first = name.trim().split(/\s+/)[0];
  return first ? `${hello}, ${first}` : hello;
}

function formatToday(now: Date): string {
  return new Intl.DateTimeFormat("en-US", {
    weekday: "long",
    month: "short",
    day: "numeric",
  }).format(now);
}

function formatDue(value: string): string {
  return new Intl.DateTimeFormat("en-US", {
    month: "short",
    day: "numeric",
    hour: "numeric",
    minute: "2-digit",
  }).format(new Date(value));
}

function isTomorrow(value: string, now: Date): boolean {
  const due = new Date(value);
  const start = new Date(now);
  start.setHours(0, 0, 0, 0);
  start.setDate(start.getDate() + 1);
  const end = new Date(start);
  end.setDate(end.getDate() + 1);
  return due >= start && due < end;
}

async function studentDisplayName(supabase: SupabaseClient): Promise<string> {
  const { data, error } = await supabase.auth.getUser();
  if (error) throw new Error(`auth: ${error.message}`);
  if (!data.user) return "";

  const result = await supabase
    .from("profiles")
    .select("full_name")
    .eq("id", data.user.id)
    .maybeSingle<{ full_name: string | null }>();
  if (result.error) throw new Error(`profiles: ${result.error.message}`);
  return result.data?.full_name ?? "";
}

/**
 * Courses for the signed-in student's active enrollments.
 * RLS already limits enrollments to that student and courses to the tenant.
 */
async function enrolledCourses(
  supabase: SupabaseClient,
): Promise<{ enrolled: boolean; courses: EnrolledCourse[] }> {
  const enrollmentResult = await supabase
    .from("enrollments")
    .select("class_id, academic_year_id, status")
    .eq("status", "active")
    .returns<EnrollmentRow[]>();
  const enrollments = unwrap("enrollments", enrollmentResult);
  if (enrollments.length === 0) return { enrolled: false, courses: [] };

  const classIds = unique(enrollments.map((row) => row.class_id));
  const classSubjectResult = await supabase
    .from("class_subjects")
    .select("id, class_id, subject_id")
    .in("class_id", classIds)
    .returns<ClassSubjectRow[]>();
  const classSubjects = unwrap("class_subjects", classSubjectResult);
  if (classSubjects.length === 0) return { enrolled: true, courses: [] };

  const courseResult = await supabase
    .from("courses")
    .select("id, class_subject_id, term_id, name")
    .in(
      "class_subject_id",
      classSubjects.map((row) => row.id),
    )
    .returns<CourseRow[]>();
  const courses = unwrap("courses", courseResult);
  if (courses.length === 0) return { enrolled: true, courses: [] };

  const termResult = await supabase
    .from("terms")
    .select("id, academic_year_id")
    .in(
      "id",
      unique(courses.map((row) => row.term_id)),
    )
    .returns<TermRow[]>();
  const terms = unwrap("terms", termResult);

  const classResult = await supabase
    .from("classes")
    .select("id, name")
    .in("id", classIds)
    .returns<NamedRow[]>();
  const classes = unwrap("classes", classResult);

  const subjectResult = await supabase
    .from("subjects")
    .select("id, name")
    .in(
      "id",
      unique(classSubjects.map((row) => row.subject_id)),
    )
    .returns<NamedRow[]>();
  const subjects = unwrap("subjects", subjectResult);

  const classSubjectById = new Map(classSubjects.map((row) => [row.id, row]));
  const termYearById = new Map(terms.map((row) => [row.id, row.academic_year_id]));
  const classNameById = new Map(classes.map((row) => [row.id, row.name]));
  const subjectNameById = new Map(subjects.map((row) => [row.id, row.name]));
  const yearsByClass = new Map<string, Set<string>>();
  for (const enrollment of enrollments) {
    const years = yearsByClass.get(enrollment.class_id) ?? new Set<string>();
    years.add(enrollment.academic_year_id);
    yearsByClass.set(enrollment.class_id, years);
  }

  const matched: EnrolledCourse[] = [];
  for (const course of courses) {
    const classSubject = classSubjectById.get(course.class_subject_id);
    const yearId = termYearById.get(course.term_id);
    if (!classSubject || !yearId) continue;
    if (!yearsByClass.get(classSubject.class_id)?.has(yearId)) continue;
    matched.push({
      id: course.id,
      classId: classSubject.class_id,
      className: classNameById.get(classSubject.class_id) ?? "Class",
      subjectName: subjectNameById.get(classSubject.subject_id) ?? "Subject",
      courseName: course.name,
    });
  }

  return { enrolled: true, courses: matched };
}

/** One answer of the student_feed() database function (0043). */
export type StudentFeedAnswer = {
  due_soon: {
    id: string;
    title: string;
    due_date: string | null;
    published_at: string | null;
    class_name: string;
    subject_name: string;
  }[];
  lessons: {
    id: string;
    title: string;
    description: string | null;
    published_at: string;
    class_name: string;
    subject_name: string;
  }[];
  paging: { page_size: number; next_cursor: string | null };
};

/** Turns the database answer into feed cards: assignments due soon first, then lessons. */
export function feedItemsFrom(
  answer: StudentFeedAnswer,
  now: Date,
): StudentFeedItem[] {
  const assignments: StudentFeedItem[] = answer.due_soon.map((row) => ({
    kind: "assignment",
    id: row.id,
    eyebrow:
      row.due_date && isTomorrow(row.due_date, now)
        ? "Assignment Due Tomorrow"
        : "Assignment",
    title: row.title,
    meta: `${row.subject_name} · ${row.due_date ? `Due ${formatDue(row.due_date)}` : "No due date"}`,
    dueDate: row.due_date,
    actionLabel: "Open Assignment",
    at: row.due_date ?? row.published_at ?? "",
  }));

  const lessons: StudentFeedItem[] = answer.lessons.map((row) => ({
    kind: "lesson",
    id: row.id,
    eyebrow: "New Lesson",
    title: `${row.subject_name} — ${row.title}`,
    meta: `${row.class_name} · ${row.subject_name}`,
    description: row.description ?? "",
    actionLabel: "Open Lesson",
    at: row.published_at,
  }));

  return [...assignments, ...lessons];
}

/**
 * The student's feed (US-061a): one page from student_feed(), which checks that the caller is an
 * active student of the school and returns only their classes. Pass the cursor from the previous
 * page's nextCursor to get older lessons; assignments due soon come on the first page only.
 */
export async function getStudentFeed(
  supabase: SupabaseClient,
  cursor: string | null = null,
  now = new Date(),
): Promise<StudentFeed> {
  const [{ enrolled, courses }, displayName, feedResult] = await Promise.all([
    enrolledCourses(supabase),
    studentDisplayName(supabase),
    supabase.rpc("student_feed", {
      p_page_size: FEED_PAGE_SIZE,
      p_cursor: cursor,
    }),
  ]);
  if (feedResult.error) {
    // A stale or edited ?cursor= in the address: show the first page instead of an error.
    if (cursor && feedResult.error.message.startsWith("invalid_cursor")) {
      return getStudentFeed(supabase, null, now);
    }
    throw new Error(`student_feed: ${feedResult.error.message}`);
  }
  const answer = feedResult.data as StudentFeedAnswer;

  return {
    enrolled,
    eyebrow: "Student Home",
    greeting: greetingFor(displayName, now),
    className: unique(courses.map((course) => course.className)).join(", ") || null,
    todayLabel: "TODAY",
    todayDate: formatToday(now),
    items: feedItemsFrom(answer, now),
    nextCursor: answer.paging.next_cursor,
  };
}

export async function getLessonDetails(
  supabase: SupabaseClient,
  lessonId: string,
): Promise<StudentLessonDetails | null> {
  if (!isUuid(lessonId)) return null;

  const lessonResult = await supabase
    .from("lessons")
    .select("id, course_id, title, description, published_at")
    .eq("id", lessonId)
    .eq("status", "published")
    .maybeSingle<{
      id: string;
      course_id: string;
      title: string;
      description: string | null;
      published_at: string | null;
    }>();
  if (lessonResult.error) {
    throw new Error(`lessons: ${lessonResult.error.message}`);
  }
  const lesson = lessonResult.data;
  if (!lesson) return null;

  const courseResult = await supabase
    .from("courses")
    .select("id, class_subject_id, name")
    .eq("id", lesson.course_id)
    .maybeSingle<{
      id: string;
      class_subject_id: string;
      name: string | null;
    }>();
  if (courseResult.error) {
    throw new Error(`courses: ${courseResult.error.message}`);
  }

  let className = "Class";
  let subjectName = "Subject";
  const courseName = courseResult.data?.name ?? null;
  if (courseResult.data) {
    const classSubjectResult = await supabase
      .from("class_subjects")
      .select("class_id, subject_id")
      .eq("id", courseResult.data.class_subject_id)
      .maybeSingle<{ class_id: string; subject_id: string }>();
    if (classSubjectResult.error) {
      throw new Error(`class_subjects: ${classSubjectResult.error.message}`);
    }
    const classSubject = classSubjectResult.data;
    if (classSubject) {
      const [classResult, subjectResult] = await Promise.all([
        supabase
          .from("classes")
          .select("name")
          .eq("id", classSubject.class_id)
          .maybeSingle<{ name: string }>(),
        supabase
          .from("subjects")
          .select("name")
          .eq("id", classSubject.subject_id)
          .maybeSingle<{ name: string }>(),
      ]);
      if (classResult.error) throw new Error(`classes: ${classResult.error.message}`);
      if (subjectResult.error) {
        throw new Error(`subjects: ${subjectResult.error.message}`);
      }
      className = classResult.data?.name ?? className;
      subjectName = subjectResult.data?.name ?? subjectName;
    }
  }

  const materialResult = await supabase
    .from("lesson_materials")
    .select("id, kind, file_id, external_url, sort_order")
    .eq("lesson_id", lesson.id)
    .order("sort_order", { ascending: true })
    .returns<MaterialRow[]>();
  const materials = unwrap("lesson_materials", materialResult);

  const fileIds = unique(
    materials.flatMap((row) => (row.file_id ? [row.file_id] : [])),
  );
  const fileById = new Map<string, FileRow>();
  if (fileIds.length > 0) {
    const fileResult = await supabase
      .from("files")
      .select("id, original_name, size_bytes, mime_type")
      .in("id", fileIds)
      .returns<FileRow[]>();
    for (const file of unwrap("files", fileResult)) {
      fileById.set(file.id, file);
    }
  }

  return {
    id: lesson.id,
    title: lesson.title,
    description: lesson.description,
    publishedAt: lesson.published_at,
    className,
    subjectName,
    courseName,
    materials: materials.map((material) => {
      const file = material.file_id ? fileById.get(material.file_id) : undefined;
      return {
        id: material.id,
        kind: material.kind,
        name: file?.original_name ?? material.external_url ?? "Material",
        sizeBytes: file ? Number(file.size_bytes) : null,
        externalUrl: material.external_url,
        downloadable: Boolean(material.file_id && file),
      };
    }),
  };
}

export type StudentGrade = {
  id: string;
  title: string;
  scoreLabel: string;
  score: number | null;
  maxScore: number | null;
  feedback: string | null;
};

export type StudentGradeGroup = {
  heading: string;
  grades: StudentGrade[];
};

function scoreLabel(score: number | string | null, max: number | string | null): string {
  const value = score === null || score === "" ? null : Number(score);
  const maximum = max === null || max === "" ? null : Number(max);
  if (value === null || !Number.isFinite(value)) return "—";
  const shown = Number.isInteger(value) ? String(value) : String(value);
  if (maximum === null || !Number.isFinite(maximum)) return shown;
  return `${shown} / ${maximum}`;
}

function scoreValue(value: number | string | null): number | null {
  if (value === null || value === "") return null;
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : null;
}

/** Active classes for the signed-in student. RLS limits enrollments to that student. */
/** One row of student_courses() (0046). */
export type StudentCourseRow = {
  course_id: string;
  course_name: string | null;
  class_id: string;
  class_name: string;
  subject_id: string;
  subject_name: string;
  term_id: string;
  term_name: string;
  term_start: string;
  year_name: string;
  lesson_count: number;
};

export type StudentClassGroup = {
  classId: string;
  className: string;
  yearName: string;
  subjects: {
    subjectId: string;
    subjectName: string;
    courses: {
      id: string;
      name: string;
      termName: string;
      lessonCount: number;
    }[];
  }[];
};

/**
 * At most this many pages of 100 courses are read for the Classes page. A student has a few classes
 * with about 10 subjects and 3 terms each, so 500 is far above any real list; it only stops a runaway loop.
 */
const MAX_COURSE_PAGES = 5;

/**
 * Sorts course rows by class, subject and term (the database pages them by id, which never changes),
 * then groups them into class -> subject -> courses.
 */
export function groupStudentCourses(rows: StudentCourseRow[]): StudentClassGroup[] {
  const sorted = [...rows].sort(
    (a, b) =>
      a.class_name.localeCompare(b.class_name) ||
      a.subject_name.localeCompare(b.subject_name) ||
      a.term_start.localeCompare(b.term_start) ||
      a.course_id.localeCompare(b.course_id),
  );
  const classes: StudentClassGroup[] = [];
  for (const row of sorted) {
    let group = classes.find((item) => item.classId === row.class_id);
    if (!group) {
      group = { classId: row.class_id, className: row.class_name, yearName: row.year_name, subjects: [] };
      classes.push(group);
    }
    let subject = group.subjects.find((item) => item.subjectId === row.subject_id);
    if (!subject) {
      subject = { subjectId: row.subject_id, subjectName: row.subject_name, courses: [] };
      group.subjects.push(subject);
    }
    subject.courses.push({
      id: row.course_id,
      name: row.course_name || `${row.subject_name} · ${row.term_name}`,
      termName: row.term_name,
      lessonCount: Number(row.lesson_count) || 0,
    });
  }
  return classes;
}

/**
 * The student's classes, their subjects and courses (US-062), from student_courses(), which
 * checks that the caller is an active student and returns only their own courses.
 * `enrolled` tells "in a class, but it has no courses yet" apart from "in no class".
 */
export async function getStudentClasses(
  supabase: SupabaseClient,
): Promise<{ enrolled: boolean; classes: StudentClassGroup[] }> {
  const rows: StudentCourseRow[] = [];
  let cursor: string | null = null;
  for (let page = 0; page < MAX_COURSE_PAGES; page += 1) {
    const result = await supabase.rpc("student_courses", {
      p_page_size: 100,
      p_cursor: cursor,
    });
    if (result.error) throw new Error(`student_courses: ${result.error.message}`);
    const answer = result.data as {
      courses: StudentCourseRow[];
      paging: { next_cursor: string | null };
    };
    rows.push(...answer.courses);
    cursor = answer.paging.next_cursor;
    if (!cursor) break;
  }
  if (rows.length > 0) return { enrolled: true, classes: groupStudentCourses(rows) };

  const enrollments = await supabase
    .from("enrollments")
    .select("id", { count: "exact", head: true })
    .eq("status", "active");
  if (enrollments.error) throw new Error(`enrollments: ${enrollments.error.message}`);
  return { enrolled: (enrollments.count ?? 0) > 0, classes: [] };
}

export type StudentCourseLessons = {
  course: {
    id: string;
    name: string;
    className: string;
    subjectName: string;
    termName: string;
  };
  lessons: {
    id: string;
    title: string;
    description: string | null;
    publishedAt: string | null;
  }[];
  nextCursor: string | null;
};

/**
 * One page of the published lessons of one of the student's courses, in the teacher's order
 * (US-062). Null when the course is not the student's or does not exist.
 */
export async function getStudentCourseLessons(
  supabase: SupabaseClient,
  courseId: string,
  cursor: string | null = null,
): Promise<StudentCourseLessons | null> {
  if (!isUuid(courseId)) return null;
  const result = await supabase.rpc("student_course_lessons", {
    p_course_id: courseId,
    p_page_size: FEED_PAGE_SIZE,
    p_cursor: cursor,
  });
  if (result.error) {
    if (result.error.message.startsWith("not_found")) return null;
    // A stale or edited ?cursor= in the address: show the first page instead of an error.
    if (cursor && result.error.message.startsWith("invalid_cursor")) {
      return getStudentCourseLessons(supabase, courseId, null);
    }
    throw new Error(`student_course_lessons: ${result.error.message}`);
  }
  const answer = result.data as {
    course: {
      course_id: string;
      course_name: string | null;
      class_name: string;
      subject_name: string;
      term_name: string;
    };
    lessons: {
      id: string;
      title: string;
      description: string | null;
      published_at: string | null;
    }[];
    paging: { next_cursor: string | null };
  };
  return {
    course: {
      id: answer.course.course_id,
      name: answer.course.course_name || `${answer.course.subject_name} · ${answer.course.term_name}`,
      className: answer.course.class_name,
      subjectName: answer.course.subject_name,
      termName: answer.course.term_name,
    },
    lessons: answer.lessons.map((lesson) => ({
      id: lesson.id,
      title: lesson.title,
      description: lesson.description,
      publishedAt: lesson.published_at,
    })),
    nextCursor: answer.paging.next_cursor,
  };
}

/** Released grades for the signed-in student, grouped by class and subject. */
export async function getStudentGradeGroups(
  supabase: SupabaseClient,
): Promise<StudentGradeGroup[]> {
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError) throw new Error(`auth: ${userError.message}`);
  if (!userData.user) return [];

  const gradeResult = await supabase
    .from("grades")
    .select("id, assessment_id, score, feedback, released_at")
    .eq("student_id", userData.user.id)
    .not("released_at", "is", null)
    .not("score", "is", null)
    .order("released_at", { ascending: false })
    .returns<
      {
        id: string;
        assessment_id: string;
        score: number | string | null;
        feedback: string | null;
      }[]
    >();
  const grades = unwrap("grades", gradeResult);
  if (grades.length === 0) return [];

  const assessmentResult = await supabase
    .from("assessments")
    .select("id, course_id, title, max_score")
    .in(
      "id",
      unique(grades.map((grade) => grade.assessment_id)),
    )
    .returns<
      { id: string; course_id: string; title: string; max_score: number | string | null }[]
    >();
  const assessments = unwrap("assessments", assessmentResult);
  const assessmentById = new Map(assessments.map((row) => [row.id, row]));
  const { courses } = await enrolledCourses(supabase);
  const courseById = new Map(courses.map((course) => [course.id, course]));

  const groups = new Map<string, StudentGrade[]>();
  for (const grade of grades) {
    const assessment = assessmentById.get(grade.assessment_id);
    const course = assessment ? courseById.get(assessment.course_id) : undefined;
    const heading = course ? `${course.className} · ${course.subjectName}` : "Class";
    const feedback = grade.feedback?.trim() ?? "";
    const item: StudentGrade = {
      id: grade.id,
      title: assessment?.title ?? "Assessment",
      scoreLabel: scoreLabel(grade.score, assessment?.max_score ?? null),
      score: scoreValue(grade.score),
      maxScore: scoreValue(assessment?.max_score ?? null),
      feedback: feedback.length > 0 ? feedback : null,
    };
    const list = groups.get(heading) ?? [];
    list.push(item);
    groups.set(heading, list);
  }

  return [...groups.entries()].map(([heading, items]) => ({ heading, grades: items }));
}
