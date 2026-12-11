import { describe, expect, it } from "vitest";
import {
  feedItemsFrom,
  getStudentFeed,
  type StudentFeedAnswer,
} from "../../lib/queries/student";

const NOW = new Date("2026-12-10T09:00:00Z");

const answer: StudentFeedAnswer = {
  due_soon: [
    {
      id: "a1",
      title: "Fractions worksheet",
      due_date: "2026-12-11T15:00:00Z",
      published_at: "2026-12-01T08:00:00Z",
      class_name: "Grade 7A",
      subject_name: "Maths",
    },
  ],
  lessons: [
    {
      id: "l1",
      title: "Halves and quarters",
      description: null,
      published_at: "2026-12-09T08:00:00Z",
      class_name: "Grade 7A",
      subject_name: "Maths",
    },
  ],
  paging: { page_size: 20, next_cursor: "next-page" },
};

describe("feedItemsFrom", () => {
  it("puts assignments due soon first, then lessons, in the database's order", () => {
    const items = feedItemsFrom(answer, NOW);
    expect(items.map((item) => `${item.kind}:${item.id}`)).toEqual([
      "assignment:a1",
      "lesson:l1",
    ]);
  });

  it("builds the cards the page shows", () => {
    const [assignment, lesson] = feedItemsFrom(answer, NOW);
    expect(assignment).toMatchObject({
      kind: "assignment",
      eyebrow: "Assignment Due Tomorrow",
      title: "Fractions worksheet",
      dueDate: "2026-12-11T15:00:00Z",
      actionLabel: "Open Assignment",
    });
    expect(assignment.meta.startsWith("Maths · Due ")).toBe(true);
    expect(lesson).toMatchObject({
      kind: "lesson",
      eyebrow: "New Lesson",
      title: "Maths — Halves and quarters",
      meta: "Grade 7A · Maths",
      description: "",
      actionLabel: "Open Lesson",
    });
  });

  it("gives an empty list for an empty answer", () => {
    expect(
      feedItemsFrom({ due_soon: [], lessons: [], paging: { page_size: 20, next_cursor: null } }, NOW),
    ).toEqual([]);
  });
});

/** A fake Supabase client: no enrollments, an empty profile, and a scripted student_feed(). */
function fakeClient(feed: (args: Record<string, unknown>) => { data: unknown; error: { message: string } | null }) {
  const calls: Record<string, unknown>[] = [];
  const query = {
    select: () => query,
    eq: () => query,
    in: () => query,
    returns: async () => ({ data: [], error: null }),
    maybeSingle: async () => ({ data: null, error: null }),
  };
  return {
    calls,
    client: {
      auth: { getUser: async () => ({ data: { user: { id: "s1" } }, error: null }) },
      from: () => query,
      rpc: async (fn: string, args: Record<string, unknown>) => {
        expect(fn).toBe("student_feed");
        calls.push(args);
        return feed(args);
      },
    },
  };
}

describe("getStudentFeed", () => {
  it("asks for 20 a page with the cursor, and passes on the next cursor", async () => {
    const { client, calls } = fakeClient(() => ({ data: answer, error: null }));
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    const feed = await getStudentFeed(client as any, "abc", NOW);
    expect(calls).toEqual([{ p_page_size: 20, p_cursor: "abc" }]);
    expect(feed.items).toHaveLength(2);
    expect(feed.nextCursor).toBe("next-page");
  });

  it("falls back to the first page when the cursor in the address is not valid", async () => {
    const { client, calls } = fakeClient((args) =>
      args.p_cursor
        ? { data: null, error: { message: "invalid_cursor: cursor is not valid" } }
        : { data: answer, error: null },
    );
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    const feed = await getStudentFeed(client as any, "edited", NOW);
    expect(calls.map((c) => c.p_cursor)).toEqual(["edited", null]);
    expect(feed.items).toHaveLength(2);
  });

  it("throws any other database error, such as a caller who is not a student", async () => {
    const { client } = fakeClient(() => ({
      data: null,
      error: { message: "not_student: only a student of this school can do this" },
    }));
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    await expect(getStudentFeed(client as any, null, NOW)).rejects.toThrow("not_student");
  });
});
