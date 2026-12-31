"use server";

import type { SupabaseClient } from "@supabase/supabase-js";
import { revalidatePath } from "next/cache";
import { readAccessTokenClaims } from "@/lib/auth/claims";
import { firstZodMessage, type ActionResult } from "@/lib/academic/schema";
import { LESSON_CHECK_LOCKED } from "@/lib/lessons/check-copy";
import {
  saveLessonCheckSchema,
  type LessonCheckQuestionInput,
  type SaveLessonCheckInput,
} from "@/lib/lessons/check-schema";
import { getLessonById, getTeacherCourses } from "@/lib/queries/lessons";
import { getTeacherLessonCheck } from "@/lib/queries/lesson-checks";
import { createClient } from "@/lib/supabase/server";

type DbError = { message: string; code?: string };

const UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function fail(error: string): { ok: false; error: string } {
  return { ok: false, error };
}

function dbMessage(error: DbError): string {
  const text = error.message.toLowerCase();
  if (text.includes("lesson_check_locked")) return LESSON_CHECK_LOCKED;
  if (text.includes("lesson_check_max_questions")) {
    return "A Lesson Check needs 1 to 5 questions.";
  }
  if (text.includes("row-level security")) {
    return "You do not have access to that record.";
  }
  return error.message;
}

async function requireTeacher(
  supabase: SupabaseClient,
): Promise<
  { userId: string; tenantId: string } | { ok: false; error: string }
> {
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData.user) return fail("You need to sign in again.");

  const { data: sessionData, error: sessionError } =
    await supabase.auth.getSession();
  const accessToken = sessionData.session?.access_token;
  if (sessionError || !accessToken) return fail("You need to sign in again.");

  const { tenantId, app_roles: appRoles } = readAccessTokenClaims(accessToken);
  if (!tenantId) return fail("This session has no school.");
  if (!appRoles.includes("teacher")) {
    return fail("Only a teacher can edit a Lesson Check.");
  }
  return { userId: userData.user.id, tenantId };
}

function isFailure(
  value: { userId: string; tenantId: string } | { ok: false; error: string },
): value is { ok: false; error: string } {
  return "ok" in value;
}

async function ownedLesson(
  supabase: SupabaseClient,
  session: { userId: string },
  lessonId: string,
) {
  if (!UUID_PATTERN.test(lessonId)) return fail("The lesson was not found.");
  const lesson = await getLessonById(supabase, lessonId);
  if (!lesson) return fail("The lesson was not found.");
  const courses = await getTeacherCourses(supabase);
  if (!courses.some((course) => course.id === lesson.course_id)) {
    return fail("The lesson was not found.");
  }
  if (lesson.created_by !== session.userId) {
    return fail("Only the teacher who created this lesson can edit its Lesson Check.");
  }
  return lesson;
}

function revalidateLesson(lessonId: string) {
  revalidatePath("/teacher/lessons");
  revalidatePath(`/teacher/lessons/${lessonId}`);
  revalidatePath(`/lessons/${lessonId}`);
}

function questionRow(
  tenantId: string,
  checkId: string,
  position: number,
  question: LessonCheckQuestionInput,
) {
  if (question.question_type === "mcq") {
    return {
      tenant_id: tenantId,
      check_id: checkId,
      position,
      prompt: question.prompt,
      question_type: "mcq" as const,
      options: question.options,
      correct_option_index: question.correct_option_index,
      accepted_answers: null,
    };
  }
  return {
    tenant_id: tenantId,
    check_id: checkId,
    position,
    prompt: question.prompt,
    question_type: "short_text" as const,
    options: null,
    correct_option_index: null,
    accepted_answers: question.accepted_answers,
  };
}

export async function saveLessonCheck(
  input: SaveLessonCheckInput,
): Promise<ActionResult> {
  const parsed = saveLessonCheckSchema.safeParse(input);
  if (!parsed.success) return fail(firstZodMessage(parsed.error));

  const supabase = await createClient();
  const session = await requireTeacher(supabase);
  if (isFailure(session)) return session;

  const lesson = await ownedLesson(supabase, session, parsed.data.lessonId);
  if ("ok" in lesson) return lesson;

  const existing = await getTeacherLessonCheck(supabase, lesson.id);
  if (existing.locked) return fail(LESSON_CHECK_LOCKED);

  let checkId = existing.checkId;
  if (!checkId) {
    const created = await supabase
      .from("lesson_checks")
      .insert({
        tenant_id: session.tenantId,
        lesson_id: lesson.id,
        created_by: session.userId,
      })
      .select("id")
      .returns<{ id: string }[]>();
    if (created.error) return fail(dbMessage(created.error));
    checkId = created.data?.[0]?.id ?? null;
    if (!checkId) return fail("The Lesson Check was not saved.");
  }

  const removed = await supabase
    .from("lesson_check_questions")
    .delete()
    .eq("check_id", checkId);
  if (removed.error) return fail(dbMessage(removed.error));

  const inserted = await supabase.from("lesson_check_questions").insert(
    parsed.data.questions.map((question, index) =>
      questionRow(session.tenantId, checkId, index + 1, question),
    ),
  );
  if (inserted.error) return fail(dbMessage(inserted.error));

  revalidateLesson(lesson.id);
  return { ok: true };
}

export async function deleteLessonCheck(lessonId: string): Promise<ActionResult> {
  const supabase = await createClient();
  const session = await requireTeacher(supabase);
  if (isFailure(session)) return session;

  const lesson = await ownedLesson(supabase, session, lessonId);
  if ("ok" in lesson) return lesson;

  const existing = await getTeacherLessonCheck(supabase, lesson.id);
  if (!existing.checkId) return { ok: true };

  const removed = await supabase
    .from("lesson_checks")
    .delete()
    .eq("id", existing.checkId)
    .select("id")
    .returns<{ id: string }[]>();
  if (removed.error) return fail(dbMessage(removed.error));
  if (!removed.data || removed.data.length === 0) {
    return fail("The Lesson Check was not deleted.");
  }

  revalidateLesson(lesson.id);
  return { ok: true };
}
