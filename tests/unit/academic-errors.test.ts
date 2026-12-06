import { describe, expect, it } from "vitest";
import { friendlyDbError } from "../../lib/academic/errors";

describe("friendlyDbError (US-026.5 / US-026.7)", () => {
  it("shows the text after a rule code as it is", () => {
    expect(
      friendlyDbError({
        message: "class_in_use: 10A still has 1 student and 1 lesson. Remove or move them before deleting the class.",
        code: "23503",
      }),
    ).toBe("10A still has 1 student and 1 lesson. Remove or move them before deleting the class.");
    expect(
      friendlyDbError({
        message: "term_outside_year: Early (31 Aug 2026 to 30 Sep 2026) must be inside 2026 (1 Sep 2026 to 31 Jul 2027).",
        code: "23514",
      }),
    ).toBe("Early (31 Aug 2026 to 30 Sep 2026) must be inside 2026 (1 Sep 2026 to 31 Jul 2027).");
  });

  it("knows every rule code from the academic rules migration", () => {
    for (const code of [
      "term_outside_year",
      "year_excludes_terms",
      "year_in_use",
      "term_in_use",
      "class_in_use",
      "subject_in_use",
      "class_subject_in_use",
      "course_in_use",
    ]) {
      expect(friendlyDbError({ message: `${code}: Plain sentence.` })).toBe("Plain sentence.");
    }
  });

  it("turns a duplicate name into a plain sentence", () => {
    expect(
      friendlyDbError({
        message: 'duplicate key value violates unique constraint "subjects_tenant_name_key"',
        code: "23505",
      }),
    ).toBe("A subject with this name already exists.");
    expect(
      friendlyDbError({
        message: 'duplicate key value violates unique constraint "terms_year_name_key"',
      }),
    ).toBe("A term with this name already exists in this academic year.");
  });

  it("says which required field is missing", () => {
    expect(
      friendlyDbError({
        message: 'null value in column "start_date" of relation "academic_years" violates not-null constraint',
        code: "23502",
      }),
    ).toBe("Start date is required.");
    expect(
      friendlyDbError({
        message: 'null value in column "grade_level" of relation "classes" violates not-null constraint',
        code: "23502",
      }),
    ).toBe("Grade level is required.");
  });

  it("explains a refusal by row-level security without naming tables", () => {
    const text = friendlyDbError({
      message: 'new row violates row-level security policy for table "classes"',
      code: "42501",
    });
    expect(text).toBe("You do not have access to that record. Only a school admin can change this.");
    expect(text).not.toContain("classes");
  });

  it("explains a plain foreign key error", () => {
    expect(friendlyDbError({ message: "violates foreign key constraint", code: "23503" })).toBe(
      "That record is still in use, or it points at something that does not exist.",
    );
  });

  it("never shows raw database text it does not know", () => {
    const text = friendlyDbError({
      message: 'relation "public.secret_table" does not exist',
      code: "42P01",
    });
    expect(text).toBe("That could not be saved. Try again.");
    expect(text).not.toContain("secret_table");
    expect(friendlyDbError({ message: "weird" }, "Custom fallback.")).toBe("Custom fallback.");
  });
});