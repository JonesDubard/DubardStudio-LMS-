/**
 * Report card aggregates. RLS scopes all reads; do not filter tenant_id here.
 */
import type { SupabaseClient } from "@supabase/supabase-js";

type QueryError = { message: string };

const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export type ReportLetterGrade = "A" | "B" | "C" | "D" | "F";

export type ReportSubjectRow = {
  subject: string;
  percentage: number;
  letterGrade: ReportLetterGrade;
};

export type StudentReportData = {
  studentId: string;
  studentName: string;
  className: string;
  termName: string;
  subjects: ReportSubjectRow[];
  totalScore: number;
  totalMaxScore: number;
  aggregatePercentage: number | null;
  attendancePercentage: number;
  attendancePresent: number;
  attendanceLate: number;
  attendanceAbsent: number;
  attendanceTotal: number;
};

export type ReportStudent = {
  id: string;
  name: string;
};

export type ReportTermOption = {
  id: string;
  name: string;
  academicYearName: string;
  isCurrent: boolean;
  startDate: string;
  endDate: string;
};

export type StudentReportTerms = {
  terms: ReportTermOption[];
  selectedTerm: ReportTermOption | null;
};

type ScorePair = { score: number; maxScore: number };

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

/** Letter grades: >90 A, >80 B, >70 C, >60 D, else F. */
export function letterGradeFromPercentage(pct: number): ReportLetterGrade {
  if (pct > 90) return "A";
  if (pct > 80) return "B";
  if (pct > 70) return "C";
  if (pct > 60) return "D";
  return "F";
}

function percentageFromTotals(totalScore: number, totalMaxScore: number): number | null {
  if (totalMaxScore <= 0) return null;
  return Math.round((totalScore / totalMaxScore) * 1000) / 10;
}

function groupSubjectsByName(
  rows: { subjectName: string; score: number; maxScore: number }[],
): ReportSubjectRow[] {
  const bySubject = new Map<string, { score: number; maxScore: number }>();
  for (const row of rows) {
    if (!(row.maxScore > 0)) continue;
    const current = bySubject.get(row.subjectName) ?? { score: 0, maxScore: 0 };
    current.score += row.score;
    current.maxScore += row.maxScore;
    bySubject.set(row.subjectName, current);
  }

  return [...bySubject.entries()]
    .flatMap(([subject, totals]) => {
      const percentage = percentageFromTotals(totals.score, totals.maxScore);
      if (percentage === null) return [];
      return [
        {
          subject,
          percentage,
          letterGrade: letterGradeFromPercentage(percentage),
        },
      ];
    })
    .sort((a, b) => a.subject.localeCompare(b.subject));
}

export function computeAggregateAverage(pairs: ScorePair[]): {
  totalScore: number;
  totalMaxScore: number;
  aggregatePercentage: number | null;
} {
  let totalScore = 0;
  let totalMaxScore = 0;
  for (const pair of pairs) {
    if (!(pair.maxScore > 0)) continue;
    totalScore += pair.score;
    totalMaxScore += pair.maxScore;
  }
  return {
    totalScore,
    totalMaxScore,
    aggregatePercentage: percentageFromTotals(totalScore, totalMaxScore),
  };
}

export async function listStudentsForClassTerm(
  supabase: SupabaseClient,
  classId: string,
  termId: string,
): Promise<ReportStudent[]> {
  if (!UUID_RE.test(classId) || !UUID_RE.test(termId)) return [];

  const termResult = await supabase
    .from("terms")
    .select("id, academic_year_id")
    .eq("id", termId)
    .maybeSingle<{ id: string; academic_year_id: string }>();
  if (termResult.error) throw new Error(`terms: ${termResult.error.message}`);
  if (!termResult.data) return [];

  const enrollmentResult = await supabase
    .from("enrollments")
    .select("student_id")
    .eq("class_id", classId)
    .eq("academic_year_id", termResult.data.academic_year_id)
    .eq("status", "active")
    .returns<{ student_id: string }[]>();
  const enrollments = unwrap("enrollments", enrollmentResult);
  const studentIds = unique(enrollments.map((row) => row.student_id));
  if (studentIds.length === 0) return [];

  const profileResult = await supabase
    .from("profiles")
    .select("id, full_name")
    .in("id", studentIds)
    .returns<{ id: string; full_name: string | null }[]>();
  const profiles = unwrap("profiles", profileResult);
  return profiles
    .map((row) => ({
      id: row.id,
      name: row.full_name?.trim() || "Student",
    }))
    .sort((a, b) => a.name.localeCompare(b.name));
}

