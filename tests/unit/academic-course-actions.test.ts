import { beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({
  createClient: vi.fn(),
  ensureCourseForTerm: vi.fn(),
  readAccessTokenClaims: vi.fn(),
}));

vi.mock("next/cache", () => ({ revalidatePath: vi.fn() }));
vi.mock("@/lib/supabase/server", () => ({
  createClient: mocks.createClient,
}));
vi.mock("@/lib/academic/courses", () => ({
  ensureCourseForTerm: mocks.ensureCourseForTerm,
}));
vi.mock("@/lib/auth/claims", () => ({
  readAccessTokenClaims: mocks.readAccessTokenClaims,
}));

import { createClassSubject } from "../../app/(admin)/admin/academic/actions";
import { createCourse } from "../../app/(admin)/admin/academic/courses/actions";

const tenantId = "a0000000-0000-4000-8000-000000000001";
const classId = "a0000000-0000-4000-8000-000000000002";
const subjectId = "a0000000-0000-4000-8000-000000000003";
const classSubjectId = "a0000000-0000-4000-8000-000000000004";
const termId = "a0000000-0000-4000-8000-000000000005";

type QueryResult = { data: unknown; error: null | { message: string; code?: string } };

function makeSupabase(results: Record<string, QueryResult[]>) {
  const indexes = new Map<string, number>();
  const supabase = {
    auth: {
      getUser: vi.fn(async () => ({
        data: { user: { id: "admin-id" } },
        error: null,
      })),
      getSession: vi.fn(async () => ({
        data: { session: { access_token: "access-token" } },
        error: null,
      })),
    },
    from: vi.fn((table: string) => {
      const index = indexes.get(table) ?? 0;
      indexes.set(table, index + 1);
      const result =
        results[table]?.[index] ?? { data: null, error: null };
      const query = {
        select: vi.fn(() => query),
        eq: vi.fn(() => query),
        limit: vi.fn(() => query),
        insert: vi.fn(() => query),
        maybeSingle: vi.fn(async () => result),
        returns: vi.fn(async () => result),
        single: vi.fn(async () => result),
      };
      return query;
    }),
  };
  mocks.createClient.mockResolvedValue(supabase);
  return supabase;
}

describe("academic course actions", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mocks.readAccessTokenClaims.mockReturnValue({
      tenantId,
      app_roles: ["school_admin"],
    });
    mocks.ensureCourseForTerm.mockResolvedValue("course-id");
  });

  it("creates the class-subject link and ensures a readable default course", async () => {
    const supabase = makeSupabase({
      classes: [{ data: { id: classId, name: "3rd Grade" }, error: null }],
      subjects: [{ data: { id: subjectId, name: "English" }, error: null }],
      class_subjects: [
        { data: null, error: null },
        { data: [{ id: classSubjectId }], error: null },
      ],
      terms: [{ data: { id: termId, name: "Term 1" }, error: null }],
    });

    await expect(
      createClassSubject({ class_id: classId, subject_id: subjectId }),
    ).resolves.toEqual({ ok: true });

    expect(supabase.from).toHaveBeenCalledWith("class_subjects");
    expect(mocks.ensureCourseForTerm).toHaveBeenCalledWith(supabase, {
      tenantId,
      classSubjectId,
      termId,
      className: "3rd Grade",
      subjectName: "English",
      termName: "Term 1",
    });
  });

  it("validates and inserts a course for a school admin", async () => {
    const supabase = makeSupabase({
      class_subjects: [
        {
          data: { id: classSubjectId, class_id: classId, subject_id: subjectId },
          error: null,
        },
      ],
      terms: [{ data: { id: termId, name: "Term 1" }, error: null }],
      classes: [{ data: { id: classId, name: "3rd Grade" }, error: null }],
      subjects: [{ data: { id: subjectId, name: "English" }, error: null }],
      courses: [{ data: null, error: null }],
    });

    await expect(
      createCourse({ classSubjectId, termId, name: "" }),
    ).resolves.toEqual({ ok: true, id: "course-id" });

    expect(mocks.ensureCourseForTerm).toHaveBeenCalledWith(supabase, {
      tenantId,
      classSubjectId,
      termId,
      className: "3rd Grade",
      subjectName: "English",
      termName: "Term 1",
      name: "",
    });
  });

  it("rejects invalid course input before opening a database client", async () => {
    await expect(
      createCourse({ classSubjectId: "bad-id", termId: "also-bad" }),
    ).resolves.toEqual({ ok: false, error: "Choose a class and subject." });
    expect(mocks.createClient).not.toHaveBeenCalled();
  });

  it("rejects course creation for a non-admin role", async () => {
    mocks.readAccessTokenClaims.mockReturnValue({
      tenantId,
      app_roles: ["teacher"],
    });
    makeSupabase({});

    await expect(
      createCourse({ classSubjectId, termId }),
    ).resolves.toEqual({
      ok: false,
      error: "Only a school admin can create a course.",
    });
  });
});
