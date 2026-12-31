import { describe, expect, it } from "vitest";
import {
  LESSON_CHECK_CSV_COLUMNS,
  buildLessonCheckProgressCsv,
  escapeCsvCell,
  type AdminProgressRow,
} from "../../lib/lessons/progress";

const row: AdminProgressRow = {
  classId: "c1",
  className: "Class 1",
  subjectId: "sub1",
  subjectName: "Maths",
  termId: "t1",
  termName: "Term 1",
  lessonId: "l1",
  lessonTitle: "Fractions, part 1",
  learningObjective: "Add \"like\" fractions",
  studentId: "s1",
  studentName: "Ama\nCole",
  loginHandle: "pilot-s-1",
  viewed: true,
  viewedAt: "2026-12-01T10:00:00Z",
  hasCheck: true,
  attemptsUsed: 2,
  bestScorePercent: 100,
  status: "completed",
  needsSupport: false,
};

describe("escapeCsvCell", () => {
  it("quotes commas, quotes, and newlines", () => {
    expect(escapeCsvCell('Fractions, part 1')).toBe('"Fractions, part 1"');
    expect(escapeCsvCell('Add "like" fractions')).toBe('"Add ""like"" fractions"');
    expect(escapeCsvCell("Ama\nCole")).toBe('"Ama\nCole"');
  });

  it("prefixes formula-leading cells", () => {
    expect(escapeCsvCell("=1+1")).toBe("'=1+1");
    expect(escapeCsvCell("+cmd")).toBe("'+cmd");
    expect(escapeCsvCell("-2")).toBe("'-2");
    expect(escapeCsvCell("@sum")).toBe("'@sum");
  });
});

describe("buildLessonCheckProgressCsv", () => {
  it("uses the required column order and escaped values", () => {
    const csv = buildLessonCheckProgressCsv([
      {
        ...row,
        className: "=Class",
      },
    ]);
    expect(csv.startsWith(`${LESSON_CHECK_CSV_COLUMNS.join(",")}\r\n`)).toBe(true);
    expect(csv).toContain("'=Class");
    expect(csv).toContain('"Fractions, part 1"');
    expect(csv).toContain('"Add ""like"" fractions"');
    expect(csv).toContain('"Ama\nCole"');
  });
});
