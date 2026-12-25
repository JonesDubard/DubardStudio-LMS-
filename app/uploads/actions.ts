"use server";

/**
 * Signed-URL upload flow (Tier 6 Option B).
 * Server Actions carry metadata only — never file bytes.
 * Browser uploads bytes via uploadToSignedUrl directly to Storage.
 */

import { revalidatePath } from "next/cache";
import { readAccessTokenClaims } from "@/lib/auth/claims";
import { resizeLogoToWebp } from "@/lib/branding/resize-logo";
import {
  MATERIAL_FILE_LIMIT,
  MATERIAL_FILE_TYPES,
  materialKindFor,
  FILE_TYPE_MESSAGE,
} from "@/lib/lessons/materials";
import { getLessonById, getTeacherCourses } from "@/lib/queries/lessons";
import { createAdminClient } from "@/lib/supabase/admin";
import { createClient } from "@/lib/supabase/server";
import {
  extensionForMime,
  LOGO_FILE_TYPES,
  PUBLIC_BRANDING_BUCKET,
  safeFileName,
  SUBMISSION_FILE_TYPES,
  TENANT_FILES_BUCKET,
  UPLOAD_SIZE_LIMIT,
} from "@/lib/uploads/constants";
import type {
  CompleteUploadInput,
  CompleteUploadSuccess,
  RequestUploadUrlInput,
  RequestUploadUrlSuccess,
  UploadActionFailure,
  UploadContext,
} from "@/lib/uploads/types";

type ActionResult<T> = T | UploadActionFailure;

type SessionOk = {
  ok: true;
  userId: string;
  tenantId: string;
  roles: string[];
  supabase: Awaited<ReturnType<typeof createClient>>;
};

function fail(error: string): UploadActionFailure {
  return { ok: false, error };
}

function logMetadataOnly(action: string, keys: string[]) {
  console.info(`[upload:${action}] metadata-only payload keys=${keys.join(",")}`);
}

async function requireSession(): Promise<SessionOk | UploadActionFailure> {
  const supabase = await createClient();
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData.user) return fail("You need to sign in again.");

  const { data: sessionData, error: sessionError } =
    await supabase.auth.getSession();
  const accessToken = sessionData.session?.access_token;
  if (sessionError || !accessToken) return fail("You need to sign in again.");

  const claims = readAccessTokenClaims(accessToken);
  if (!claims.tenantId) return fail("This session has no school.");
  return {
    ok: true,
    userId: userData.user.id,
    tenantId: claims.tenantId,
    roles: claims.app_roles,
    supabase,
  };
}

async function assertLessonMaterialAccess(
  session: SessionOk,
  lessonId: string,
): Promise<UploadActionFailure | null> {
  if (
    !session.roles.includes("teacher") &&
    !session.roles.includes("school_admin")
  ) {
    return fail("Only a teacher can upload lesson materials.");
  }
  const lesson = await getLessonById(session.supabase, lessonId);
  if (!lesson) return fail("That lesson is not available.");
  if (session.roles.includes("school_admin")) return null;
  const courses = await getTeacherCourses(session.supabase);
  if (!courses.some((row) => row.id === lesson.course_id)) {
    return fail("That lesson is not available.");
  }
  return null;
}

function validateRequest(
  input: RequestUploadUrlInput,
): UploadActionFailure | { mimeType: string; sizeBytes: number; fileName: string } {
  const fileName = input.fileName?.trim() ?? "";
  const mimeType = input.mimeType?.trim() ?? "";
  const sizeBytes = input.sizeBytes;
  if (!fileName) return fail("Choose a file to attach.");
  if (!Number.isFinite(sizeBytes) || sizeBytes <= 0) {
    return fail("Choose a file to attach.");
  }
  if (sizeBytes > UPLOAD_SIZE_LIMIT) {
    return fail("That file is larger than 10 MB.");
  }

  if (input.context.kind === "lesson-material") {
    if (sizeBytes > MATERIAL_FILE_LIMIT) return fail("That file is larger than 10 MB.");
    if (!MATERIAL_FILE_TYPES.has(mimeType)) return fail(FILE_TYPE_MESSAGE);
  } else if (input.context.kind === "submission") {
    if (!SUBMISSION_FILE_TYPES.has(mimeType)) {
      return fail("Use a PDF, Word document, or JPEG, PNG, or WebP image.");
    }
  } else if (input.context.kind === "school-logo") {
    if (!LOGO_FILE_TYPES.has(mimeType)) {
      return fail("Use a JPEG, PNG, or WebP image.");
    }
  }

  return { mimeType, sizeBytes, fileName: fileName.slice(0, 200) };
}

