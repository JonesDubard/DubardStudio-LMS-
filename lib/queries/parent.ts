/**
 * Parent reads. Children, their work and their lessons come from the 0054 database functions
 * (parent_children_list, parent_child_work, parent_child_lessons), which check that the caller is an
 * active parent of the school and that the child is theirs. Grades still read the tables, where RLS
 * limits rows to the parent's linked children. Do not filter tenant_id here.
 */
import type { SupabaseClient } from "@supabase/supabase-js";
import { getChildTermAttendance } from "@/lib/queries/attendance";
import {
  listChildLessonActivity,
  type LessonActivityItem,
} from "@/lib/lessons/views";
import {
  parseParentChildProgress,
  type ParentLessonProgress,
} from "@/lib/lessons/progress";

type QueryError = { message: string };

const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export type ParentChild = {
  id: string;
  name: string;
};

export type ParentAssignment = {
  id: string;
  title: string;
  subjectName: string;
  dueDate: string | null;
  dueLabel: string;
  status: "upcoming" | "overdue";
};

export type ParentGrade = {
  id: string;
  title: string;
  subjectName: string;
  scoreLabel: string;
  score: number | null;
  maxScore: number | null;
  feedback: string | null;
};

export type ParentAttendanceSummary = {
  termName: string;
  present: number;
  absent: number;
  late: number;
  total: number;
};

export type ParentView = {
  greeting: string;
  children: ParentChild[];
  selected: ParentChild | null;
  upcoming: ParentAssignment[];
  overdue: ParentAssignment[];
  /** Cursor for the next page of each list, or null on the last page. */
  upcomingNext: string | null;
  overdueNext: string | null;
  grades: ParentGrade[];
  attendance: ParentAttendanceSummary | null;
  lessonActivity: LessonActivityItem[];
};

type EnrollmentRow = {
  class_id: string;
  academic_year_id: string;
};

type ClassSubjectRow = { id: string; class_id: string; subject_id: string };
type CourseRow = { id: string; class_subject_id: string; term_id: string };
type TermRow = { id: string; academic_year_id: string };
type NamedRow = { id: string; name: string };

type AssessmentRow = {
  id: string;
  course_id: string;
  title: string;
  due_date: string | null;
  max_score: number | string | null;
  type?: "assignment" | "quiz" | "test" | "exam" | string;
};

type GradeRow = {
  id: string;
  assessment_id: string;
  score: number | string | null;
  feedback: string | null;
  released_at: string | null;
};

function unwrap<T>(
  table: string,
  result: { data: T[] | null; error: QueryError | null },
): T[] {
  if (result.error) throw new Error(`${table}: ${result.error.message}`);
  return result.data ?? [];
}

function unique(values: string[]): string[] {
  return [...new Set(values)];
}

function asNumber(value: number | string | null): number | null {
  if (value === null || value === "") return null;
  const number = typeof value === "number" ? value : Number(value);
  return Number.isFinite(number) ? number : null;
}

function formatScore(score: number | null, max: number | null): string {
  if (score === null) return "—";
  const shown = Number.isInteger(score) ? String(score) : String(score);
  return max === null ? shown : `${shown} / ${max}`;
}

function formatDue(value: string): string {
  return new Intl.DateTimeFormat("en-US", {
    month: "short",
    day: "numeric",
    hour: "numeric",
    minute: "2-digit",
  }).format(new Date(value));
}

function greetingFor(name: string, now: Date): string {
  const hour = now.getHours();
  const hello =
    hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening";
  const first = name.trim().split(/\s+/)[0];
  return first ? `${hello}, ${first}` : hello;
}

function pickChild(children: ParentChild[], requested: string | undefined): ParentChild | null {
  if (children.length === 0) return null;
  if (requested && UUID_RE.test(requested)) {
    const match = children.find((child) => child.id === requested);
    if (match) return match;
  }
  return children[0];
}

