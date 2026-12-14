import { describe, expect, it } from "vitest";
import {
  getStudentCourseLessons,
  groupStudentCourses,
  type StudentCourseRow,
} from "../../lib/queries/student";

function row(
  course: string,
  className: string,
  subject: string,
  term: string,
  lessons = 0,
  courseName: string | null = null,
): StudentCourseRow {
  return {
    course_id: course,
    course_name: courseName,
    class_id: `class-${className}`,
    class_name: className,
    subject_id: `subject-${subject}`,
    subject_name: subject,
    term_id: `term-${term}`,
    term_name: term,
    term_start: "2026-09-01",
    year_name: "2026/27",
    lesson_count: lessons,
  };
}

describe("groupStudentCourses", () => {
  it("sorts by class, subject and term, then groups (the database pages by id, in any order)", () => {
    const term2 = { ...row("c3", "7A", "Maths", "Term 2", 0), term_start: "2027-01-10" };
    const groups = groupStudentCourses([
      row("c4", "8B", "Science", "Term 1", 1, "Biology basics"),
      term2,
      row("c2", "7A", "Maths", "Term 1", 5),
      row("c1", "7A", "Art", "Term 1", 2),
    ]);
    expect(groups.map((g) => g.className)).toEqual(["7A", "8B"]);
    expect(groups[0].yearName).toBe("2026/27");
    expect(groups[0].subjects.map((s) => s.subjectName)).toEqual(["Art", "Maths"]);
    expect(groups[0].subjects[1].courses.map((c) => [c.id, c.termName, c.lessonCount])).toEqual([
      ["c2", "Term 1", 5],
      ["c3", "Term 2", 0],
    ]);
  });

  it("uses the course name when there is one, otherwise subject and term", () => {
    const groups = groupStudentCourses([
      row("c1", "7A", "Art", "Term 1"),
      row("c4", "8B", "Science", "Term 1", 1, "Biology basics"),
    ]);
    expect(groups[0].subjects[0].courses[0].name).toBe("Art · Term 1");
    expect(groups[1].subjects[0].courses[0].name).toBe("Biology basics");
  });

  it("gives no classes for no rows", () => {
    expect(groupStudentCourses([])).toEqual([]);
  });
});

const COURSE = "11111111-1111-4111-8111-111111111111";

const answer = {
  course: { course_id: COURSE, course_name: null, class_name: "7A", subject_name: "Maths", term_name: "Term 1" },
  lessons: [{ id: "l1", title: "Fractions", description: null, published_at: "2026-12-01T08:00:00Z" }],
  paging: { page_size: 20, next_cursor: "next" },
};

function fakeClient(reply: (args: Record<string, unknown>) => { data: unknown; error: { message: string } | null }) {
  const calls: Record<string, unknown>[] = [];
  return {
    calls,
    client: {
      rpc: async (fn: string, args: Record<string, unknown>) => {
        expect(fn).toBe("student_course_lessons");
        calls.push(args);
        return reply(args);
      },
    },
  };
}

describe("getStudentCourseLessons", () => {
  it("asks for 20 a page with the cursor and maps the answer", async () => {
    const { client, calls } = fakeClient(() => ({ data: answer, error: null }));
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    const page = await getStudentCourseLessons(client as any, COURSE, "abc");
    expect(calls).toEqual([{ p_course_id: COURSE, p_page_size: 20, p_cursor: "abc" }]);
    expect(page?.course).toEqual({
      id: COURSE,
      name: "Maths · Term 1",
      className: "7A",
      subjectName: "Maths",
      termName: "Term 1",
    });
    expect(page?.lessons).toEqual([
      { id: "l1", title: "Fractions", description: null, publishedAt: "2026-12-01T08:00:00Z" },
    ]);
    expect(page?.nextCursor).toBe("next");
  });

  it("returns null for a course that is not the student's, without asking for a bad id", async () => {
    const { client, calls } = fakeClient(() => ({ data: null, error: { message: "not_found: no such course" } }));
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    expect(await getStudentCourseLessons(client as any, COURSE)).toBeNull();
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    expect(await getStudentCourseLessons(client as any, "not-a-uuid")).toBeNull();
    expect(calls).toHaveLength(1);
  });

  it("falls back to the first page when the cursor in the address is not valid", async () => {
    const { client, calls } = fakeClient((args) =>
      args.p_cursor
        ? { data: null, error: { message: "invalid_cursor: cursor is not valid" } }
        : { data: answer, error: null },
    );
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    const page = await getStudentCourseLessons(client as any, COURSE, "edited");
    expect(calls.map((c) => c.p_cursor)).toEqual(["edited", null]);
    expect(page?.lessons).toHaveLength(1);
  });

  it("throws any other error, such as a caller who is not a student", async () => {
    const { client } = fakeClient(() => ({
      data: null,
      error: { message: "not_student: only a student of this school can do this" },
    }));
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    await expect(getStudentCourseLessons(client as any, COURSE)).rejects.toThrow("not_student");
  });
});