function buildPaths(
  tenantId: string,
  userId: string,
  context: UploadContext,
  fileName: string,
  mimeType: string,
): { bucket: string; storagePath: string; fileId: string } {
  if (context.kind === "lesson-material") {
    const fileId = crypto.randomUUID();
    return {
      bucket: TENANT_FILES_BUCKET,
      fileId,
      storagePath: `${tenantId}/materials/${fileId}/${safeFileName(fileName)}`,
    };
  }
  if (context.kind === "submission") {
    const fileId = crypto.randomUUID();
    return {
      bucket: TENANT_FILES_BUCKET,
      fileId,
      storagePath: `${tenantId}/submissions/${userId}/${fileId}/${safeFileName(fileName)}`,
    };
  }
  // Logo staging: public-branding only allows image/webp, so stage originals on
  // private tenant-files, then completeUpload resizes into public-branding.
  const stagingId = crypto.randomUUID();
  const ext = extensionForMime(mimeType);
  return {
    bucket: TENANT_FILES_BUCKET,
    fileId: stagingId,
    storagePath: `${tenantId}/branding/_staging/${stagingId}.${ext}`,
  };
}

async function objectExists(
  supabase: SessionOk["supabase"],
  bucket: string,
  storagePath: string,
): Promise<boolean> {
  const { data, error } = await supabase.storage.from(bucket).download(storagePath);
  return !error && Boolean(data);
}

export async function requestUploadUrl(
  input: RequestUploadUrlInput,
): Promise<ActionResult<RequestUploadUrlSuccess>> {
  logMetadataOnly("requestUploadUrl", Object.keys(input ?? {}));
  const validated = validateRequest(input);
  if ("ok" in validated) return validated;

  const session = await requireSession();
  if (!session.ok) return session;

  if (input.context.kind === "lesson-material") {
    const denied = await assertLessonMaterialAccess(session, input.context.lessonId);
    if (denied) return denied;
  } else if (input.context.kind === "submission") {
    if (!session.roles.includes("student")) {
      return fail("Only a student can upload a submission file.");
    }
  } else if (input.context.kind === "school-logo") {
    if (!session.roles.includes("school_admin")) {
      return fail("Only a school admin can change branding.");
    }
  }

  const { bucket, storagePath, fileId } = buildPaths(
    session.tenantId,
    session.userId,
    input.context,
    validated.fileName,
    validated.mimeType,
  );

  const signed = await session.supabase.storage
    .from(bucket)
    .createSignedUploadUrl(storagePath);
  if (signed.error || !signed.data) {
    return fail(signed.error?.message ?? "Could not prepare the upload. Try again.");
  }

  return {
    ok: true,
    bucket,
    storagePath: signed.data.path,
    token: signed.data.token,
    path: signed.data.path,
    fileId,
    mimeType: validated.mimeType,
    sizeBytes: validated.sizeBytes,
    fileName: validated.fileName,
  };
}

