import type { SupabaseClient } from "@supabase/supabase-js";
import { describe, expect, it, vi } from "vitest";
import { listParentGrades, parentGradeFrom } from "../../lib/queries/parent";

const CHILD = "11111111-1111-4111-8111-111111111111";

const ROW = {
  id: "g1",
  assessment_id: "a1",
  title: "Fractions quiz",
  type: "quiz",
  score: "8",
  max_score: 10,
  feedback: "  Good work  ",
  released_at: "2026-12-20T09:00:00Z",
  course_id: "c1",
  class_name: "Class 1",
  subject_name: "Maths",
};

function fakeClient(
  answer: (args: Record<string, unknown>) => {
    data: unknown;
    error: { message: string } | null;
  },
) {
  const rpc = vi.fn(async (_fn: string, args: Record<string, unknown>) =>
    answer(args),
  );
  return { client: { rpc } as unknown as SupabaseClient, rpc };
}

describe("parentGradeFrom", () => {
  it("maps a grade row: numbers, score label, trimmed feedback, class and subject", () => {
    expect(parentGradeFrom(ROW)).toEqual({
      id: "g1",
      title: "Fractions quiz",
      subjectName: "Maths",
      className: "Class 1",
      releasedAt: "2026-12-20T09:00:00Z",
      scoreLabel: "8 / 10",
      score: 8,
      maxScore: 10,
      feedback: "Good work",
    });
  });

  it("shows feedback without a score", () => {
    const grade = parentGradeFrom({
      ...ROW,
      score: null,
      max_score: null,
      feedback: "Please redo question 2",
    });
    expect(grade).toMatchObject({
      score: null,
      scoreLabel: "—",
      feedback: "Please redo question 2",
    });
  });

  it("treats blank feedback as no feedback", () => {
    expect(parentGradeFrom({ ...ROW, feedback: "   " }).feedback).toBeNull();
  });
});

describe("listParentGrades", () => {
  it("asks for one child's grades, a page at a time, and returns the next cursor", async () => {
    const { client, rpc } = fakeClient(() => ({
      data: { items: [ROW], paging: { page_size: 20, next_cursor: "next" } },
      error: null,
    }));
    const page = await listParentGrades(client, CHILD, "abc");
    expect(rpc).toHaveBeenCalledWith("parent_child_grades", {
      p_child_id: CHILD,
      p_page_size: 20,
      p_cursor: "abc",
    });
    expect(page.items.map((grade) => grade.id)).toEqual(["g1"]);
    expect(page.nextCursor).toBe("next");
  });

  it("falls back to the first page when the cursor in the address is stale", async () => {
    const { client, rpc } = fakeClient((args) =>
      args.p_cursor
        ? {
            data: null,
            error: { message: "invalid_cursor: cursor is not valid" },
          }
        : {
            data: { items: [], paging: { page_size: 20, next_cursor: null } },
            error: null,
          },
    );
    const page = await listParentGrades(client, CHILD, "stale");
    expect(rpc).toHaveBeenCalledTimes(2);
    expect(page.items).toEqual([]);
  });

  it("does not hide a refusal (a child who is not theirs)", async () => {
    const { client } = fakeClient(() => ({
      data: null,
      error: { message: "not_found: no such child" },
    }));
    await expect(listParentGrades(client, CHILD)).rejects.toThrow("not_found");
  });
});
