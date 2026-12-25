"use server";

import type { SupabaseClient } from "@supabase/supabase-js";
import { revalidatePath } from "next/cache";
import { z } from "zod";
import { readAccessTokenClaims } from "@/lib/auth/claims";
import { firstZodMessage, type ActionResult } from "@/lib/academic/schema";
import {
  createLessonSchema,
  lessonContentSchema,
  type CreateLessonInput,
  type LessonContentInput,
} from "@/lib/lessons/schema";
import { checkVideoLink } from "@/lib/lessons/video-link";
import {
  checkMaterialFile,
  FILE_TYPE_MESSAGE,
  materialDbMessage,
  materialKindFor,
  uploadFailureMessage,
} from "@/lib/lessons/materials";
import { getLessonById, getTeacherCourses } from "@/lib/queries/lessons";
import { createClient } from "@/lib/supabase/server";

type DbError = { message: string; code?: string };

function fail(error: string): { ok: false; error: string } {
  return { ok: false, error };
}

function dbMessage(error: DbError): string {
  const known = materialDbMessage(error);
  if (known) return known;
  if (error.code === "23503") {
    return "The lesson was not saved. Check the course and try again.";
  }
  if (error.message.toLowerCase().includes("row-level security")) {
    return "You do not have access to that record.";
  }
  return error.message;
}

const UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

async function removeStoredFiles(
  supabase: SupabaseClient,
  fileIds: string[],
): Promise<{ ok: false; error: string } | null> {
  const uniqueIds = [...new Set(fileIds.filter(Boolean))];
  if (uniqueIds.length === 0) return null;

  const files = await supabase
    .from("files")
    .select("id, storage_path")
    .in("id", uniqueIds)
    .returns<{ id: string; storage_path: string }[]>();
  if (files.error) return fail(dbMessage(files.error));

  const paths = (files.data ?? []).map((row) => row.storage_path);
  const deleted = await supabase.from("files").delete().in("id", uniqueIds);
  if (deleted.error) return fail(dbMessage(deleted.error));

  if (paths.length > 0) {
    const removed = await supabase.storage.from("tenant-files").remove(paths);
    if (removed.error) return fail(`Storage Error: ${removed.error.message}`);
  }
  return null;
}

function wroteRows(
  data: { id: string }[] | null,
  error: DbError | null,
  emptyMessage: string,
): { ok: false; error: string } | null {
  if (error) return fail(dbMessage(error));
  if (!data || data.length === 0) return fail(emptyMessage);
  return null;
}

/**
 * Inserts must include tenant_id from the access-token claim, the same read
 * as the academic actions. created_by is the signed-in profile id, which is
 * the auth user id.
 */
async function requireSession(
  supabase: SupabaseClient,
): Promise<
  { userId: string; tenantId: string; appRoles: string[]; accessToken: string } | { ok: false; error: string }
> {
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData.user) {
    return fail("You need to sign in again.");
  }

  const { data: sessionData, error: sessionError } =
    await supabase.auth.getSession();
  const accessToken = sessionData.session?.access_token;
  if (sessionError || !accessToken) {
    return fail("You need to sign in again.");
  }

  const { tenantId, app_roles: appRoles } = readAccessTokenClaims(accessToken);
  if (!tenantId) return fail("This session has no school.");
  return { userId: userData.user.id, tenantId, appRoles, accessToken };
}

function isSessionFailure(
  value:
    | { userId: string; tenantId: string; appRoles: string[]; accessToken: string }
    | { ok: false; error: string },
): value is { ok: false; error: string } {
  return "ok" in value;
}

function revalidateLessons(lessonId?: string) {
  revalidatePath("/teacher/home");
  revalidatePath("/teacher/lessons");
  revalidatePath("/teacher/library");
  revalidatePath("/teacher/lessons/new");
  if (lessonId) revalidatePath(`/teacher/lessons/${lessonId}`);
}

function blankToNull(value: string): string | null {
  return value.length > 0 ? value : null;
}

