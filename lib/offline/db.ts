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

export const OFFLINE_CACHE_RESET_MESSAGE =
  "Offline cache was updated. Please save lessons again.";

export const SAVED_LESSONS_SCHEMA_V1 =
  "&[tenantId+studentId+id], tenantId, studentId, [tenantId+studentId], savedAt, [tenantId+studentId+savedAt]";

export const SAVED_LESSONS_SCHEMA_CURRENT =
  "&[tenantId+userId+id], tenantId, userId, [tenantId+userId], savedAt, [tenantId+userId+savedAt]";

export class TerraLearnOfflineDatabase extends Dexie {
  saved_lessons!: Table<SavedLesson, [string, string, string]>;

  constructor(name = "TerraLearnOffline") {
    super(name);
    this.version(1).stores({
      saved_lessons: SAVED_LESSONS_SCHEMA_V1,
    });
    this.version(2)
      .stores({
        saved_lessons: SAVED_LESSONS_SCHEMA_V1,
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
        saved_lessons: SAVED_LESSONS_SCHEMA_CURRENT,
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
        saved_lessons: SAVED_LESSONS_SCHEMA_CURRENT,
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
    // Dexie cannot change a primary key in place. Drop the v1–v4 store, then
    // recreate it so browsers that already have TerraLearnOffline can open.
    this.version(5).stores({
      saved_lessons: null,
    });
    this.version(6).stores({
      saved_lessons: SAVED_LESSONS_SCHEMA_CURRENT,
    });
  }
}

export const offlineDb = new TerraLearnOfflineDatabase();

export type OfflineDbOpenResult = {
  db: TerraLearnOfflineDatabase;
  reset: boolean;
};

const CURRENT_IDB_VERSION = 60;
let offlineCacheResetNotice = false;

export function peekOfflineCacheResetNotice(): boolean {
  return offlineCacheResetNotice;
}

async function readExistingIdbVersion(name: string): Promise<number | null> {
  if (typeof indexedDB === "undefined" || typeof indexedDB.databases !== "function") {
    return null;
  }
  try {
    const databases = await indexedDB.databases();
    const match = databases.find((database) => database.name === name);
    return typeof match?.version === "number" ? match.version : null;
  } catch {
    return null;
  }
}

export function isOfflineUpgradeError(cause: unknown): boolean {
  if (!cause || typeof cause !== "object") return false;
  const error = cause as {
    name?: string;
    message?: string;
    inner?: { name?: string; message?: string };
  };
  const names = [error.name, error.inner?.name];
  const messages = [error.message, error.inner?.message];
  return (
    names.includes("UpgradeError") ||
    messages.some(
      (message) =>
        typeof message === "string" &&
        message.toLowerCase().includes("changing primary key"),
    )
  );
}

export async function ensureOfflineDb(
  db: TerraLearnOfflineDatabase = offlineDb,
): Promise<OfflineDbOpenResult> {
  const previousVersion = await readExistingIdbVersion(db.name);
  try {
    await db.open();
    const reset =
      previousVersion !== null && previousVersion < CURRENT_IDB_VERSION;
    if (reset) offlineCacheResetNotice = true;
    return { db, reset: reset || offlineCacheResetNotice };
  } catch (cause) {
    if (!isOfflineUpgradeError(cause)) throw cause;
    db.close();
    await db.delete();
    await db.open();
    offlineCacheResetNotice = true;
    return { db, reset: true };
  }
}