export async function getStudentReportData(
  supabase: SupabaseClient,
  studentId: string,
  termId: string,
): Promise<StudentReportData | null> {
  if (!UUID_RE.test(studentId) || !UUID_RE.test(termId)) return null;

  const termResult = await supabase
    .from("terms")
    .select("id, name, start_date, end_date, academic_year_id")
    .eq("id", termId)
    .maybeSingle<{
      id: string;
      name: string;
      start_date: string;
      end_date: string;
      academic_year_id: string;
    }>();
  if (termResult.error) throw new Error(`terms: ${termResult.error.message}`);
  const term = termResult.data;
  if (!term) return null;

  const profileResult = await supabase
    .from("profiles")
    .select("id, full_name")
    .eq("id", studentId)
    .maybeSingle<{ id: string; full_name: string | null }>();
  if (profileResult.error) throw new Error(`profiles: ${profileResult.error.message}`);
  if (!profileResult.data) return null;

  const enrollmentResult = await supabase
    .from("enrollments")
    .select("class_id")
    .eq("student_id", studentId)
    .eq("academic_year_id", term.academic_year_id)
    .eq("status", "active")
    .returns<{ class_id: string }[]>();
  const enrollments = unwrap("enrollments", enrollmentResult);
  const classIds = unique(enrollments.map((row) => row.class_id));

  let className = "Class";
  if (classIds.length > 0) {
    const classResult = await supabase
      .from("classes")
      .select("id, name")
      .in("id", classIds)
      .returns<{ id: string; name: string }[]>();
    const classes = unwrap("classes", classResult).sort((a, b) =>
      a.name.localeCompare(b.name),
    );
    className = classes[0]?.name ?? "Class";
  }

  const gradeResult = await supabase
    .from("grades")
    .select("id, assessment_id, score")
    .eq("student_id", studentId)
    .not("score", "is", null)
    .not("released_at", "is", null)
    .returns<{ id: string; assessment_id: string; score: number | string | null }[]>();
  const grades = unwrap("grades", gradeResult);

  const scoredRows: { subjectName: string; score: number; maxScore: number }[] = [];
  if (grades.length > 0) {
    const assessmentResult = await supabase
      .from("assessments")
      .select("id, course_id, max_score")
      .in(
        "id",
        unique(grades.map((grade) => grade.assessment_id)),
      )
      .returns<{ id: string; course_id: string; max_score: number | string | null }[]>();
    const assessments = unwrap("assessments", assessmentResult);
    const assessmentById = new Map(assessments.map((row) => [row.id, row]));
    const courseIds = unique(assessments.map((row) => row.course_id));

    const courseResult = await supabase
      .from("courses")
      .select("id, class_subject_id, term_id")
      .in("id", courseIds)
      .eq("term_id", termId)
      .returns<{ id: string; class_subject_id: string; term_id: string }[]>();
    const courses = unwrap("courses", courseResult);
    const courseById = new Map(courses.map((row) => [row.id, row]));

    const linkIds = unique(courses.map((row) => row.class_subject_id));
    const linkResult =
      linkIds.length === 0
        ? { data: [] as { id: string; subject_id: string }[], error: null }
        : await supabase
            .from("class_subjects")
            .select("id, subject_id")
            .in("id", linkIds)
            .returns<{ id: string; subject_id: string }[]>();
    const links = unwrap("class_subjects", linkResult);
    const subjectIdByLink = new Map(links.map((row) => [row.id, row.subject_id]));

    const subjectIds = unique(links.map((row) => row.subject_id));
    const subjectResult =
      subjectIds.length === 0
        ? { data: [] as { id: string; name: string }[], error: null }
        : await supabase
            .from("subjects")
            .select("id, name")
            .in("id", subjectIds)
            .returns<{ id: string; name: string }[]>();
    const subjectNameById = new Map(
      unwrap("subjects", subjectResult).map((row) => [row.id, row.name]),
    );

    for (const grade of grades) {
      const assessment = assessmentById.get(grade.assessment_id);
      if (!assessment) continue;
      const course = courseById.get(assessment.course_id);
      if (!course) continue;
      const score = asNumber(grade.score);
      const maxScore = asNumber(assessment.max_score);
      if (score === null || maxScore === null || !(maxScore > 0)) continue;
      const subjectId = subjectIdByLink.get(course.class_subject_id);
      scoredRows.push({
        subjectName: subjectId
          ? (subjectNameById.get(subjectId) ?? "Subject")
          : "Subject",
        score,
        maxScore,
      });
    }
  }

  const subjects = groupSubjectsByName(scoredRows);
  const aggregate = computeAggregateAverage(scoredRows);

  const attendanceResult = await supabase
    .from("attendance")
    .select("status")
    .eq("student_id", studentId)
    .gte("date", term.start_date)
    .lte("date", term.end_date)
    .returns<{ status: string }[]>();
  const attendanceRows = unwrap("attendance", attendanceResult);
  let present = 0;
  let late = 0;
  let absent = 0;
  for (const row of attendanceRows) {
    if (row.status === "present") present += 1;
    else if (row.status === "late") late += 1;
    else if (row.status === "absent") absent += 1;
  }
  const total = present + late + absent;
  const attendancePercentage =
    total === 0 ? 0 : Math.round(((present + late) / total) * 1000) / 10;

  return {
    studentId,
    studentName: profileResult.data.full_name?.trim() || "Student",
    className,
    termName: term.name,
    subjects,
    totalScore: aggregate.totalScore,
    totalMaxScore: aggregate.totalMaxScore,
    aggregatePercentage: aggregate.aggregatePercentage,
    attendancePercentage,
    attendancePresent: present,
    attendanceLate: late,
    attendanceAbsent: absent,
    attendanceTotal: total,
  };
}

