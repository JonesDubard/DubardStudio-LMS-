import type { SupabaseClient } from "@supabase/supabase-js";
import { describe, expect, it, vi } from "vitest";
import {
  getStudentGradeGroups,
  groupStudentGrades,
} from "../../lib/queries/student";

const ROW = {
  id: "g1",
  title: "Fractions quiz",
  score: "8",
  max_score: 10,
  feedback: " Good work ",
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

describe("groupStudentGrades", () => {
  it("groups by class and subject, keeping the newest-first order inside each group", () => {
    const groups = groupStudentGrades([
      ROW,
      {
        ...ROW,
        id: "g2",
        class_name: "Class 1",
        subject_name: "English",
        feedback: null,
      },
      {
        ...ROW,
        id: "g3",
        score: null,
        max_score: null,
        feedback: "Please redo question 2",
      },
    ]);
    expect(groups.map((group) => group.heading)).toEqual([
      "Class 1 · Maths",
      "Class 1 · English",
    ]);
    expect(groups[0].grades.map((grade) => grade.id)).toEqual(["g1", "g3"]);
    expect(groups[0].grades[0]).toMatchObject({
      score: 8,
      maxScore: 10,
      feedback: "Good work",
    });
    expect(groups[0].grades[1]).toMatchObject({
      score: null,
      feedback: "Please redo question 2",
    });
  });
});

describe("getStudentGradeGroups", () => {
  it("asks for one page of the student's own grades and returns the next cursor", async () => {
    const { client, rpc } = fakeClient(() => ({
      data: { items: [ROW], paging: { page_size: 20, next_cursor: "next" } },
      error: null,
    }));
    const page = await getStudentGradeGroups(client, "abc");
    expect(rpc).toHaveBeenCalledWith("student_my_grades", {
      p_page_size: 20,
      p_cursor: "abc",
    });
    expect(page.groups).toHaveLength(1);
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
    const page = await getStudentGradeGroups(client, "stale");
    expect(rpc).toHaveBeenCalledTimes(2);
    expect(page.groups).toEqual([]);
  });

  it("does not hide a refusal", async () => {
    const { client } = fakeClient(() => ({
      data: null,
      error: { message: "not_student: only a student" },
    }));
    await expect(getStudentGradeGroups(client)).rejects.toThrow("not_student");
  });
});
