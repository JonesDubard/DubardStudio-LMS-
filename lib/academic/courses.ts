import type { SupabaseClient } from "@supabase/supabase-js";

type CourseInput = {
  tenantId: string;
  classSubjectId: string;
  termId: string;
  className: string;
  subjectName: string;
  termName: string;
  name?: string;
};

type CourseIdRow = { id: string };
type DbError = { message: string; code?: string };

export function defaultCourseName(
  className: string,
  subjectName: string,
  termName: string,
): string {
  return `${className} ${subjectName} (${termName})`;
}

export async function ensureCourseForTerm(
  supabase: SupabaseClient,
  input: CourseInput,
): Promise<string> {
  const existing = await supabase
    .from("courses")
    .select("id")
    .eq("class_subject_id", input.classSubjectId)
    .eq("term_id", input.termId)
    .maybeSingle<CourseIdRow>();

  if (existing.error) {
    throw new Error(`courses: ${existing.error.message}`);
  }
  if (existing.data) return existing.data.id;

  const result = await supabase
    .from("courses")
    .insert({
      tenant_id: input.tenantId,
      class_subject_id: input.classSubjectId,
      term_id: input.termId,
      name:
        input.name?.trim() ||
        defaultCourseName(input.className, input.subjectName, input.termName),
    })
    .select("id")
    .single<CourseIdRow>();

  if (!result.error && result.data) return result.data.id;

  const error = result.error as DbError | null;
  if (error?.code === "23505") {
    const raced = await supabase
      .from("courses")
      .select("id")
      .eq("class_subject_id", input.classSubjectId)
      .eq("term_id", input.termId)
      .maybeSingle<CourseIdRow>();

    if (!raced.error && raced.data) return raced.data.id;
  }

  throw new Error(
    `courses: ${error?.message ?? "The course was not created."}`,
  );
}
