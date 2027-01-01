import { describe, expect, it } from "vitest";
import {
  answersComplete,
  attemptLabel,
  formatCheckScore,
  parseStudentCheckSubmit,
  parseStudentLessonCheck,
} from "../../lib/lessons/student-check";

const questions = [
  {
    id: "q1",
    position: 1,
    prompt: "Which is one half?",
    question_type: "mcq" as const,
    options: ["1/2", "1/3"],
  },
  {
    id: "q2",
    position: 2,
    prompt: "Write one half.",
    question_type: "short_text" as const,
    options: null,
  },
];

describe("parseStudentLessonCheck", () => {
  it("drops a missing check", () => {
    expect(parseStudentLessonCheck({ has_check: false })).toEqual({ has_check: false });
  });

  it("hides reveal and answer keys before attempt 2", () => {
    const parsed = parseStudentLessonCheck({
      has_check: true,
      check_id: "c1",
      lesson_id: "l1",
      questions,
      attempts_used: 1,
      attempts_remaining: 1,
      best_score_percent: 50,
      reveal: [
        {
          question_id: "q1",
          position: 1,
          question_type: "mcq",
          correct_option_index: 0,
          accepted_answers: null,
          attempts: [],
        },
      ],
    });
    expect(parsed?.has_check).toBe(true);
    if (parsed?.has_check) {
      expect(parsed.reveal).toBeNull();
      expect(parsed.questions[0]).not.toHaveProperty("correct_option_index");
    }
  });

  it("keeps reveal after both attempts", () => {
    const parsed = parseStudentLessonCheck({
      has_check: true,
      check_id: "c1",
      lesson_id: "l1",
      questions,
      attempts_used: 2,
      attempts_remaining: 0,
      best_score_percent: 100,
      reveal: [
        {
          question_id: "q1",
          position: 1,
          question_type: "mcq",
          correct_option_index: 0,
          accepted_answers: null,
          attempts: [{ attempt_number: 2, answer: { question_id: "q1", option_index: 0 } }],
        },
      ],
    });
    expect(parsed?.has_check && parsed.reveal?.[0]?.correct_option_index).toBe(0);
  });
});

describe("parseStudentCheckSubmit", () => {
  it("does not keep a reveal payload on attempt 1", () => {
    const parsed = parseStudentCheckSubmit({
      attempt_number: 1,
      correct_count: 1,
      total_questions: 2,
      score_percent: 50,
      best_score_percent: 50,
      attempts_remaining: 1,
      is_final: false,
      reveal: [{ question_id: "q1", position: 1, question_type: "mcq", attempts: [] }],
    });
    expect(parsed?.reveal).toBeNull();
  });
});

describe("answersComplete", () => {
  it("requires every question", () => {
    expect(answersComplete(questions, {})).toBe(false);
    expect(
      answersComplete(questions, {
        q1: { question_id: "q1", option_index: 0 },
        q2: { question_id: "q2", text: "  " },
      }),
    ).toBe(false);
    expect(
      answersComplete(questions, {
        q1: { question_id: "q1", option_index: 0 },
        q2: { question_id: "q2", text: "1/2" },
      }),
    ).toBe(true);
  });
});

describe("attempt labels", () => {
  it("names the first and final attempts", () => {
    expect(attemptLabel(1)).toBe("Attempt 1 of 2");
    expect(attemptLabel(2)).toBe("Attempt 2 of 2 (final)");
    expect(formatCheckScore(50)).toBe("50%");
  });
});
