import { describe, expect, it } from "vitest";
import {
  attemptsLabel,
  lessonCheckStatusLabel,
  parseParentChildProgress,
  parseSchoolAdminProgress,
  parseTeacherLessonCheckProgress,
} from "../../lib/lessons/progress";

describe("lessonCheckStatusLabel", () => {
  it("uses the locked status names", () => {
    expect(lessonCheckStatusLabel("not_started")).toBe("Not started");
    expect(lessonCheckStatusLabel("in_progress")).toBe("In progress");
    expect(lessonCheckStatusLabel("needs_support")).toBe("Needs support");
    expect(lessonCheckStatusLabel("completed")).toBe("Completed");
  });
});

describe("attemptsLabel", () => {
  it("is blank when the lesson has no check", () => {
    expect(attemptsLabel(null, false)).toBe("");
    expect(attemptsLabel(0, true)).toBe("0");
  });
});

describe("parseParentChildProgress", () => {
  it("reads viewed, status, attempts, and score", () => {
    const rows = parseParentChildProgress({
      child_id: "c1",
      lessons: [
        {
          lesson_id: "l1",
          title: "Fractions",
          learning_objective: "Add fractions",
          key_summary: "Same denominator",
          class_name: "Class 1",
          subject_name: "Maths",
          viewed: true,
          viewed_at: "2026-12-01T10:00:00Z",
          has_check: true,
          attempts_used: 2,
          best_score_percent: 100,
          status: "completed",
        },
      ],
    });
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({
      lessonId: "l1",
      viewed: true,
      attemptsUsed: 2,
      bestScorePercent: 100,
      status: "completed",
    });
  });
});

describe("parseTeacherLessonCheckProgress", () => {
  it("reads enrolled student rows", () => {
    const rows = parseTeacherLessonCheckProgress({
      students: [
        {
          student_id: "s1",
          student_name: "Ama",
          login_handle: "pilot-s-1",
          viewed: false,
          viewed_at: null,
          has_check: true,
          attempts_used: 0,
          best_score_percent: null,
          status: "not_started",
          needs_support: false,
        },
      ],
    });
    expect(rows[0]?.status).toBe("not_started");
    expect(rows[0]?.loginHandle).toBe("pilot-s-1");
  });
});

describe("parseSchoolAdminProgress", () => {
  it("reads filterable lesson and student rows", () => {
    const rows = parseSchoolAdminProgress({
      rows: [
        {
          class_id: "c1",
          class_name: "Class 1",
          subject_id: "sub1",
          subject_name: "Maths",
          term_id: "t1",
          term_name: "Term 1",
          lesson_id: "l1",
          lesson_title: "Plain lesson",
          learning_objective: null,
          student_id: "s1",
          student_name: "Ama",
          login_handle: "pilot-s-1",
          viewed: true,
          viewed_at: "2026-12-01T10:00:00Z",
          has_check: false,
          attempts_used: null,
          best_score_percent: null,
          status: "completed",
          needs_support: false,
        },
      ],
    });
    expect(rows[0]).toMatchObject({
      lessonTitle: "Plain lesson",
      status: "completed",
      hasCheck: false,
    });
  });
});
