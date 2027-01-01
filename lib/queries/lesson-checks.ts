/**
 * Teacher Lesson Check reads. RLS lets the creating teacher read their check
 * and questions. Attempts stay behind teacher_lesson_check_progress().
 */
import type { SupabaseClient } from "@supabase/supabase-js";
import type { LessonCheckQuestionInput } from "@/lib/lessons/check-schema";
import {
  parseTeacherLessonCheckProgress,
  type TeacherStudentProgress,
} from "@/lib/lessons/progress";

const UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export type TeacherLessonCheck = {
  checkId: string | null;
  questions: LessonCheckQuestionInput[];
  locked: boolean;
  hasAttempts: boolean;
};

type QuestionRow = {
  id: string;
  position: number;
  prompt: string;
  question_type: string;
  options: unknown;
  correct_option_index: number | null;
  accepted_answers: string[] | null;
};

function asStringArray(value: unknown): string[] {
  if (!Array.isArray(value)) return [];
  return value.filter((item): item is string => typeof item === "string");
}

function toQuestion(row: QuestionRow): LessonCheckQuestionInput | null {
  if (row.question_type === "mcq") {
    const options = asStringArray(row.options);
    if (options.length < 2 || row.correct_option_index === null) return null;
    return {
      question_type: "mcq",
      prompt: row.prompt,
      options,
      correct_option_index: row.correct_option_index,
    };
  }
  if (row.question_type === "short_text") {
    const accepted = row.accepted_answers ?? [];
    if (accepted.length === 0) return null;
    return {
      question_type: "short_text",
      prompt: row.prompt,
      accepted_answers: accepted,
    };
  }
  return null;
}

function progressHasAttempts(payload: unknown): boolean {
  if (!payload || typeof payload !== "object") return false;
  const students = (payload as { students?: unknown }).students;
  if (!Array.isArray(students)) return false;
  return students.some((row) => {
    if (!row || typeof row !== "object") return false;
    const used = (row as { attempts_used?: unknown }).attempts_used;
    return typeof used === "number" && used > 0;
  });
}

export async function getTeacherLessonCheck(
  supabase: SupabaseClient,
  lessonId: string,
): Promise<TeacherLessonCheck> {
  const empty: TeacherLessonCheck = {
    checkId: null,
    questions: [],
    locked: false,
    hasAttempts: false,
  };
  if (!UUID_PATTERN.test(lessonId)) return empty;

  const checkResult = await supabase
    .from("lesson_checks")
    .select("id")
    .eq("lesson_id", lessonId)
    .maybeSingle<{ id: string }>();
  if (checkResult.error) {
    throw new Error(`lesson_checks: ${checkResult.error.message}`);
  }
  if (!checkResult.data) return empty;

  const questionsResult = await supabase
    .from("lesson_check_questions")
    .select(
      "id, position, prompt, question_type, options, correct_option_index, accepted_answers",
    )
    .eq("check_id", checkResult.data.id)
    .order("position", { ascending: true })
    .returns<QuestionRow[]>();
  if (questionsResult.error) {
    throw new Error(`lesson_check_questions: ${questionsResult.error.message}`);
  }

  const questions = (questionsResult.data ?? [])
    .map(toQuestion)
    .filter((row): row is LessonCheckQuestionInput => row !== null);

  const progress = await supabase.rpc("teacher_lesson_check_progress", {
    p_lesson_id: lessonId,
  });
  const hasAttempts = progress.error ? false : progressHasAttempts(progress.data);

  // A check with 0 questions is treated as no check.
  if (questions.length === 0) {
    return {
      checkId: checkResult.data.id,
      questions: [],
      locked: hasAttempts,
      hasAttempts,
    };
  }

  return {
    checkId: checkResult.data.id,
    questions,
    locked: hasAttempts,
    hasAttempts,
  };
}

/** Enrolled-student Lesson Check progress. Teachers cannot select lesson_views. */
export async function getTeacherLessonCheckProgress(
  supabase: SupabaseClient,
  lessonId: string,
): Promise<TeacherStudentProgress[]> {
  if (!UUID_PATTERN.test(lessonId)) return [];
  const { data, error } = await supabase.rpc("teacher_lesson_check_progress", {
    p_lesson_id: lessonId,
  });
  if (error) throw new Error(`teacher_lesson_check_progress: ${error.message}`);
  return parseTeacherLessonCheckProgress(data);
}