export async function createLesson(
  input: CreateLessonInput,
  publish: boolean,
): Promise<ActionResult> {
  const parsed = createLessonSchema.safeParse(input);
  if (!parsed.success) return fail(firstZodMessage(parsed.error));

  const supabase = await createClient();
  const session = await requireSession(supabase);
  if (isSessionFailure(session)) return session;

  const courses = await getTeacherCourses(supabase);
  const course = courses.find((row) => row.id === parsed.data.course_id);
  if (!course) return fail("Choose a course you are assigned to.");

  const { data, error } = await supabase
    .from("lessons")
    .insert({
      tenant_id: session.tenantId,
      course_id: parsed.data.course_id,
      title: parsed.data.title,
      description: blankToNull(parsed.data.description),
      is_reusable: parsed.data.is_reusable,
      status: publish ? "published" : "draft",
      created_by: session.userId,
    })
    .select("id")
    .returns<{ id: string }[]>();

  const rejected = wroteRows(data, error, "The lesson was not created.");
  if (rejected) return rejected;

  revalidateLessons(data?.[0]?.id);
  return { ok: true };
}

export async function updateLesson(
  lessonId: string,
  input: LessonContentInput,
  publish: boolean,
): Promise<ActionResult> {
  const parsed = lessonContentSchema.safeParse(input);
  if (!parsed.success) return fail(firstZodMessage(parsed.error));

  const supabase = await createClient();
  const session = await requireSession(supabase);
  if (isSessionFailure(session)) return session;

  const lesson = await getLessonById(supabase, lessonId);
  if (!lesson) return fail("The lesson was not found.");

  const courses = await getTeacherCourses(supabase);
  const assigned = courses.some((course) => course.id === lesson.course_id);
  if (!assigned) return fail("The lesson was not found.");

  const now = new Date().toISOString();
  const changes: {
    title: string;
    description: string | null;
    is_reusable: boolean;
    updated_at: string;
    status?: "published";
  } = {
    title: parsed.data.title,
    description: blankToNull(parsed.data.description),
    is_reusable: parsed.data.is_reusable,
    updated_at: now,
  };
  if (publish) {
    changes.status = "published";
  }

  const { data, error } = await supabase
    .from("lessons")
    .update(changes)
    .eq("id", lesson.id)
    .select("id")
    .returns<{ id: string }[]>();

  const rejected = wroteRows(data, error, "The lesson was not saved.");
  if (rejected) return rejected;

  revalidateLessons(lesson.id);
  return { ok: true };
}

const courseIdSchema = z.string().uuid("Choose a course.");

export type DuplicateLessonResult =
  | { ok: true; lessonId: string }
  | { ok: false; error: string };

/**
 * Copies a lesson the teacher can read into one of their courses as a draft.
 * Materials are copied. Assessments are not.
 */
function sanitizeCopiedFileName(name: string): string {
  const cleaned = name.replace(/[^a-zA-Z0-9._-]/g, "_").replace(/_+/g, "_");
  return cleaned.slice(0, 80) || "file";
}

