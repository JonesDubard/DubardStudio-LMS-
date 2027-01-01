import type { SupabaseClient } from "@supabase/supabase-js";
import {
  parseStudentLessonCheck,
  type StudentLessonCheck,
} from "@/lib/lessons/student-check";

export type StudentLessonCheckLoad =
  | { ok: true; check: StudentLessonCheck }
  | { ok: false; error: string };

function isNetworkError(message: string): boolean {
  const text = message.toLowerCase();
  return (
    text.includes("fetch") ||
    text.includes("network") ||
    text.includes("failed to fetch") ||
    text.includes("offline")
  );
}

export async function getStudentLessonCheck(
  supabase: SupabaseClient,
  lessonId: string,
): Promise<StudentLessonCheckLoad> {
  const result = await supabase.rpc("get_student_lesson_check", {
    p_lesson_id: lessonId,
  });
  if (result.error) {
    return {
      ok: false,
      error: isNetworkError(result.error.message)
        ? "offline"
        : result.error.message,
    };
  }
  const parsed = parseStudentLessonCheck(result.data);
  if (!parsed) return { ok: false, error: "The Lesson Check could not be loaded." };
  return { ok: true, check: parsed };
}
