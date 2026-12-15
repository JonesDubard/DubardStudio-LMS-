import type { SupabaseClient } from "@supabase/supabase-js";
import { describe, expect, it, vi } from "vitest";
import {
  listParentPublishedLessons,
  listParentWork,
  parentAssignmentFrom,
} from "../../lib/queries/parent";

const CHILD = "11111111-1111-4111-8111-111111111111";

function fakeClient(answer: (fn: string, args: Record<string, unknown>) => { data: unknown; error: { message: string } | null }) {
  const rpc = vi.fn(async (fn: string, args: Record<string, unknown>) => answer(fn, args));
  return { client: { rpc } as unknown as SupabaseClient, rpc };
}

describe("parentAssignmentFrom", () => {
  it("maps a work row and labels its due date", () => {
    const item = parentAssignmentFrom({
      id: "a1",
      title: "Fractions homework",
      type: "assignment",
      due_date: "2026-12-18T10:00:00Z",
      status: "upcoming",
      course_id: "c1",
      class_name: "Class 1",
      subject_name: "Maths",
    });
    expect(item).toMatchObject({ id: "a1", subjectName: "Maths", status: "upcoming" });
    expect(item.dueLabel.startsWith("Due ")).toBe(true);
  });

  it("says when there is no due date", () => {
    const item = parentAssignmentFrom({
      id: "a2",
      title: "Reading",
      type: "assignment",
      due_date: null,
      status: "upcoming",
      course_id: "c1",
      class_name: "Class 1",
      subject_name: "English",
    });
    expect(item.dueLabel).toBe("No due date");
  });
});

describe("listParentWork", () => {
  it("asks for one list of one child, a page at a time, and returns the next cursor", async () => {
    const { client, rpc } = fakeClient(() => ({
      data: { items: [], paging: { page_size: 20, next_cursor: "next" } },
      error: null,
    }));
    const page = await listParentWork(client, CHILD, "overdue", "abc");
    expect(rpc).toHaveBeenCalledWith("parent_child_work", {
      p_child_id: CHILD,
      p_list: "overdue",
      p_page_size: 20,
      p_cursor: "abc",
    });
    expect(page.nextCursor).toBe("next");
  });

  it("falls back to the first page when the cursor in the address is stale", async () => {
    const { client, rpc } = fakeClient((_fn, args) =>
      args.p_cursor
        ? { data: null, error: { message: "invalid_cursor: cursor is not valid" } }
        : { data: { items: [], paging: { page_size: 20, next_cursor: null } }, error: null },
    );
    const page = await listParentWork(client, CHILD, "upcoming", "stale");
    expect(rpc).toHaveBeenCalledTimes(2);
    expect(page.items).toEqual([]);
  });

  it("does not hide a refusal (a child who is not theirs)", async () => {
    const { client } = fakeClient(() => ({ data: null, error: { message: "not_found: no such child" } }));
    await expect(listParentWork(client, CHILD, "upcoming")).rejects.toThrow("not_found");
  });
});

describe("listParentPublishedLessons", () => {
  it("maps lesson rows and passes the cursor on", async () => {
    const { client, rpc } = fakeClient(() => ({
      data: {
        items: [
          {
            id: "l1",
            title: "Fractions",
            published_at: "2026-12-10T08:00:00Z",
            class_name: "Class 1",
            subject_name: "Maths",
          },
        ],
        paging: { page_size: 20, next_cursor: null },
      },
      error: null,
    }));
    const page = await listParentPublishedLessons(client, CHILD, "c");
    expect(rpc).toHaveBeenCalledWith("parent_child_lessons", {
      p_child_id: CHILD,
      p_page_size: 20,
      p_cursor: "c",
    });
    expect(page.lessons).toEqual([
      { id: "l1", title: "Fractions", subjectName: "Maths", className: "Class 1", publishedAt: "2026-12-10T08:00:00Z" },
    ]);
    expect(page.nextCursor).toBeNull();
  });
});
