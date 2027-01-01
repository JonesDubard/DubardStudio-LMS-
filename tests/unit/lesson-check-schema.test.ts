import { describe, expect, it } from "vitest";
import { saveLessonCheckSchema } from "../../lib/lessons/check-schema";
import { lessonContentSchema } from "../../lib/lessons/schema";

const lessonId = "a5500000-0a55-4a55-8a55-000000000501";

describe("lessonContentSchema", () => {
  it("accepts optional Learning Objective and Key Summary", () => {
    const parsed = lessonContentSchema.parse({
      title: "Fractions",
      description: "Halves",
      learning_objective: "  Name a half  ",
      key_summary: "",
      is_reusable: false,
    });
    expect(parsed.learning_objective).toBe("Name a half");
    expect(parsed.key_summary).toBe("");
  });
});

describe("saveLessonCheckSchema", () => {
  it("requires 1 to 5 questions", () => {
    expect(
      saveLessonCheckSchema.safeParse({ lessonId, questions: [] }).success,
    ).toBe(false);
    expect(
      saveLessonCheckSchema.safeParse({
        lessonId,
        questions: [
          {
            question_type: "mcq",
            prompt: "Half of 2?",
            options: ["1", "2"],
            correct_option_index: 0,
          },
        ],
      }).success,
    ).toBe(true);
  });

  it("requires 2 to 6 choices and one correct index", () => {
    expect(
      saveLessonCheckSchema.safeParse({
        lessonId,
        questions: [
          {
            question_type: "mcq",
            prompt: "Half of 2?",
            options: ["1"],
            correct_option_index: 0,
          },
        ],
      }).success,
    ).toBe(false);
    expect(
      saveLessonCheckSchema.safeParse({
        lessonId,
        questions: [
          {
            question_type: "mcq",
            prompt: "Half of 2?",
            options: ["1", "2"],
            correct_option_index: 2,
          },
        ],
      }).success,
    ).toBe(false);
  });

  it("requires at least one accepted short-text answer", () => {
    expect(
      saveLessonCheckSchema.safeParse({
        lessonId,
        questions: [
          {
            question_type: "short_text",
            prompt: "Write one half.",
            accepted_answers: [],
          },
        ],
      }).success,
    ).toBe(false);
    expect(
      saveLessonCheckSchema.safeParse({
        lessonId,
        questions: [
          {
            question_type: "short_text",
            prompt: "Write one half.",
            accepted_answers: ["1/2"],
          },
        ],
      }).success,
    ).toBe(true);
  });
});
