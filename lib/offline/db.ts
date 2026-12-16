import Dexie, { type Table } from "dexie";

export type SavedOfflineFile = {
  url: string;
  name: string;
  kind: string;
};

export type SavedLesson = {
  id: string;
  tenantId: string;
  userId: string;
  title: string;
  description: string | null;
  htmlContent: string;
  pdfUrls: string[];
  files?: SavedOfflineFile[];
  savedAt: string;
};

type LegacySavedLesson = {
  id: string;
  tenantId: string;
  studentId?: string;
  userId?: string;
  title: string;
  description: string | null;
  htmlContent: string;
  pdfUrls?: string[];
  savedAt: string;
};

class TerraLearnOfflineDatabase extends Dexie {
  saved_lessons!: Table<SavedLesson, [string, string, string]>;

  constructor() {
    super("TerraLearnOffline");
    this.version(1).stores({
      saved_lessons:
        "&[tenantId+studentId+id], tenantId, studentId, [tenantId+studentId], savedAt, [tenantId+studentId+savedAt]",
    });
    this.version(2)
      .stores({
        saved_lessons:
          "&[tenantId+studentId+id], tenantId, studentId, [tenantId+studentId], savedAt, [tenantId+studentId+savedAt]",
      })
      .upgrade(async (transaction) => {
        await transaction
          .table("saved_lessons")
          .toCollection()
          .modify((lesson: LegacySavedLesson) => {
            lesson.pdfUrls = lesson.pdfUrls ?? [];
          });
      });
    this.version(3)
      .stores({
        saved_lessons:
          "&[tenantId+userId+id], tenantId, userId, [tenantId+userId], savedAt, [tenantId+userId+savedAt]",
      })
      .upgrade(async (transaction) => {
        await transaction
          .table("saved_lessons")
          .toCollection()
          .modify((lesson: LegacySavedLesson) => {
            if (!lesson.userId && lesson.studentId) {
              lesson.userId = lesson.studentId;
            }
            delete lesson.studentId;
            lesson.pdfUrls = lesson.pdfUrls ?? [];
          });
      });
    this.version(4)
      .stores({
        saved_lessons:
          "&[tenantId+userId+id], tenantId, userId, [tenantId+userId], savedAt, [tenantId+userId+savedAt]",
      })
      .upgrade(async (transaction) => {
        await transaction
          .table("saved_lessons")
          .toCollection()
          .modify((lesson: SavedLesson) => {
            lesson.pdfUrls = lesson.pdfUrls ?? [];
            lesson.files =
              lesson.files ??
              lesson.pdfUrls.map((url, index) => ({
                url,
                name: `PDF ${index + 1}`,
                kind: "pdf",
              }));
          });
      });
  }
}

export const offlineDb = new TerraLearnOfflineDatabase();