export async function duplicateLesson(
  lessonId: string,
  courseId: string,
): Promise<DuplicateLessonResult> {
  const parsedCourse = courseIdSchema.safeParse(courseId);
  if (!parsedCourse.success) return fail(firstZodMessage(parsedCourse.error));

  const supabase = await createClient();
  const session = await requireSession(supabase);
  if (isSessionFailure(session)) return session;

  const lesson = await getLessonById(supabase, lessonId);
  if (!lesson) return fail("The lesson was not found.");

  const courses = await getTeacherCourses(supabase);
  const sourceOwned = courses.some((course) => course.id === lesson.course_id);
  const destination = courses.find((course) => course.id === parsedCourse.data);
  if (!sourceOwned || !destination) {
    return fail("Choose a course you are assigned to.");
  }

  const { data: created, error: createError } = await supabase
    .from("lessons")
    .insert({
      tenant_id: session.tenantId,
      course_id: destination.id,
      title: lesson.title,
      description: lesson.description,
      status: "draft",
      created_by: session.userId,
    })
    .select("id")
    .returns<{ id: string }[]>();

  const rejected = wroteRows(created, createError, "The lesson was not copied.");
  if (rejected || !created?.[0]) return rejected ?? fail("The lesson was not copied.");
  const newLessonId = created[0].id;
  const copiedFileIds: string[] = [];

  async function rollbackDuplicate(message: string): Promise<{ ok: false; error: string }> {
    await supabase.from("lesson_materials").delete().eq("lesson_id", newLessonId);
    await removeStoredFiles(supabase, copiedFileIds);
    await supabase.from("lessons").delete().eq("id", newLessonId);
    return fail(message);
  }

  const materialResult = await supabase
    .from("lesson_materials")
    .select("kind, file_id, external_url, sort_order")
    .eq("lesson_id", lesson.id)
    .returns<
      {
        kind: string;
        file_id: string | null;
        external_url: string | null;
        sort_order: number;
      }[]
    >();
  if (materialResult.error) {
    return rollbackDuplicate(materialResult.error.message);
  }

  const materials = materialResult.data ?? [];
  if (materials.length === 0) {
    revalidateLessons(newLessonId);
    revalidatePath(`/teacher/lessons/${lesson.id}/reuse`);
    return { ok: true, lessonId: newLessonId };
  }

  const fileIds = materials
    .map((material) => material.file_id)
    .filter((id): id is string => Boolean(id));
  const filesById = new Map<
    string,
    {
      id: string;
      storage_path: string;
      original_name: string;
      mime_type: string;
      size_bytes: number;
      scan_status: string;
    }
  >();

  if (fileIds.length > 0) {
    const filesResult = await supabase
      .from("files")
      .select("id, storage_path, original_name, mime_type, size_bytes, scan_status")
      .in("id", fileIds)
      .returns<
        {
          id: string;
          storage_path: string;
          original_name: string;
          mime_type: string;
          size_bytes: number;
          scan_status: string;
        }[]
      >();
    if (filesResult.error) {
      return rollbackDuplicate(dbMessage(filesResult.error));
    }
    for (const row of filesResult.data ?? []) {
      filesById.set(row.id, row);
    }
  }

  const materialRows: {
    tenant_id: string;
    lesson_id: string;
    kind: string;
    file_id: string | null;
    external_url: string | null;
    sort_order: number;
  }[] = [];

  for (const material of materials) {
    if (!material.file_id) {
      materialRows.push({
        tenant_id: session.tenantId,
        lesson_id: newLessonId,
        kind: material.kind,
        file_id: null,
        external_url: material.external_url,
        sort_order: material.sort_order,
      });
      continue;
    }

    const original = filesById.get(material.file_id);
    if (!original) {
      return rollbackDuplicate("A lesson file could not be copied.");
    }

    const newFileId = crypto.randomUUID();
    const storagePath = `${session.tenantId.toLowerCase()}/materials/${newFileId.toLowerCase()}/${sanitizeCopiedFileName(original.original_name)}`;

    const copied = await supabase.storage
      .from("tenant-files")
      .copy(original.storage_path, storagePath);
    if (copied.error) {
      return rollbackDuplicate(
        `The lesson materials were not copied: ${copied.error.message}`,
      );
    }

    const inserted = await supabase
      .from("files")
      .insert({
        id: newFileId,
        tenant_id: session.tenantId,
        storage_path: storagePath,
        original_name: original.original_name,
        mime_type: original.mime_type,
        size_bytes: original.size_bytes,
        scan_status: original.scan_status,
        uploaded_by: session.userId,
      })
      .select("id")
      .returns<{ id: string }[]>();
    if (inserted.error || !inserted.data?.[0]) {
      await supabase.storage.from("tenant-files").remove([storagePath]);
      return rollbackDuplicate(
        inserted.error
          ? dbMessage(inserted.error)
          : "The lesson materials were not copied.",
      );
    }

    copiedFileIds.push(newFileId);
    materialRows.push({
      tenant_id: session.tenantId,
      lesson_id: newLessonId,
      kind: material.kind,
      file_id: newFileId,
      external_url: null,
      sort_order: material.sort_order,
    });
  }

  const { data: copiedMaterials, error: copyError } = await supabase
    .from("lesson_materials")
    .insert(materialRows)
    .select("id")
    .returns<{ id: string }[]>();
  if (copyError || !copiedMaterials || copiedMaterials.length !== materialRows.length) {
    return rollbackDuplicate(
      copyError ? dbMessage(copyError) : "The lesson materials were not copied.",
    );
  }

  revalidateLessons(newLessonId);
  revalidatePath(`/teacher/lessons/${lesson.id}/reuse`);
  return { ok: true, lessonId: newLessonId };
}

async function assignedLesson(
  supabase: SupabaseClient,
  session: { userId: string; tenantId: string },
  lessonId: string,
) {
  const lesson = await getLessonById(supabase, lessonId);
  if (!lesson) return fail("The lesson was not found.");
  const courses = await getTeacherCourses(supabase);
  if (
    lesson.created_by !== session.userId &&
    !courses.some((course) => course.id === lesson.course_id)
  ) {
    return fail("The lesson was not found.");
  }
  return lesson;
}