async function parentDisplayName(supabase: SupabaseClient): Promise<string> {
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

async function linkedChildren(supabase: SupabaseClient): Promise<ParentChild[]> {
  const { data, error } = await supabase.rpc("parent_children_list");
  if (error) throw new Error(`parent_children_list: ${error.message}`);
  return (data as { children: ParentChild[] }).children;
}

/** Linked children plus the validated selection; an unlinked `childId` falls back to the first child. */
export async function getParentChildren(
  supabase: SupabaseClient,
  childId: string | undefined,
): Promise<{ children: ParentChild[]; selected: ParentChild | null }> {
  const children = await linkedChildren(supabase);
  return { children, selected: pickChild(children, childId) };
}

/** Lesson Check progress for a linked child. Uses parent_child_progress only. */
export async function getParentChildProgress(
  supabase: SupabaseClient,
  childId: string,
): Promise<ParentLessonProgress[]> {
  const { data, error } = await supabase.rpc("parent_child_progress", {
    p_child_id: childId,
  });
  if (error) throw new Error(`parent_child_progress: ${error.message}`);
  return parseParentChildProgress(data);
}

async function subjectByCourse(
  supabase: SupabaseClient,
  studentId: string,
): Promise<Map<string, string>> {
  const enrollmentResult = await supabase
    .from("enrollments")
    .select("class_id, academic_year_id")
    .eq("student_id", studentId)
    .eq("status", "active")
    .returns<EnrollmentRow[]>();
  const enrollments = unwrap("enrollments", enrollmentResult);
  if (enrollments.length === 0) return new Map();

  const classIds = unique(enrollments.map((row) => row.class_id));
  const classSubjectResult = await supabase
    .from("class_subjects")
    .select("id, class_id, subject_id")
    .in("class_id", classIds)
    .returns<ClassSubjectRow[]>();
  const classSubjects = unwrap("class_subjects", classSubjectResult);
  if (classSubjects.length === 0) return new Map();

  const courseResult = await supabase
    .from("courses")
    .select("id, class_subject_id, term_id")
    .in(
      "class_subject_id",
      classSubjects.map((row) => row.id),
    )
    .returns<CourseRow[]>();
  const courses = unwrap("courses", courseResult);
  if (courses.length === 0) return new Map();

  const termResult = await supabase
    .from("terms")
    .select("id, academic_year_id")
    .in(
      "id",
      unique(courses.map((row) => row.term_id)),
    )
    .returns<TermRow[]>();
  const terms = unwrap("terms", termResult);

  const subjectResult = await supabase
    .from("subjects")
    .select("id, name")
    .in(
      "id",
      unique(classSubjects.map((row) => row.subject_id)),
    )
    .returns<NamedRow[]>();
  const subjects = unwrap("subjects", subjectResult);

  const yearsByClass = new Map<string, Set<string>>();
  for (const enrollment of enrollments) {
    const years = yearsByClass.get(enrollment.class_id) ?? new Set<string>();
    years.add(enrollment.academic_year_id);
    yearsByClass.set(enrollment.class_id, years);
  }

  const classSubjectById = new Map(classSubjects.map((row) => [row.id, row]));
  const termYearById = new Map(terms.map((row) => [row.id, row.academic_year_id]));
  const subjectNameById = new Map(subjects.map((row) => [row.id, row.name]));
  const subjectByCourseId = new Map<string, string>();

  for (const course of courses) {
    const classSubject = classSubjectById.get(course.class_subject_id);
    const yearId = termYearById.get(course.term_id);
    if (!classSubject || !yearId) continue;
    if (!yearsByClass.get(classSubject.class_id)?.has(yearId)) continue;
    subjectByCourseId.set(
      course.id,
      subjectNameById.get(classSubject.subject_id) ?? "Subject",
    );
  }

  return subjectByCourseId;
}

export type ParentWorkList = "upcoming" | "overdue";

type PageAnswer<T> = {
  items: T[];
  paging: { page_size: number; next_cursor: string | null };
};

type WorkRow = {
  id: string;
  title: string;
  type: string;
  due_date: string | null;
  status: ParentWorkList;
  course_id: string;
  class_name: string;
  subject_name: string;
};

export const PARENT_PAGE_SIZE = 20;

/** Calls one paged parent function; a stale or edited ?cursor= falls back to the first page. */
async function parentPage<T>(
  supabase: SupabaseClient,
  fn: "parent_child_work" | "parent_child_lessons",
  args: Record<string, unknown>,
  cursor: string | null,
): Promise<PageAnswer<T>> {
  const { data, error } = await supabase.rpc(fn, { ...args, p_cursor: cursor });
  if (error) {
    if (cursor && error.message.startsWith("invalid_cursor")) {
      return parentPage<T>(supabase, fn, args, null);
    }
    throw new Error(`${fn}: ${error.message}`);
  }
  return data as PageAnswer<T>;
}

export function parentAssignmentFrom(row: WorkRow): ParentAssignment {
  return {
    id: row.id,
    title: row.title,
    subjectName: row.subject_name,
    dueDate: row.due_date,
    dueLabel: row.due_date ? `Due ${formatDue(row.due_date)}` : "No due date",
    status: row.status,
  };
}

export async function listParentWork(
  supabase: SupabaseClient,
  childId: string,
  list: ParentWorkList,
  cursor: string | null = null,
  pageSize = PARENT_PAGE_SIZE,
): Promise<{ items: ParentAssignment[]; nextCursor: string | null }> {
  const answer = await parentPage<WorkRow>(
    supabase,
    "parent_child_work",
    { p_child_id: childId, p_list: list, p_page_size: pageSize },
    cursor,
  );
  return {
    items: answer.items.map(parentAssignmentFrom),
    nextCursor: answer.paging.next_cursor,
  };
}

async function gradesFor(supabase: SupabaseClient, studentId: string): Promise<ParentGrade[]> {
  const gradeResult = await supabase
    .from("grades")
    .select("id, assessment_id, score, feedback, released_at")
    .eq("student_id", studentId)
    .not("released_at", "is", null)
    .not("score", "is", null)
    .order("released_at", { ascending: false })
    .returns<GradeRow[]>();
  const grades = unwrap("grades", gradeResult);
  if (grades.length === 0) return [];

  const assessmentResult = await supabase
    .from("assessments")
    .select("id, course_id, title, due_date, max_score")
    .in(
      "id",
      unique(grades.map((grade) => grade.assessment_id)),
    )
    .returns<AssessmentRow[]>();
  const assessments = unwrap("assessments", assessmentResult);
  const assessmentById = new Map(assessments.map((row) => [row.id, row]));
  const subjects = await subjectByCourse(supabase, studentId);

  return grades.map((grade) => {
    const assessment = assessmentById.get(grade.assessment_id);
    const feedback = grade.feedback?.trim() ?? "";
    const score = asNumber(grade.score);
    const maxScore = asNumber(assessment?.max_score ?? null);
    return {
      id: grade.id,
      title: assessment?.title ?? "Assessment",
      subjectName: assessment
        ? (subjects.get(assessment.course_id) ?? "Subject")
        : "Subject",
      scoreLabel: formatScore(score, maxScore),
      score,
      maxScore,
      feedback: feedback.length > 0 ? feedback : null,
    };
  });
}

export type ParentLessonSummary = {
  id: string;
  title: string;
  subjectName: string;
  className: string;
  publishedAt: string | null;
};

type LessonRow = {
  id: string;
  title: string;
  published_at: string | null;
  class_name: string;
  subject_name: string;
};

export async function listParentPublishedLessons(
  supabase: SupabaseClient,
  studentId: string,
  cursor: string | null = null,
): Promise<{ lessons: ParentLessonSummary[]; nextCursor: string | null }> {
  const answer = await parentPage<LessonRow>(
    supabase,
    "parent_child_lessons",
    { p_child_id: studentId, p_page_size: PARENT_PAGE_SIZE },
    cursor,
  );
  return {
    lessons: answer.items.map((row) => ({
      id: row.id,
      title: row.title,
      subjectName: row.subject_name,
      className: row.class_name,
      publishedAt: row.published_at,
    })),
    nextCursor: answer.paging.next_cursor,
  };
}

export async function getParentView(
  supabase: SupabaseClient,
  childId: string | undefined,
  now = new Date(),
  cursors: { upcoming?: string | null; overdue?: string | null } = {},
): Promise<ParentView> {
  const [children, displayName] = await Promise.all([
    linkedChildren(supabase),
    parentDisplayName(supabase),
  ]);
  const selected = pickChild(children, childId);
  const greeting = greetingFor(displayName, now);
  if (!selected) {
    return {
      greeting,
      children,
      selected: null,
      upcoming: [],
      overdue: [],
      upcomingNext: null,
      overdueNext: null,
      grades: [],
      attendance: null,
      lessonActivity: [],
    };
  }

  const [upcoming, overdue, grades, attendance, lessonActivity] = await Promise.all([
    listParentWork(supabase, selected.id, "upcoming", cursors.upcoming ?? null),
    listParentWork(supabase, selected.id, "overdue", cursors.overdue ?? null),
    gradesFor(supabase, selected.id),
    getChildTermAttendance(supabase, selected.id),
    listChildLessonActivity(supabase, selected.id),
  ]);

  return {
    greeting,
    children,
    selected,
    upcoming: upcoming.items,
    overdue: overdue.items,
    upcomingNext: upcoming.nextCursor,
    overdueNext: overdue.nextCursor,
    grades,
    attendance,
    lessonActivity,
  };
}
