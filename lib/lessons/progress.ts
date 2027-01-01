/**
 * Lesson Check progress display and CSV export.
 * Status comes from the database (lesson_check_status). This file only labels,
 * parses RPC payloads, and builds CSV.
 */

export const LESSON_CHECK_STATUSES = [
  "not_started",
  "in_progress",
  "needs_support",
  "completed",
] as const;

export type LessonCheckStatus = (typeof LESSON_CHECK_STATUSES)[number];

export const LESSON_CHECK_CSV_COLUMNS = [
  "Class",
  "Subject",
  "Lesson",
  "Learning Objective",
  "Student Name",
  "Login ID",
  "Lesson Viewed",
  "Viewed At",
  "Check Attempts",
  "Best Score %",
  "Check Status",
  "Needs Support",
] as const;

export type ParentLessonProgress = {
  lessonId: string;
  title: string;
  learningObjective: string | null;
  keySummary: string | null;
  className: string;
  subjectName: string;
  viewed: boolean;
  viewedAt: string | null;
  hasCheck: boolean;
  attemptsUsed: number | null;
  bestScorePercent: number | null;
  status: LessonCheckStatus;
};

export type TeacherStudentProgress = {
  studentId: string;
  studentName: string;
  loginHandle: string | null;
  viewed: boolean;
  viewedAt: string | null;
  hasCheck: boolean;
  attemptsUsed: number | null;
  bestScorePercent: number | null;
  status: LessonCheckStatus;
  needsSupport: boolean;
};

export type AdminProgressRow = {
  classId: string;
  className: string;
  subjectId: string;
  subjectName: string;
  termId: string;
  termName: string;
  lessonId: string;
  lessonTitle: string;
  learningObjective: string | null;
  studentId: string;
  studentName: string;
  loginHandle: string | null;
  viewed: boolean;
  viewedAt: string | null;
  hasCheck: boolean;
  attemptsUsed: number | null;
  bestScorePercent: number | null;
  status: LessonCheckStatus;
  needsSupport: boolean;
};

export function lessonCheckStatusLabel(status: string): string {
  if (status === "not_started") return "Not started";
  if (status === "in_progress") return "In progress";
  if (status === "needs_support") return "Needs support";
  if (status === "completed") return "Completed";
  return status;
}

export function viewedLabel(viewed: boolean): string {
  return viewed ? "Yes" : "No";
}

export function attemptsLabel(attemptsUsed: number | null, hasCheck: boolean): string {
  if (!hasCheck || attemptsUsed === null) return "";
  return String(attemptsUsed);
}

export function bestScoreLabel(score: number | null): string {
  if (score === null) return "";
  return String(score);
}

function isStatus(value: unknown): value is LessonCheckStatus {
  return (
    typeof value === "string" &&
    (LESSON_CHECK_STATUSES as readonly string[]).includes(value)
  );
}

function asRecord(value: unknown): Record<string, unknown> | null {
  if (!value || typeof value !== "object") return null;
  return value as Record<string, unknown>;
}

function asString(value: unknown): string | null {
  return typeof value === "string" ? value : null;
}

function asBoolean(value: unknown): boolean {
  return value === true;
}

function asNumberOrNull(value: unknown): number | null {
  if (typeof value === "number" && Number.isFinite(value)) return value;
  return null;
}

export function parseParentChildProgress(payload: unknown): ParentLessonProgress[] {
  const root = asRecord(payload);
  const lessons = root?.lessons;
  if (!Array.isArray(lessons)) return [];
  const parsed: ParentLessonProgress[] = [];
  for (const item of lessons) {
    const row = asRecord(item);
    if (!row) continue;
    const lessonId = asString(row.lesson_id);
    const title = asString(row.title);
    const status = row.status;
    if (!lessonId || !title || !isStatus(status)) continue;
    parsed.push({
      lessonId,
      title,
      learningObjective: asString(row.learning_objective),
      keySummary: asString(row.key_summary),
      className: asString(row.class_name) ?? "",
      subjectName: asString(row.subject_name) ?? "",
      viewed: asBoolean(row.viewed),
      viewedAt: asString(row.viewed_at),
      hasCheck: asBoolean(row.has_check),
      attemptsUsed: asNumberOrNull(row.attempts_used),
      bestScorePercent: asNumberOrNull(row.best_score_percent),
      status,
    });
  }
  return parsed;
}