/**
 * Resolves available report-card terms for a student (current term plus any
 * terms with released scored grades) using the caller's session-scoped client.
 */
export async function listStudentReportTerms(
  supabase: SupabaseClient,
  studentId: string,
  requestedTermId?: string,
): Promise<StudentReportTerms> {
  if (!UUID_RE.test(studentId)) return { terms: [], selectedTerm: null };

  const [yearsResult, termsResult, gradesResult] = await Promise.all([
    supabase
      .from("academic_years")
      .select("id, name, is_current")
      .returns<{ id: string; name: string; is_current: boolean }[]>(),
    supabase
      .from("terms")
      .select("id, name, academic_year_id, start_date, end_date, is_current")
      .returns<
        {
          id: string;
          name: string;
          academic_year_id: string;
          start_date: string;
          end_date: string;
          is_current: boolean;
        }[]
      >(),
    supabase
      .from("grades")
      .select("assessment_id")
      .eq("student_id", studentId)
      .not("score", "is", null)
      .not("released_at", "is", null)
      .returns<{ assessment_id: string }[]>(),
  ]);

  const years = unwrap("academic_years", yearsResult);
  const allTerms = unwrap("terms", termsResult);
  const grades = unwrap("grades", gradesResult);

  const yearById = new Map(years.map((year) => [year.id, year]));
  const currentYear = years.find((year) => year.is_current) ?? null;
  const currentTerm =
    (currentYear
      ? allTerms.find(
          (term) => term.academic_year_id === currentYear.id && term.is_current,
        )
      : null) ??
    allTerms.find((term) => term.is_current) ??
    null;

  const gradedTermIds = new Set<string>();
  if (grades.length > 0) {
    const assessmentIds = unique(grades.map((grade) => grade.assessment_id));
    const assessmentResult = await supabase
      .from("assessments")
      .select("course_id")
      .in("id", assessmentIds)
      .returns<{ course_id: string }[]>();
    const courseIds = unique(
      unwrap("assessments", assessmentResult).map((row) => row.course_id),
    );
    if (courseIds.length > 0) {
      const courseResult = await supabase
        .from("courses")
        .select("term_id")
        .in("id", courseIds)
        .returns<{ term_id: string }[]>();
      for (const row of unwrap("courses", courseResult)) {
        gradedTermIds.add(row.term_id);
      }
    }
  }

  const options: ReportTermOption[] = allTerms
    .filter((term) => term.id === currentTerm?.id || gradedTermIds.has(term.id))
    .map((term) => ({
      id: term.id,
      name: term.name,
      academicYearName: yearById.get(term.academic_year_id)?.name ?? "",
      isCurrent: term.id === currentTerm?.id,
      startDate: term.start_date,
      endDate: term.end_date,
    }))
    .sort((a, b) => {
      if (a.isCurrent !== b.isCurrent) return a.isCurrent ? -1 : 1;
      const endCmp = b.endDate.localeCompare(a.endDate);
      if (endCmp !== 0) return endCmp;
      const startCmp = b.startDate.localeCompare(a.startDate);
      if (startCmp !== 0) return startCmp;
      return a.name.localeCompare(b.name);
    });

  const requested =
    requestedTermId && UUID_RE.test(requestedTermId)
      ? options.find((term) => term.id === requestedTermId) ?? null
      : null;

  const selectedTerm =
    requested ??
    (currentTerm
      ? options.find((term) => term.id === currentTerm.id) ?? null
      : null) ??
    options[0] ??
    null;

  return { terms: options, selectedTerm };
}