export async function completeUpload(
  input: CompleteUploadInput,
): Promise<ActionResult<CompleteUploadSuccess>> {
  logMetadataOnly("completeUpload", Object.keys(input ?? {}));

  const session = await requireSession();
  if (!session.ok) return session;

  if (!input.storagePath || !input.fileId || !input.mimeType) {
    return fail("The upload could not be completed. Try again.");
  }
  if (input.sizeBytes > UPLOAD_SIZE_LIMIT) {
    return fail("That file is larger than 10 MB.");
  }

  if (input.context.kind === "lesson-material") {
    const access = await assertLessonMaterialAccess(session, input.context.lessonId);
    if (access) return access;
    if (!MATERIAL_FILE_TYPES.has(input.mimeType)) return fail(FILE_TYPE_MESSAGE);
    const kind = materialKindFor(input.mimeType);
    if (!kind) return fail(FILE_TYPE_MESSAGE);

    if (!(await objectExists(session.supabase, TENANT_FILES_BUCKET, input.storagePath))) {
      return fail("The uploaded file was not found. Try again.");
    }

    const insertedFile = await session.supabase
      .from("files")
      .insert({
        id: input.fileId,
        tenant_id: session.tenantId,
        storage_path: input.storagePath,
        original_name: input.fileName.slice(0, 200),
        mime_type: input.mimeType,
        size_bytes: input.sizeBytes,
        uploaded_by: session.userId,
      })
      .select("id")
      .returns<{ id: string }[]>();

    if (insertedFile.error || !insertedFile.data?.[0]?.id) {
      await session.supabase.storage
        .from(TENANT_FILES_BUCKET)
        .remove([input.storagePath]);
      return fail(insertedFile.error?.message ?? "The file was not saved.");
    }

    const material = await session.supabase
      .from("lesson_materials")
      .insert({
        tenant_id: session.tenantId,
        lesson_id: input.context.lessonId,
        kind,
        file_id: input.fileId,
        external_url: null,
      })
      .select("id")
      .returns<{ id: string }[]>();

    if (material.error || !material.data?.[0]?.id) {
      await session.supabase.from("files").delete().eq("id", input.fileId);
      await session.supabase.storage
        .from(TENANT_FILES_BUCKET)
        .remove([input.storagePath]);
      return fail(material.error?.message ?? "The material was not added.");
    }

    revalidatePath("/teacher/lessons");
    revalidatePath(`/teacher/lessons/${input.context.lessonId}`);
    revalidatePath(`/lessons/${input.context.lessonId}`);
    revalidatePath("/teacher/library");
    return { ok: true, fileId: input.fileId, materialId: material.data[0].id };
  }

  if (input.context.kind === "submission") {
    if (!session.roles.includes("student")) {
      return fail("Only a student can upload a submission file.");
    }
    if (!SUBMISSION_FILE_TYPES.has(input.mimeType)) {
      return fail("Use a PDF, Word document, or JPEG, PNG, or WebP image.");
    }
    if (!(await objectExists(session.supabase, TENANT_FILES_BUCKET, input.storagePath))) {
      return fail("The uploaded file was not found. Try again.");
    }

    const insertedFile = await session.supabase
      .from("files")
      .insert({
        id: input.fileId,
        tenant_id: session.tenantId,
        storage_path: input.storagePath,
        original_name: input.fileName.slice(0, 200),
        mime_type: input.mimeType,
        size_bytes: input.sizeBytes,
        uploaded_by: session.userId,
      })
      .select("id")
      .returns<{ id: string }[]>();

    if (insertedFile.error || !insertedFile.data?.[0]?.id) {
      await session.supabase.storage
        .from(TENANT_FILES_BUCKET)
        .remove([input.storagePath]);
      return fail(insertedFile.error?.message ?? "The file was not saved.");
    }

    return { ok: true, fileId: input.fileId };
  }

  // school-logo
  if (!session.roles.includes("school_admin")) {
    return fail("Only a school admin can change branding.");
  }
  if (!LOGO_FILE_TYPES.has(input.mimeType)) {
    return fail("Use a JPEG, PNG, or WebP image.");
  }

  const stagingPath = input.storagePath;
  const downloaded = await session.supabase.storage
    .from(TENANT_FILES_BUCKET)
    .download(stagingPath);
  if (downloaded.error || !downloaded.data) {
    return fail("The uploaded logo was not found. Try again.");
  }

  let webp: Buffer;
  try {
    const bytes = Buffer.from(await downloaded.data.arrayBuffer());
    webp = await resizeLogoToWebp(bytes);
  } catch {
    await session.supabase.storage.from(TENANT_FILES_BUCKET).remove([stagingPath]);
    return fail(
      "That image could not be processed. Try a different JPEG, PNG, or WebP.",
    );
  }

  const finalId = crypto.randomUUID();
  const finalPath = `${session.tenantId}/branding/${finalId}.webp`;
  const uploaded = await session.supabase.storage
    .from(PUBLIC_BRANDING_BUCKET)
    .upload(finalPath, webp, {
      contentType: "image/webp",
      upsert: false,
    });
  if (uploaded.error) {
    await session.supabase.storage.from(TENANT_FILES_BUCKET).remove([stagingPath]);
    return fail(uploaded.error.message);
  }

  const {
    data: { publicUrl },
  } = session.supabase.storage.from(PUBLIC_BRANDING_BUCKET).getPublicUrl(finalPath);

  const column =
    input.context.logoKind === "header" ? "header_logo_url" : "logo_url";
  const updated = await createAdminClient()
    .from("tenants")
    .update({ [column]: publicUrl })
    .eq("id", session.tenantId)
    .select("id")
    .returns<{ id: string }[]>();

  if (updated.error || !updated.data || updated.data.length === 0) {
    await session.supabase.storage.from(PUBLIC_BRANDING_BUCKET).remove([finalPath]);
    await session.supabase.storage.from(TENANT_FILES_BUCKET).remove([stagingPath]);
    return fail(updated.error?.message ?? "The logo was not saved on the school.");
  }

  await session.supabase.storage.from(TENANT_FILES_BUCKET).remove([stagingPath]);

  revalidatePath("/admin/branding");
  revalidatePath("/admin/branding", "layout");
  revalidatePath("/teacher/home", "layout");
  revalidatePath("/feed");
  revalidatePath("/admin/dashboard");
  return { ok: true, logoUrl: publicUrl };
}