type UploadedFile = { id: string; storage_path: string; mime_type: string };

/**
 * Sends the file through the upload function (files-upload, NF-03), which checks the caller's role and school,
 * the file type and the size, and puts it in the school's folder. Returns the saved file, or the message to show.
 */
async function uploadThroughHelper(
  accessToken: string,
  file: File,
): Promise<UploadedFile | { ok: false; error: string }> {
  const baseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL;
  if (!baseUrl) return fail("File upload is not set up. Ask your school administrator.");

  const headers: Record<string, string> = {
    Authorization: `Bearer ${accessToken}`,
    "x-upload-type": "materials",
    "x-file-name": encodeURIComponent(file.name),
    "content-type": file.type,
  };
  const anonKey = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
  if (anonKey) headers.apikey = anonKey;

  let response: Response;
  try {
    response = await fetch(`${baseUrl}/functions/v1/files-upload`, {
      method: "POST",
      headers,
      body: file,
    });
  } catch {
    return fail("The file was not uploaded. Check your connection and try again.");
  }

  const body: unknown = await response.json().catch(() => null);
  if (!response.ok) return fail(uploadFailureMessage(response.status, body));

  const saved = (body as { file?: Partial<UploadedFile> } | null)?.file;
  if (!saved?.id || !saved.storage_path || !saved.mime_type) {
    return fail("The file was not uploaded. Try again.");
  }
  return { id: saved.id, storage_path: saved.storage_path, mime_type: saved.mime_type };
}

/**
 * DEPRECATED: use requestUploadUrl + completeUpload signed flow
 * (lib/uploads/browser-upload.ts). Kept for reference until verified.
 * Do not call from client — file bytes must not go through Vercel.
 */
export async function addLessonFile(
  lessonId: string,
  file: File,
): Promise<ActionResult> {
  if (!(file instanceof File)) return fail("Choose a file to attach.");
  const problem = checkMaterialFile(file);
  if (problem) return fail(problem);

  const supabase = await createClient();
  const session = await requireSession(supabase);
  if (isSessionFailure(session)) return session;
  if (!session.appRoles.includes("teacher")) {
    return fail("Your signed-in session is missing the teacher role. Sign out and sign in again.");
  }
  const lesson = await assignedLesson(supabase, session, lessonId);
  if ("ok" in lesson) return lesson;

  const uploaded = await uploadThroughHelper(session.accessToken, file);
  if ("ok" in uploaded) return uploaded;

  const kind = materialKindFor(uploaded.mime_type);
  if (!kind) {
    await removeStoredFiles(supabase, [uploaded.id]);
    return fail(FILE_TYPE_MESSAGE);
  }

  const material = await supabase
    .from("lesson_materials")
    .insert({
      tenant_id: session.tenantId,
      lesson_id: lesson.id,
      kind,
      file_id: uploaded.id,
      external_url: null,
    })
    .select("id")
    .returns<{ id: string }[]>();
  const rejected = wroteRows(material.data, material.error, "The material was not added.");
  if (rejected) {
    await removeStoredFiles(supabase, [uploaded.id]);
    return rejected;
  }

  revalidateLessons(lesson.id);
  revalidatePath(`/lessons/${lesson.id}`);
  return { ok: true };
}

/** Attaches a video link (https, from YouTube, Vimeo or Google Drive). It goes last in the lesson's order. */
export async function addLessonLink(
  lessonId: string,
  url: string,
): Promise<ActionResult> {
  const checked = checkVideoLink(url);
  if (!checked.ok) return fail(checked.error);

  const supabase = await createClient();
  const session = await requireSession(supabase);
  if (isSessionFailure(session)) return session;
  const lesson = await assignedLesson(supabase, session, lessonId);
  if ("ok" in lesson) return lesson;

  const material = await supabase
    .from("lesson_materials")
    .insert({
      tenant_id: session.tenantId,
      lesson_id: lesson.id,
      kind: "external_video",
      file_id: null,
      external_url: checked.url,
    })
    .select("id")
    .returns<{ id: string }[]>();
  const rejected = wroteRows(material.data, material.error, "The link was not added.");
  if (rejected) return rejected;

  revalidateLessons(lesson.id);
  revalidatePath(`/lessons/${lesson.id}`);
  return { ok: true };
}

