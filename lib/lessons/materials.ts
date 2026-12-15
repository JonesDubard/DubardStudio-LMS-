/**
 * Lesson materials (US-046): which files can be attached, and the messages a teacher sees when something
 * is refused. The database repeats these rules (bucket types and size, kind/type match, video link rule,
 * 0007 / 0044), so a request that skips this code is still refused; this file is where the clear message comes from.
 */

import { VIDEO_SITES_MESSAGE } from "./video-link";

export const MATERIAL_FILE_TYPES: ReadonlySet<string> = new Set([
  "application/pdf",
  "image/jpeg",
  "image/png",
  "image/webp",
  "application/msword",
  "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
  "application/vnd.openxmlformats-officedocument.presentationml.presentation",
]);

/** The bucket's limit (0007). */
export const MATERIAL_FILE_LIMIT = 10 * 1024 * 1024;

export const VIDEO_FILE_MESSAGE =
  "Videos cannot be uploaded. Only YouTube, Vimeo, and Google Drive links are supported.";
export const FILE_TYPE_MESSAGE =
  "Use a PDF, a Word or PowerPoint document, or a JPEG, PNG or WebP image.";

const VIDEO_EXTENSIONS = /\.(mp4|m4v|mov|avi|mkv|webm|wmv|flv|mpe?g|3gp)$/i;

export type MaterialKind = "pdf" | "doc" | "image";

/** The kind a material gets for a file type, or null when the type cannot be attached. */
export function materialKindFor(mime: string): MaterialKind | null {
  if (!MATERIAL_FILE_TYPES.has(mime)) return null;
  if (mime === "application/pdf") return "pdf";
  if (mime.startsWith("image/")) return "image";
  return "doc";
}

/** Null when the file may be attached, otherwise the message to show. */
export function checkMaterialFile(file: { name: string; size: number; type: string }): string | null {
  if (!file || file.size <= 0) return "Choose a file to attach.";
  if (file.type.startsWith("video/") || (file.type === "" && VIDEO_EXTENSIONS.test(file.name))) {
    return VIDEO_FILE_MESSAGE;
  }
  if (!MATERIAL_FILE_TYPES.has(file.type)) return FILE_TYPE_MESSAGE;
  if (file.size > MATERIAL_FILE_LIMIT) return "That file is larger than 10 MB.";
  return null;
}

/** What the upload function (files-upload) answered, as a message. Its errors look like { error: { code, message } }. */
export function uploadFailureMessage(status: number, body: unknown): string {
  const message = (body as { error?: { message?: unknown } } | null)?.error?.message;
  if (typeof message === "string" && message.trim() !== "") return message;
  if (status === 413) return "That file is larger than 10 MB.";
  if (status === 401) return "You need to sign in again.";
  if (status === 403) return "You cannot upload files here.";
  if (status === 429) return "Too many uploads. Wait a moment and try again.";
  return "The file was not uploaded. Try again.";
}

/** A database error about materials as a message, or null when it is not one of these. */
export function materialDbMessage(error: { message: string; code?: string }): string | null {
  const text = error.message.toLowerCase();
  if (text.includes("lesson_materials_video_link_ok")) return VIDEO_SITES_MESSAGE;
  if (text.includes("material_type")) return FILE_TYPE_MESSAGE;
  if (text.includes("material_kind")) return "That file does not match the kind of material. Try attaching it again.";
  if (text.includes("invalid_order")) return "The order is out of date. Reload the lesson and try again.";
  if (text.includes("not_allowed")) return "You cannot change the materials of this lesson.";
  if (text.includes("lesson_materials_order_key")) {
    return "The materials were changed at the same moment. Reload the lesson and try again.";
  }
  if (text.includes("row-level security")) return "You do not have access to that record.";
  return null;
}