export function parseTeacherLessonCheckProgress(
  payload: unknown,
): TeacherStudentProgress[] {
  const root = asRecord(payload);
  const students = root?.students;
  if (!Array.isArray(students)) return [];
  const parsed: TeacherStudentProgress[] = [];
  for (const item of students) {
    const row = asRecord(item);
    if (!row) continue;
    const studentId = asString(row.student_id);
    const studentName = asString(row.student_name);
    const status = row.status;
    if (!studentId || !studentName || !isStatus(status)) continue;
    parsed.push({
      studentId,
      studentName,
      loginHandle: asString(row.login_handle),
      viewed: asBoolean(row.viewed),
      viewedAt: asString(row.viewed_at),
      hasCheck: asBoolean(row.has_check),
      attemptsUsed: asNumberOrNull(row.attempts_used),
      bestScorePercent: asNumberOrNull(row.best_score_percent),
      status,
      needsSupport: asBoolean(row.needs_support),
    });
  }
  return parsed;
}

export function parseSchoolAdminProgress(payload: unknown): AdminProgressRow[] {
  const root = asRecord(payload);
  const rows = root?.rows;
  if (!Array.isArray(rows)) return [];
  const parsed: AdminProgressRow[] = [];
  for (const item of rows) {
    const row = asRecord(item);
    if (!row) continue;
    const classId = asString(row.class_id);
    const subjectId = asString(row.subject_id);
    const termId = asString(row.term_id);
    const lessonId = asString(row.lesson_id);
    const studentId = asString(row.student_id);
    const status = row.status;
    if (!classId || !subjectId || !termId || !lessonId || !studentId || !isStatus(status)) {
      continue;
    }
    parsed.push({
      classId,
      className: asString(row.class_name) ?? "",
      subjectId,
      subjectName: asString(row.subject_name) ?? "",
      termId,
      termName: asString(row.term_name) ?? "",
      lessonId,
      lessonTitle: asString(row.lesson_title) ?? "",
      learningObjective: asString(row.learning_objective),
      studentId,
      studentName: asString(row.student_name) ?? "",
      loginHandle: asString(row.login_handle),
      viewed: asBoolean(row.viewed),
      viewedAt: asString(row.viewed_at),
      hasCheck: asBoolean(row.has_check),
      attemptsUsed: asNumberOrNull(row.attempts_used),
      bestScorePercent: asNumberOrNull(row.best_score_percent),
      status,
      needsSupport: asBoolean(row.needs_support),
    });
  }
  return parsed;
}

/** Prefix formula-leading cells, then quote commas, quotes, and newlines. */
export function escapeCsvCell(value: string): string {
  const guarded = /^[=+\-@]/.test(value) ? `'${value}` : value;
  if (/[",\n\r]/.test(guarded)) {
    return `"${guarded.replace(/"/g, '""')}"`;
  }
  return guarded;
}

export function adminProgressCsvRow(row: AdminProgressRow): string[] {
  return [
    row.className,
    row.subjectName,
    row.lessonTitle,
    row.learningObjective ?? "",
    row.studentName,
    row.loginHandle ?? "",
    viewedLabel(row.viewed),
    row.viewedAt ?? "",
    attemptsLabel(row.attemptsUsed, row.hasCheck),
    bestScoreLabel(row.bestScorePercent),
    lessonCheckStatusLabel(row.status),
    viewedLabel(row.needsSupport),
  ];
}

export function buildLessonCheckProgressCsv(rows: AdminProgressRow[]): string {
  const lines = [
    LESSON_CHECK_CSV_COLUMNS.map((column) => escapeCsvCell(column)).join(","),
    ...rows.map((row) => adminProgressCsvRow(row).map(escapeCsvCell).join(",")),
  ];
  return `${lines.join("\r\n")}\r\n`;
}
