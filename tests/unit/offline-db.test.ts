import "fake-indexeddb/auto";
import Dexie from "dexie";
import { afterEach, describe, expect, it } from "vitest";
import {
  ensureOfflineDb,
  SAVED_LESSONS_SCHEMA_V1,
  TerraLearnOfflineDatabase,
} from "../../lib/offline/db";

const created: TerraLearnOfflineDatabase[] = [];

afterEach(async () => {
  while (created.length > 0) {
    const db = created.pop();
    if (!db) continue;
    db.close();
    await db.delete();
  }
});

function track(db: TerraLearnOfflineDatabase) {
  created.push(db);
  return db;
}

describe("TerraLearnOfflineDatabase", () => {
  it("opens a fresh database and writes a saved lesson", async () => {
    const db = track(new TerraLearnOfflineDatabase("TerraLearnOffline-fresh"));
    const opened = await ensureOfflineDb(db);
    expect(opened.reset).toBe(false);
    await opened.db.saved_lessons.put({
      id: "lesson-1",
      tenantId: "tenant-1",
      userId: "user-1",
      title: "Fractions",
      description: null,
      htmlContent: "Notes",
      pdfUrls: [],
      files: [],
      savedAt: "2026-12-16T12:00:00.000Z",
    });
    const saved = await opened.db.saved_lessons.get([
      "tenant-1",
      "user-1",
      "lesson-1",
    ]);
    expect(saved?.title).toBe("Fractions");
  });

  it("opens after a simulated version-1 database without throwing", async () => {
    const name = "TerraLearnOffline-v1";
    const legacy = new Dexie(name);
    legacy.version(1).stores({ saved_lessons: SAVED_LESSONS_SCHEMA_V1 });
    await legacy.open();
    await legacy.table("saved_lessons").put({
      tenantId: "tenant-1",
      studentId: "student-1",
      id: "lesson-1",
      title: "Old lesson",
      description: null,
      htmlContent: "Old notes",
      savedAt: "2026-01-01T00:00:00.000Z",
    });
    legacy.close();

    const db = track(new TerraLearnOfflineDatabase(name));
    const opened = await ensureOfflineDb(db);
    expect(opened.reset).toBe(true);
    await opened.db.saved_lessons.put({
      id: "lesson-2",
      tenantId: "tenant-1",
      userId: "student-1",
      title: "New lesson",
      description: "Saved after upgrade",
      htmlContent: "New notes",
      pdfUrls: [],
      files: [],
      savedAt: "2026-12-16T12:00:00.000Z",
    });
    const saved = await opened.db.saved_lessons.get([
      "tenant-1",
      "student-1",
      "lesson-2",
    ]);
    expect(saved?.title).toBe("New lesson");
  });
});
