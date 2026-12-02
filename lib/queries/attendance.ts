/**
 * Attendance reads. RLS scopes rows; do not filter tenant_id here.
 */
import type { SupabaseClient } from "@supabase/supabase-js";
import { getTeacherCourses } from "@/lib/queries/lessons";

type QueryError = { message: string };

export type AttendanceStatus = "present" | "absent" | "late";

export type TeacherAttendanceClass = {
  classId: string;
  className: string;
  academicYearId: string;
  academicYearName: string;
};

export type AttendanceStudent = {
  id: string;
  name: string;
};

export type AttendanceMark = {
  studentId: string;
  status: AttendanceStatus;
};

function unwrap<T>(
  table: string,
  result: { data: T[] | null; error: QueryError | null },
): T[] {
  if (result.error) throw new Error(`${table}: ${result.error.message}`);
  return result.data ?? [];
}

function isAttendanceStatus(value: string): value is AttendanceStatus {
  return value === "present" || value === "absent" || value === "late";
}

async function namesById(
  supabase: SupabaseClient,
  ids: string[],
): Promise<Map<string, string>> {
  if (ids.length === 0) return new Map();
  const result = await supabase
    .from("profiles")
    .select("id, full_name")
    .in("id", ids)
    .returns<{ id: string; full_name: string | null }[]>();
  const rows = unwrap("profiles", result);
  return new Map(rows.map((row) => [row.id, row.full_name?.trim() || "Student"]));
}

export async function getTeacherAttendanceClasses(
  supabase: SupabaseClient,
): Promise<TeacherAttendanceClass[]> {
  const courses = await getTeacherCourses(supabase);
  if (courses.length === 0) return [];

  const termIds = [...new Set(courses.map((course) => course.term_id))];
  const termResult = await supabase
    .from("terms")
    .select("id, academic_year_id")
    .in("id", termIds)
    .returns<{ id: string; academic_year_id: string }[]>();
  const terms = unwrap("terms", termResult);
  const yearByTerm = new Map(terms.map((term) => [term.id, term.academic_year_id]));

  const yearIds = [...new Set(terms.map((term) => term.academic_year_id))];
  const yearResult = await supabase
    .from("academic_years")
    .select("id, name")
    .in("id", yearIds)
    .returns<{ id: string; name: string }[]>();
  const yearNameById = new Map(
    unwrap("academic_years", yearResult).map((year) => [year.id, year.name]),
  );

  const byKey = new Map<string, TeacherAttendanceClass>();
  for (const course of courses) {
    const academicYearId = yearByTerm.get(course.term_id);
    if (!academicYearId) continue;
    const key = `${course.class_id}:${academicYearId}`;
    if (byKey.has(key)) continue;
    byKey.set(key, {
      classId: course.class_id,
      className: course.class_name,
      academicYearId,
      academicYearName: yearNameById.get(academicYearId) ?? "Academic year",
    });
  }

  return [...byKey.values()].sort((a, b) => {
    const byClass = a.className.localeCompare(b.className);
    if (byClass !== 0) return byClass;
    return a.academicYearName.localeCompare(b.academicYearName);
  });
}

export async function getClassRosterForAttendance(
  supabase: SupabaseClient,
  classId: string,
  academicYearId: string,
): Promise<AttendanceStudent[]> {
  const enrollmentResult = await supabase
    .from("enrollments")
    .select("student_id")
    .eq("class_id", classId)
    .eq("academic_year_id", academicYearId)
    .eq("status", "active")
    .returns<{ student_id: string }[]>();
  const enrollments = unwrap("enrollments", enrollmentResult);
  const studentIds = [...new Set(enrollments.map((row) => row.student_id))];
  if (studentIds.length === 0) return [];

  const names = await namesById(supabase, studentIds);
  return studentIds
    .map((id) => ({ id, name: names.get(id) ?? "Student" }))
    .sort((a, b) => a.name.localeCompare(b.name));
}

export async function getAttendanceForDate(
  supabase: SupabaseClient,
  classId: string,
  date: string,
): Promise<AttendanceMark[]> {
  const result = await supabase
    .from("attendance")
    .select("student_id, status")
    .eq("class_id", classId)
    .eq("date", date)
    .returns<{ student_id: string; status: string }[]>();
  const rows = unwrap("attendance", result);
  return rows.flatMap((row) => {
    if (!isAttendanceStatus(row.status)) return [];
    return [{ studentId: row.student_id, status: row.status }];
  });
}
