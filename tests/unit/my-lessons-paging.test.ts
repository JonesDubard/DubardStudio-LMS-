import { describe, expect, it } from "vitest";
import { fetchMyLessons, type LessonListRow } from "../../lib/queries/lessons";

function lesson(i: number, reusable = false): LessonListRow {
  return {
    id: `l${i}`,
    title: `Lesson ${i}`,
    status: "draft",
    updated_at: "2026-12-01T00:00:00Z",
    course_id: i % 2 === 0 ? "c-even" : "c-odd",
    is_reusable: reusable,
  };
}

/** A fake my_lessons(): `total` lessons, pages of p_page_size, cursor = next index. */
function fakeDb(total: number, reusableEvery = 0) {
  const calls: Record<string, unknown>[] = [];
  const all = Array.from({ length: total }, (_, i) =>
    lesson(i, reusableEvery > 0 && i % reusableEvery === 0),
  );
  return {
    calls,
    rpc: async (fn: string, args: Record<string, unknown>) => {
      expect(fn).toBe("my_lessons");
      calls.push(args);
      const from = args.p_cursor ? Number(args.p_cursor) : 0;
      const size = Number(args.p_page_size);
      const page = all.slice(from, from + size);
      const next = from + size < total ? String(from + size) : null;
      return { data: { lessons: page, paging: { page_size: size, next_cursor: next } }, error: null };
    },
  };
}

describe("fetchMyLessons", () => {
  it("follows the cursor until every lesson is loaded (not just the first 20)", async () => {
    const db = fakeDb(250);
    const rows = await fetchMyLessons(db as never, {});
    expect(rows).toHaveLength(250);
    expect(db.calls.map((c) => c.p_cursor)).toEqual([null, "100", "200"]);
  });

  it("stops as soon as the limit is reached", async () => {
    const db = fakeDb(250);
    const rows = await fetchMyLessons(db as never, { limit: 5 });
    expect(rows.map((r) => r.id)).toEqual(["l0", "l1", "l2", "l3", "l4"]);
    expect(db.calls).toHaveLength(1);
  });

  it("counts only kept rows, so the Library finds reusable lessons on later pages", async () => {
    const db = fakeDb(250, 50); // reusable: l0, l50, l100, l150, l200
    const rows = await fetchMyLessons(db as never, {}, (r) => r.is_reusable === true);
    expect(rows.map((r) => r.id)).toEqual(["l0", "l50", "l100", "l150", "l200"]);
  });

  it("passes the filters through and throws on a database error", async () => {
    const db = fakeDb(3);
    await fetchMyLessons(db as never, { classId: "k", subjectId: "s", termId: "t", status: "published" });
    expect(db.calls[0]).toMatchObject({ p_class_id: "k", p_subject_id: "s", p_term_id: "t", p_status: "published" });

    const broken = { rpc: async () => ({ data: null, error: { message: "not_teacher" } }) };
    await expect(fetchMyLessons(broken as never, {})).rejects.toThrow("my_lessons: not_teacher");
  });
});