/** Puts a lesson's materials in a new order. materialIds must name every material of the lesson, once, in the new order. */
export async function reorderLessonMaterials(
  lessonId: string,
  materialIds: string[],
): Promise<ActionResult> {
  if (
    !UUID_PATTERN.test(lessonId) ||
    !Array.isArray(materialIds) ||
    materialIds.some((id) => typeof id !== "string" || !UUID_PATTERN.test(id))
  ) {
    return fail("The order is not valid.");
  }

  const supabase = await createClient();
  const session = await requireSession(supabase);
  if (isSessionFailure(session)) return session;
  const lesson = await assignedLesson(supabase, session, lessonId);
  if ("ok" in lesson) return lesson;

  const { error } = await supabase.rpc("reorder_lesson_materials", {
    p_lesson_id: lesson.id,
    p_ids: materialIds,
  });
  if (error) return fail(dbMessage(error));

  revalidateLessons(lesson.id);
  revalidatePath(`/lessons/${lesson.id}`);
  return { ok: true };
}

export async function deleteLessonMaterial(
  materialId: string,
): Promise<ActionResult> {
  if (!UUID_PATTERN.test(materialId)) return fail("The material was not found.");

  const supabase = await createClient();
  const session = await requireSession(supabase);
  if (isSessionFailure(session)) return session;

  const material = await supabase
    .from("lesson_materials")
    .select("id, lesson_id, file_id")
    .eq("id", materialId)
    .maybeSingle()
    .returns<{ id: string; lesson_id: string; file_id: string | null }>();
  if (material.error) return fail(dbMessage(material.error));
  if (!material.data) return fail("The material was not found.");

  const lesson = await assignedLesson(supabase, session, material.data.lesson_id);
  if ("ok" in lesson) return lesson;

  const removed = await supabase
    .from("lesson_materials")
    .delete()
    .eq("id", material.data.id);
  if (removed.error) return fail(dbMessage(removed.error));

  if (material.data.file_id) {
    const shared = await supabase
      .from("lesson_materials")
      .select("id")
      .eq("file_id", material.data.file_id)
      .limit(1)
      .returns<{ id: string }[]>();
    if (shared.error) return fail(dbMessage(shared.error));
    if ((shared.data ?? []).length === 0) {
      const fileError = await removeStoredFiles(supabase, [material.data.file_id]);
      if (fileError) return fileError;
    }
  }

  revalidateLessons(lesson.id);
  revalidatePath(`/lessons/${lesson.id}`);
  return { ok: true };
}

export async function deleteLesson(lessonId: string): Promise<ActionResult> {
  if (!UUID_PATTERN.test(lessonId)) return fail("The lesson was not found.");

  const supabase = await createClient();
  const session = await requireSession(supabase);
  if (isSessionFailure(session)) return session;

  const lesson = await assignedLesson(supabase, session, lessonId);
  if ("ok" in lesson) return lesson;
  if (lesson.created_by !== session.userId) {
    return fail("You can only delete lessons you created.");
  }

  const materials = await supabase
    .from("lesson_materials")
    .select("id, file_id")
    .eq("lesson_id", lesson.id)
    .returns<{ id: string; file_id: string | null }[]>();
  if (materials.error) return fail(dbMessage(materials.error));

  const materialIds = (materials.data ?? []).map((row) => row.id);
  const fileIds = (materials.data ?? [])
    .map((row) => row.file_id)
    .filter((id): id is string => Boolean(id));

  if (materialIds.length > 0) {
    const removedMaterials = await supabase
      .from("lesson_materials")
      .delete()
      .in("id", materialIds);
    if (removedMaterials.error) return fail(dbMessage(removedMaterials.error));
  }

  const fileError = await removeStoredFiles(supabase, fileIds);
  if (fileError) return fileError;

  const removedLesson = await supabase.from("lessons").delete().eq("id", lesson.id);
  if (removedLesson.error) {
    if (removedLesson.error.code === "23503") {
      return fail(
        "This lesson still has linked assignments or other records. Remove those first.",
      );
    }
    return fail(dbMessage(removedLesson.error));
  }

  revalidateLessons();
  revalidatePath(`/lessons/${lesson.id}`);
  return { ok: true };
}