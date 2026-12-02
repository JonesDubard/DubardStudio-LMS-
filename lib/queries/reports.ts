/**
 * Report card aggregates. RLS scopes all reads; do not filter tenant_id here.
 */
import type { SupabaseClient } from "@supabase/supabase-js";
import type { AssessmentType } from "@/lib/types/assessments";

type QueryError = { message: string };

const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const ASSESSMENT_TYPES: AssessmentType[] = [
  "assignment",
  "quiz",
  "test",
  "exam",
];

export type ReportGradeRow = {
  subjectName: string;
  assessmentTitle: string;
  assessmentType: AssessmentType;
  score: number | null;
  maxScore: number | null;
  scoreLabel: string;
};

export type StudentReportData = {
  studentId: string;
  studentName: string;
  className: string;
  termName: string;
  grades: ReportGradeRow[];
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

function asAssessmentType(value: string): AssessmentType {
  if (ASSESSMENT_TYPES.includes(value as AssessmentType)) {
    return value as AssessmentType;
  }
  return "assignment";
}

/** Sum scores / max scores; null percentage when there is nothing countable. */
export function computeAggregateAverage(grades: ReportGradeRow[]): {
  totalScore: number;
  totalMaxScore: number;
  aggregatePercentage: number | null;
} {
  let totalScore = 0;
  let totalMaxScore = 0;
  for (const grade of grades) {
    if (
      grade.score === null ||
      grade.maxScore === null ||
      !(grade.maxScore > 0)
    ) {
      continue;
    }
    totalScore += grade.score;
    totalMaxScore += grade.maxScore;
  }
  if (totalMaxScore <= 0) {
    return { totalScore: 0, totalMaxScore: 0, aggregatePercentage: null };
  }
  return {
    totalScore,
    totalMaxScore,
    aggregatePercentage: Math.round((totalScore / totalMaxScore) * 1000) / 10,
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

  // Admin report cards: include scored rows of every assessment type (paper exams too).
  const gradeResult = await supabase
    .from("grades")
    .select("id, assessment_id, score")
    .eq("student_id", studentId)
    .not("score", "is", null)
    .returns<{ id: string; assessment_id: string; score: number | string | null }[]>();
  const grades = unwrap("grades", gradeResult);

  let reportGrades: ReportGradeRow[] = [];
  if (grades.length > 0) {
    const assessmentResult = await supabase
      .from("assessments")
      .select("id, course_id, title, max_score, type")
      .in(
        "id",
        unique(grades.map((grade) => grade.assessment_id)),
      )
      .returns<
        {
          id: string;
          course_id: string;
          title: string;
          max_score: number | string | null;
          type: string;
        }[]
      >();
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

    reportGrades = grades
      .flatMap((grade) => {
        const assessment = assessmentById.get(grade.assessment_id);
        if (!assessment) return [];
        const course = courseById.get(assessment.course_id);
        if (!course) return [];
        const subjectId = subjectIdByLink.get(course.class_subject_id);
        const score = asNumber(grade.score);
        const maxScore = asNumber(assessment.max_score);
        return [
          {
            subjectName: subjectId
              ? (subjectNameById.get(subjectId) ?? "Subject")
              : "Subject",
            assessmentTitle: assessment.title,
            assessmentType: asAssessmentType(assessment.type),
            score,
            maxScore,
            scoreLabel: formatScore(score, maxScore),
          },
        ];
      })
      .sort(
        (a, b) =>
          a.subjectName.localeCompare(b.subjectName) ||
          a.assessmentTitle.localeCompare(b.assessmentTitle),
      );
  }

  const aggregate = computeAggregateAverage(reportGrades);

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
    grades: reportGrades,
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
