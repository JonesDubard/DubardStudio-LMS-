/**
 * Attendance reads. RLS scopes rows; do not filter tenant_id here.
 */
import type { SupabaseClient } from "@supabase/supabase-js";
import { getClasses } from "@/lib/queries/academic";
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

export type AdminAttendanceClassOverview = {
  classId: string;
  className: string;
  marked: boolean;
  present: number;
  absent: number;
  late: number;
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

/** School-wide attendance snapshot for one date (admin RLS). */
export async function getAdminAttendanceOverview(
  supabase: SupabaseClient,
  date: string,
): Promise<AdminAttendanceClassOverview[]> {
  const classes = await getClasses(supabase);
  if (classes.length === 0) return [];

  const attendanceResult = await supabase
    .from("attendance")
    .select("class_id, status")
    .eq("date", date)
    .returns<{ class_id: string; status: string }[]>();
  const rows = unwrap("attendance", attendanceResult);

  const countsByClass = new Map<
    string,
    { present: number; absent: number; late: number; marked: boolean }
  >();
  for (const row of rows) {
    const current = countsByClass.get(row.class_id) ?? {
      present: 0,
      absent: 0,
      late: 0,
      marked: false,
    };
    current.marked = true;
    if (row.status === "present") current.present += 1;
    else if (row.status === "absent") current.absent += 1;
    else if (row.status === "late") current.late += 1;
    countsByClass.set(row.class_id, current);
  }

  return classes.map((entry) => {
    const counts = countsByClass.get(entry.id);
    return {
      classId: entry.id,
      className: entry.name,
      marked: counts?.marked ?? false,
      present: counts?.present ?? 0,
      absent: counts?.absent ?? 0,
      late: counts?.late ?? 0,
    };
  });
}

export type ChildTermAttendance = {
  termName: string;
  present: number;
  absent: number;
  late: number;
  total: number;
};

/** Current-term attendance counts for a child (parent RLS). */
export async function getChildTermAttendance(
  supabase: SupabaseClient,
  studentId: string,
): Promise<ChildTermAttendance | null> {
  const yearResult = await supabase
    .from("academic_years")
    .select("id, name, is_current")
    .order("start_date", { ascending: false })
    .returns<{ id: string; name: string; is_current: boolean }[]>();
  const years = unwrap("academic_years", yearResult);
  const currentYear = years.find((year) => year.is_current) ?? years[0] ?? null;
  if (!currentYear) return null;

  const termResult = await supabase
    .from("terms")
    .select("id, name, start_date, end_date, is_current")
    .eq("academic_year_id", currentYear.id)
    .order("start_date", { ascending: true })
    .returns<
      {
        id: string;
        name: string;
        start_date: string;
        end_date: string;
        is_current: boolean;
      }[]
    >();
  const terms = unwrap("terms", termResult);
  const currentTerm = terms.find((term) => term.is_current) ?? terms[0] ?? null;
  if (!currentTerm) return null;

  const attendanceResult = await supabase
    .from("attendance")
    .select("status")
    .eq("student_id", studentId)
    .gte("date", currentTerm.start_date)
    .lte("date", currentTerm.end_date)
    .returns<{ status: string }[]>();
  const rows = unwrap("attendance", attendanceResult);

  let present = 0;
  let absent = 0;
  let late = 0;
  for (const row of rows) {
    if (row.status === "present") present += 1;
    else if (row.status === "absent") absent += 1;
    else if (row.status === "late") late += 1;
  }

  return {
    termName: currentTerm.name,
    present,
    absent,
    late,
    total: present + absent + late,
  };
}
