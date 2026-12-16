"use server";

import { revalidatePath } from "next/cache";
import { z } from "zod";
import { firstZodMessage, type ActionResult } from "@/lib/academic/schema";
import { readAccessTokenClaims } from "@/lib/auth/claims";
import { createClient } from "@/lib/supabase/server";

const UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const saveAttendanceSchema = z.object({
  classId: z.string().regex(UUID_PATTERN, "Choose a class."),
  date: z
    .string()
    .regex(/^\d{4}-\d{2}-\d{2}$/, "Choose a valid date."),
  records: z
    .array(
      z.object({
        studentId: z.string().regex(UUID_PATTERN, "Invalid student."),
        status: z.enum(["present", "absent", "late"]),
      }),
    )
    .min(1, "Add at least one student mark."),
});

function fail(error: string): { ok: false; error: string } {
  return { ok: false, error };
}

export async function saveAttendance(
  classId: string,
  date: string,
  records: { studentId: string; status: "present" | "absent" | "late" }[],
): Promise<ActionResult> {
  const parsed = saveAttendanceSchema.safeParse({ classId, date, records });
  if (!parsed.success) return fail(firstZodMessage(parsed.error));

  const supabase = await createClient();
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData.user) return fail("You need to sign in again.");

  const { data: sessionData, error: sessionError } =
    await supabase.auth.getSession();
  const accessToken = sessionData.session?.access_token;
  if (sessionError || !accessToken) return fail("You need to sign in again.");

  const claims = readAccessTokenClaims(accessToken);
  if (!claims.tenantId) return fail("This session has no school.");
  if (!claims.app_roles.includes("teacher")) {
    return fail("Only teachers can save attendance.");
  }

  const rows = parsed.data.records.map((record) => ({
    tenant_id: claims.tenantId,
    class_id: parsed.data.classId,
    student_id: record.studentId,
    date: parsed.data.date,
    status: record.status,
    recorded_by: userData.user.id,
  }));

  const result = await supabase.from("attendance").upsert(rows, {
    onConflict: "class_id,student_id,date",
  });
  if (result.error) {
    if (result.error.message.toLowerCase().includes("row-level security")) {
      return fail("You do not have access to save attendance for that class.");
    }
    return fail(result.error.message);
  }

  revalidatePath("/teacher/attendance");
  revalidatePath("/admin/attendance");
  revalidatePath("/admin/dashboard");
  return { ok: true };
}
