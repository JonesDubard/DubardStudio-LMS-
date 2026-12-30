import { describe, expect, it } from "vitest";
import { copyArguments, copyDbMessage, fileRemovalOutcome } from "../../lib/lessons/copy";

describe("copyDbMessage", () => {
  it("maps each error code to a plain message", () => {
    expect(copyDbMessage({ message: "lesson_not_found: no such lesson" })).toBe("The lesson was not found.");
    expect(copyDbMessage({ message: "no_course_in_term: x" })).toContain("no course in that term");
    expect(copyDbMessage({ message: "not_assigned: x" })).toContain("assigned to");
    expect(copyDbMessage({ message: "not_teacher: x" })).toContain("Only teachers");
    expect(copyDbMessage({ message: "invalid_input: x" })).toContain("Choose the term");
  });
  it("returns null for anything else", () => {
    expect(copyDbMessage({ message: "something else" })).toBeNull();
  });
});

describe("copyArguments", () => {
  it("treats a bare string as a course id", () => {
    expect(copyArguments("L", "C")).toEqual({ p_lesson_id: "L", p_term_id: null, p_course_id: "C" });
  });
  it("passes a term or a course, never both", () => {
    expect(copyArguments("L", { termId: "T" })).toEqual({ p_lesson_id: "L", p_term_id: "T", p_course_id: null });
    expect(copyArguments("L", { courseId: "C" })).toEqual({ p_lesson_id: "L", p_term_id: null, p_course_id: "C" });
  });
});

describe("fileRemovalOutcome", () => {
  it("removes the stored object when the row was deleted", () => {
    expect(fileRemovalOutcome({ deleted: [{ storage_path: "a/b.pdf" }] })).toEqual({ kind: "remove", path: "a/b.pdf" });
  });
  it("keeps the object when another material still uses the file", () => {
    expect(fileRemovalOutcome({ deleted: null, errorCode: "23503", errorMessage: "fk" })).toEqual({ kind: "keep" });
  });
  it("keeps the object when no row was deleted (not the caller's file)", () => {
    expect(fileRemovalOutcome({ deleted: [] })).toEqual({ kind: "keep" });
    expect(fileRemovalOutcome({ deleted: null })).toEqual({ kind: "keep" });
  });
  it("reports any other error", () => {
    expect(fileRemovalOutcome({ deleted: null, errorMessage: "boom" })).toEqual({ kind: "error", message: "boom" });
  });
});