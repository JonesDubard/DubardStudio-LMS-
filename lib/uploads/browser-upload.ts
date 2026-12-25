"use client";

import {
  completeUpload,
  requestUploadUrl,
} from "@/app/uploads/actions";
import { createClient } from "@/lib/supabase/client";
import type {
  CompleteUploadSuccess,
  UploadContext,
} from "@/lib/uploads/types";

export type BrowserUploadProgress =
  | "requesting"
  | "uploading"
  | "completing"
  | "done";

function isExpiredOrForbidden(error: unknown): boolean {
  if (!error || typeof error !== "object") return false;
  const record = error as {
    status?: number;
    statusCode?: string | number;
    message?: string;
  };
  if (record.status === 403 || record.status === 401) return true;
  const statusCode = String(record.statusCode ?? "");
  if (statusCode === "403" || statusCode === "401") return true;
  const message = (record.message ?? "").toLowerCase();
  return (
    message.includes("expired") ||
    message.includes("jwt") ||
    message.includes("forbidden") ||
    message.includes("token")
  );
}

async function uploadOnce(
  file: File,
  context: UploadContext,
  onProgress?: (step: BrowserUploadProgress) => void,
): Promise<
  | { ok: true; result: CompleteUploadSuccess }
  | { ok: false; error: string; retryable: boolean }
> {
  onProgress?.("requesting");
  const prepared = await requestUploadUrl({
    fileName: file.name,
    mimeType: file.type,
    sizeBytes: file.size,
    context,
  });
  if (!prepared.ok) {
    return { ok: false, error: prepared.error, retryable: false };
  }

  onProgress?.("uploading");
  const supabase = createClient();
  const uploaded = await supabase.storage
    .from(prepared.bucket)
    .uploadToSignedUrl(prepared.path, prepared.token, file, {
      contentType: prepared.mimeType,
      upsert: false,
    });

  if (uploaded.error) {
    return {
      ok: false,
      error: uploaded.error.message || "The file was not uploaded. Try again.",
      retryable: isExpiredOrForbidden(uploaded.error),
    };
  }

  onProgress?.("completing");
  const completed = await completeUpload({
    storagePath: prepared.storagePath,
    fileId: prepared.fileId,
    fileName: prepared.fileName,
    mimeType: prepared.mimeType,
    sizeBytes: prepared.sizeBytes,
    context,
  });
  if (!completed.ok) {
    return { ok: false, error: completed.error, retryable: false };
  }

  onProgress?.("done");
  return { ok: true, result: completed };
}

/**
 * Request a fresh signed URL, upload bytes from the browser, then complete metadata.
 * On expired/forbidden upload errors: one automatic retry with a new URL.
 * Retry path verified by code inspection (artificially inducing TTL expiry in a browser is unreliable).
 */
export async function uploadFileViaSignedUrl(
  file: File,
  context: UploadContext,
  onProgress?: (step: BrowserUploadProgress) => void,
): Promise<{ ok: true; result: CompleteUploadSuccess } | { ok: false; error: string }> {
  const first = await uploadOnce(file, context, onProgress);
  if (first.ok) return first;
  if (!first.retryable) return { ok: false, error: first.error };

  const second = await uploadOnce(file, context, onProgress);
  if (second.ok) return second;
  return {
    ok: false,
    error:
      second.error ||
      "The upload link expired. Try again.",
  };
}
