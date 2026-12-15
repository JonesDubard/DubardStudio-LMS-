import { describe, expect, it } from "vitest";
import { buildAdminOnboardingChecklist } from "../../lib/academic/onboarding-checklist";

const emptySetup = {
  currentYearName: null,
  currentTermName: null,
  classCount: 0,
  subjectCount: 0,
  courseCount: 0,
  teacherAssignmentCount: 0,
  activeStudentCount: 0,
};

describe("admin onboarding checklist", () => {
  it("starts at the year step and reports all steps incomplete", () => {
    const checklist = buildAdminOnboardingChecklist(emptySetup);

    expect(checklist.items.map((item) => item.id)).toEqual([
      "year",
      "term",
      "class",
      "subject",
      "course",
      "teacher",
      "student",
    ]);
    expect(checklist.completedCount).toBe(0);
    expect(checklist.nextStep?.href).toBe("/admin/academic/years");
  });

  it("marks the available setup complete and links to the next missing step", () => {
    const checklist = buildAdminOnboardingChecklist({
      ...emptySetup,
      currentYearName: "2026–2027",
      currentTermName: "Term 1",
      classCount: 2,
      subjectCount: 3,
      courseCount: 2,
    });

    expect(checklist.completedCount).toBe(5);
    expect(checklist.totalCount).toBe(7);
    expect(checklist.nextStep).toMatchObject({
      id: "teacher",
      href: "/admin/people/teachers",
    });
  });

  it("marks the checklist complete when all onboarding stages are present", () => {
    const checklist = buildAdminOnboardingChecklist({
      ...emptySetup,
      currentYearName: "2026–2027",
      currentTermName: "Term 1",
      classCount: 1,
      subjectCount: 1,
      courseCount: 1,
      teacherAssignmentCount: 1,
      activeStudentCount: 1,
    });

    expect(checklist.completedCount).toBe(7);
    expect(checklist.nextStep).toBeNull();
  });
});
