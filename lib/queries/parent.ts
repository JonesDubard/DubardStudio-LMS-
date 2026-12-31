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
  className: string;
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
  upcomingNext: string | null;
  overdueNext: string | null;
  grades: ParentGrade[];
  gradesNext: string | null;
  attendance: ParentAttendanceSummary | null;
  lessonActivity: LessonActivityItem[];
};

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
  fn: "parent_child_work" | "parent_child_lessons" | "parent_child_grades",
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

type GradeRow = {
  id: string;
  assessment_id: string;
  title: string;
  type: string;
  score: number | string | null;
  max_score: number | string | null;
  feedback: string | null;
  released_at: string;
  course_id: string;
  class_name: string;
  subject_name: string;
};

export function parentGradeFrom(row: GradeRow): ParentGrade {
  const score = asNumber(row.score);
  const maxScore = asNumber(row.max_score);
  const feedback = row.feedback?.trim() ?? "";
  return {
    id: row.id,
    title: row.title,
    subjectName: row.subject_name,
    className: row.class_name,
    scoreLabel: formatScore(score, maxScore),
    score,
    maxScore,
    feedback: feedback.length > 0 ? feedback : null,
  };
}

/** Released grades and feedback of one child, newest first, a page at a time (0055). */
export async function listParentGrades(
  supabase: SupabaseClient,
  childId: string,
  cursor: string | null = null,
  pageSize = PARENT_PAGE_SIZE,
): Promise<{ items: ParentGrade[]; nextCursor: string | null }> {
  const answer = await parentPage<GradeRow>(
    supabase,
    "parent_child_grades",
    { p_child_id: childId, p_page_size: pageSize },
    cursor,
  );
  return {
    items: answer.items.map(parentGradeFrom),
    nextCursor: answer.paging.next_cursor,
  };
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
  cursors: { upcoming?: string | null; overdue?: string | null; grades?: string | null } = {},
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
      gradesNext: null,
      attendance: null,
      lessonActivity: [],
    };
  }

  const [upcoming, overdue, grades, attendance, lessonActivity] = await Promise.all([
    listParentWork(supabase, selected.id, "upcoming", cursors.upcoming ?? null),
    listParentWork(supabase, selected.id, "overdue", cursors.overdue ?? null),
    listParentGrades(supabase, selected.id, cursors.grades ?? null),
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
    grades: grades.items,
    gradesNext: grades.nextCursor,
    attendance,
    lessonActivity,
  };
}
