"use server";

import { revalidatePath } from "next/cache";
import { z } from "zod";
import { readAccessTokenClaims } from "@/lib/auth/claims";
import { ensureCourseForTerm } from "@/lib/academic/courses";
import { friendlyDbError } from "@/lib/academic/errors";
import {
  courseNameSchema,
  courseSchema,
  firstZodMessage,
} from "@/lib/academic/schema";
import { createClient } from "@/lib/supabase/server";

type CreateCourseResult = { ok: true; id: string } | { ok: false; error: string };
type ActionResult = { ok: true } | { ok: false; error: string };
type DbError = { message: string; code?: string };

const idSchema = z.string().uuid();

function fail(error: string): { ok: false; error: string } {
  return { ok: false, error };
}

function revalidateCourses() {
  revalidatePath("/admin/academic/courses");
  revalidatePath("/teacher/home");
}

async function requireSchoolAdmin(): Promise<
  | { ok: true; tenantId: string; supabase: Awaited<ReturnType<typeof createClient>> }
  | { ok: false; error: string }
> {
  const supabase = await createClient();
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData.user) return fail("You need to sign in again.");

  const { data: sessionData, error: sessionError } =
    await supabase.auth.getSession();
  const accessToken = sessionData.session?.access_token;
  if (sessionError || !accessToken) return fail("You need to sign in again.");

  const claims = readAccessTokenClaims(accessToken);
  if (!claims.tenantId) return fail("This session has no school.");
  if (!claims.app_roles.includes("school_admin")) {
    return fail("Only a school admin can manage courses.");
  }
  return { ok: true, tenantId: claims.tenantId, supabase };
}

export async function createCourse(input: {
  classSubjectId: string;
  termId: string;
  name?: string;
}): Promise<CreateCourseResult> {
  const parsed = courseSchema.safeParse(input);
  if (!parsed.success) return fail(firstZodMessage(parsed.error));

  const auth = await requireSchoolAdmin();
  if (!auth.ok) return auth;
  const { supabase, tenantId } = auth;

  const [linkResult, termResult] = await Promise.all([
    supabase
      .from("class_subjects")
      .select("id, class_id, subject_id")
      .eq("id", parsed.data.classSubjectId)
      .eq("tenant_id", tenantId)
      .maybeSingle<{ id: string; class_id: string; subject_id: string }>(),
    supabase
      .from("terms")
      .select("id, name")
      .eq("id", parsed.data.termId)
      .eq("tenant_id", tenantId)
      .maybeSingle<{ id: string; name: string }>(),
  ]);
  if (linkResult.error) return fail(friendlyDbError(linkResult.error));
  if (!linkResult.data) return fail("That class and subject link was not found.");
  if (termResult.error) return fail(friendlyDbError(termResult.error));
  if (!termResult.data) return fail("That term was not found.");

  const [classResult, subjectResult] = await Promise.all([
    supabase
      .from("classes")
      .select("id, name")
      .eq("id", linkResult.data.class_id)
      .eq("tenant_id", tenantId)
      .maybeSingle<{ id: string; name: string }>(),
    supabase
      .from("subjects")
      .select("id, name")
      .eq("id", linkResult.data.subject_id)
      .eq("tenant_id", tenantId)
      .maybeSingle<{ id: string; name: string }>(),
  ]);
  if (classResult.error) return fail(friendlyDbError(classResult.error));
  if (!classResult.data) return fail("The linked class was not found.");
  if (subjectResult.error) return fail(friendlyDbError(subjectResult.error));
  if (!subjectResult.data) return fail("The linked subject was not found.");

  const existing = await supabase
    .from("courses")
    .select("id")
    .eq("class_subject_id", linkResult.data.id)
    .eq("term_id", termResult.data.id)
    .maybeSingle<{ id: string }>();
  if (existing.error) return fail(friendlyDbError(existing.error));
  if (existing.data) {
    return fail(
      "A course already exists for this class, subject, and term. Choose another term.",
    );
  }

  try {
    const id = await ensureCourseForTerm(supabase, {
      tenantId,
      classSubjectId: linkResult.data.id,
      termId: termResult.data.id,
      className: classResult.data.name,
      subjectName: subjectResult.data.name,
      termName: termResult.data.name,
      name: parsed.data.name,
    });
    revalidateCourses();
    return { ok: true, id };
  } catch (error) {
    const dbError: DbError = {
      message: error instanceof Error ? error.message : "The course was not created.",
    };
    return fail(`The course was not created. ${friendlyDbError(dbError)}`);
  }
}

export async function updateCourse(
  courseId: string,
  input: { name: string },
): Promise<ActionResult> {
  if (!idSchema.safeParse(courseId).success) {
    return fail("That course was not found.");
  }
  const parsed = courseNameSchema.safeParse(input);
  if (!parsed.success) return fail(firstZodMessage(parsed.error));

  const auth = await requireSchoolAdmin();
  if (!auth.ok) return auth;
  const { supabase, tenantId } = auth;

  const { data, error } = await supabase
    .from("courses")
    .update({ name: parsed.data.name })
    .eq("id", courseId)
    .eq("tenant_id", tenantId)
    .select("id")
    .returns<{ id: string }[]>();

  if (error) return fail(friendlyDbError(error));
  if (!data || data.length === 0) {
    return fail("That course could not be updated.");
  }

  revalidateCourses();
  return { ok: true };
}

export async function deleteCourse(courseId: string): Promise<ActionResult> {
  if (!idSchema.safeParse(courseId).success) {
    return fail("That course was not found.");
  }

  const auth = await requireSchoolAdmin();
  if (!auth.ok) return auth;
  const { supabase, tenantId } = auth;

  const [lessons, assessments] = await Promise.all([
    supabase
      .from("lessons")
      .select("id")
      .eq("course_id", courseId)
      .limit(1)
      .returns<{ id: string }[]>(),
    supabase
      .from("assessments")
      .select("id")
      .eq("course_id", courseId)
      .limit(1)
      .returns<{ id: string }[]>(),
  ]);

  if (lessons.error) return fail(friendlyDbError(lessons.error));
  if (assessments.error) return fail(friendlyDbError(assessments.error));
  if ((lessons.data?.length ?? 0) > 0 || (assessments.data?.length ?? 0) > 0) {
    return fail(
      "Cannot delete a course that has lessons or assessments. Delete or move them first.",
    );
  }

  const { data, error } = await supabase
    .from("courses")
    .delete()
    .eq("id", courseId)
    .eq("tenant_id", tenantId)
    .select("id")
    .returns<{ id: string }[]>();

  if (error) return fail(friendlyDbError(error));
  if (!data || data.length === 0) {
    return fail("That course could not be deleted.");
  }

  revalidateCourses();
  return { ok: true };
}
