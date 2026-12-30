import { describe, expect, it } from "vitest";
import {
  buildPaperMarks,
  paperMarksError,
  paperMarksNotice,
  paperMarksSaved,
} from "../../lib/assessments/paper-marks";
import { createAssessmentSchema } from "../../lib/assessments/schema";

const A = "11111111-1111-4111-8111-111111111111";
const B = "22222222-2222-4222-8222-222222222222";
const C = "33333333-3333-4333-8333-333333333333";

describe("buildPaperMarks", () => {
  it("builds one row per student with a score or feedback, and skips empty rows", () => {
    const result = buildPaperMarks(
      [
        { studentId: A, studentName: "Abel", score: " 15 ", feedback: "" },
        { studentId: B, studentName: "Bea", score: "", feedback: " Absent " },
        { studentId: C, studentName: "Cee", score: "", feedback: "" },
      ],
      20,
      false,
    );
    expect(result).toEqual({
      ok: true,
      marks: [
        { student_id: A, score: 15, feedback: null },
        { student_id: B, score: null, feedback: "Absent" },
      ],
    });
  });

  it("refuses a score above the maximum, naming the student", () => {
    expect(
      buildPaperMarks([{ studentId: A, studentName: "Abel", score: "21", feedback: "" }], 20, false),
    ).toEqual({ ok: false, error: "The score for Abel is above the maximum of 20." });
  });

  it("refuses negative and non-numeric scores", () => {
    for (const score of ["-1", "ten", "Infinity"]) {
      const result = buildPaperMarks([{ studentId: A, studentName: "Abel", score, feedback: "" }], 20, false);
      expect(result).toEqual({ ok: false, error: "Enter a score of 0 or more for Abel." });
    }
  });

  it("needs a score on every saved row to release", () => {
    expect(
      buildPaperMarks([{ studentId: A, studentName: "Abel", score: "", feedback: "Absent" }], 20, true),
    ).toEqual({ ok: false, error: "Enter a score for Abel before releasing." });
  });

  it("needs at least one score", () => {
    expect(buildPaperMarks([{ studentId: A, score: " ", feedback: "" }], 20, false)).toEqual({
      ok: false,
      error: "Enter at least one score.",
    });
  });
});

describe("paperMarksError", () => {
  it("turns database codes into messages for the teacher", () => {
    expect(paperMarksError("above_max: score 21 is above the maximum of 20")).toBe(
      "Score 21 is above the maximum of 20.",
    );
    expect(paperMarksError("not_published: publish the assessment before releasing marks")).toBe(
      "Publish this assessment before releasing marks.",
    );
    expect(paperMarksError("not_enrolled: a student is not actively enrolled")).toMatch(/not actively enrolled/);
    expect(paperMarksError("invalid_input: give between 1 and 300 marks")).toBe(
      "Give between 1 and 300 marks.",
    );
  });

  it("hides unexpected database messages", () => {
    expect(paperMarksError('relation "x" does not exist')).toBe("The marks could not be saved. Try again.");
  });
});

describe("paperMarksNotice", () => {
  const rows = [
    { studentId: A, score: "15", feedback: "" },
    { studentId: B, score: "", feedback: "Absent" },
    { studentId: C, score: "", feedback: "" },
  ];

  it("says what was saved, what was left empty, and that feedback-only rows need a score", () => {
    expect(paperMarksNotice(rows, 2, false)).toBe(
      "2 marks saved. 1 student was left empty and not saved. Students and parents see marks once released. " +
        "1 student has feedback but no score, so it can't be released until a score is added.",
    );
  });

  it("on release, says how many were released", () => {
    expect(paperMarksNotice(rows.slice(0, 1), 1, true)).toBe("1 mark saved and released.");
  });
});

describe("paperMarksSaved", () => {
  it("reads the counts and falls back to 0", () => {
    expect(paperMarksSaved({ saved: 2, released: 1, skipped: 3 })).toEqual({ saved: 2, released: 1, skipped: 3 });
    expect(paperMarksSaved(null)).toEqual({ saved: 0, released: 0, skipped: 0 });
  });
});

describe("assessedOn in the create schema", () => {
  const base = {
    lessonId: A,
    title: "Week 3 test",
    type: "test" as const,
    dueDate: "",
    maxScore: "20",
    publish: false,
  };

  it("accepts an empty date or a real day", () => {
    expect(createAssessmentSchema.safeParse({ ...base, assessedOn: "" }).success).toBe(true);
    expect(createAssessmentSchema.safeParse({ ...base, assessedOn: "2026-12-30" }).success).toBe(true);
    expect(createAssessmentSchema.safeParse(base).success).toBe(true);
  });

  it("refuses a day that doesn't exist", () => {
    expect(createAssessmentSchema.safeParse({ ...base, assessedOn: "2026-02-30" }).success).toBe(false);
    expect(createAssessmentSchema.safeParse({ ...base, assessedOn: "30/12/2026" }).success).toBe(false);
  });
});
