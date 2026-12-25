export type UploadContext =
  | { kind: "lesson-material"; lessonId: string }
  | { kind: "submission"; assessmentId: string }
  | { kind: "school-logo"; logoKind: "logo" | "header" };

export type RequestUploadUrlInput = {
  fileName: string;
  mimeType: string;
  sizeBytes: number;
  context: UploadContext;
};

export type RequestUploadUrlSuccess = {
  ok: true;
  bucket: string;
  storagePath: string;
  token: string;
  path: string;
  fileId: string;
  mimeType: string;
  sizeBytes: number;
  fileName: string;
};

export type CompleteUploadInput = {
  storagePath: string;
  fileId: string;
  fileName: string;
  mimeType: string;
  sizeBytes: number;
  context: UploadContext;
  /** Submission hand-in text (ignored for attach-only when empty). */
  text?: string;
};

export type CompleteUploadSuccess = {
  ok: true;
  fileId?: string;
  materialId?: string;
  logoUrl?: string;
  notice?: string;
};

export type UploadActionFailure = { ok: false; error: string };
