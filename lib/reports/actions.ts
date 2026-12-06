"use server";

import {
  getStudentReportData,
  listStudentsForClassTerm,
  type ReportStudent,
  type StudentReportData,
} from "@/lib/queries/reports";
import { createClient } from "@/lib/supabase/server";

export async function fetchReportStudents(
  classId: string,
  termId: string,
): Promise<{ ok: true; students: ReportStudent[] } | { ok: false; error: string }> {
  try {
    const supabase = await createClient();
    const students = await listStudentsForClassTerm(supabase, classId, termId);
    return { ok: true, students };
  } catch (cause) {
    return {
      ok: false,
      error:
        cause instanceof Error ? cause.message : "Could not load students.",
    };
  }
}

export async function fetchStudentReport(
  studentId: string,
  termId: string,
): Promise<
  { ok: true; report: StudentReportData } | { ok: false; error: string }
> {
  try {
    const supabase = await createClient();
    const report = await getStudentReportData(supabase, studentId, termId);
    if (!report) return { ok: false, error: "Report data was not found." };
    return { ok: true, report };
  } catch (cause) {
    return {
      ok: false,
      error:
        cause instanceof Error ? cause.message : "Could not load the report.",
    };
  }
}
