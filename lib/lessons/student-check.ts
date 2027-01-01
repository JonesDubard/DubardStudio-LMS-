/** Student Lesson Check payload helpers. Students never read lesson_check_questions. */

export type StudentCheckQuestion = {
  id: string;
  position: number;
  prompt: string;
  question_type: "mcq" | "short_text";
  options: string[] | null;
};

export type StudentCheckAnswer =
  | { question_id: string; option_index: number }
  | { question_id: string; text: string };

export type StudentCheckRevealAttempt = {
  attempt_number: number;
  answer: StudentCheckAnswer | null;
};

export type StudentCheckRevealQuestion = {
  question_id: string;
  position: number;
  question_type: "mcq" | "short_text";
  correct_option_index: number | null;
  accepted_answers: string[] | null;
  attempts: StudentCheckRevealAttempt[];
};

export type StudentLessonCheck = {
  has_check: false;
} | {
  has_check: true;
  check_id: string;
  lesson_id: string;
  questions: StudentCheckQuestion[];
  attempts_used: number;
  attempts_remaining: number;
  best_score_percent: number | null;
  reveal: StudentCheckRevealQuestion[] | null;
};

export type StudentCheckSubmitResult = {
  attempt_number: number;
  correct_count: number;
  total_questions: number;
  score_percent: number;
  best_score_percent: number;
  attempts_remaining: number;
  is_final: boolean;
  reveal: StudentCheckRevealQuestion[] | null;
};

function isRecord(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

function asString(value: unknown): string | null {
  return typeof value === "string" ? value : null;
}

function asNumber(value: unknown): number | null {
  if (typeof value === "number" && Number.isFinite(value)) return value;
  if (typeof value === "string" && value.trim() !== "" && Number.isFinite(Number(value))) {
    return Number(value);
  }
  return null;
}

function asStringArray(value: unknown): string[] | null {
  if (!Array.isArray(value)) return null;
  const rows = value.filter((item): item is string => typeof item === "string");
  return rows.length === value.length ? rows : null;
}

function parseAnswer(value: unknown): StudentCheckAnswer | null {
  if (!isRecord(value)) return null;
  const questionId = asString(value.question_id);
  if (!questionId) return null;
  if (typeof value.option_index === "number") {
    return { question_id: questionId, option_index: value.option_index };
  }
  if (typeof value.text === "string") {
    return { question_id: questionId, text: value.text };
  }
  return { question_id: questionId, text: "" };
}

function parseReveal(value: unknown): StudentCheckRevealQuestion[] | null {
  if (value === null) return null;
  if (!Array.isArray(value)) return null;
  const rows: StudentCheckRevealQuestion[] = [];
  for (const item of value) {
    if (!isRecord(item)) return null;
    const questionId = asString(item.question_id);
    const position = asNumber(item.position);
    const questionType = item.question_type;
    if (!questionId || position === null) return null;
    if (questionType !== "mcq" && questionType !== "short_text") return null;
    const attempts: StudentCheckRevealAttempt[] = [];
    if (Array.isArray(item.attempts)) {
      for (const attempt of item.attempts) {
        if (!isRecord(attempt)) continue;
        const attemptNumber = asNumber(attempt.attempt_number);
        if (attemptNumber === null) continue;
        attempts.push({
          attempt_number: attemptNumber,
          answer: parseAnswer(attempt.answer),
        });
      }
    }
    rows.push({
      question_id: questionId,
      position,
      question_type: questionType,
      correct_option_index: asNumber(item.correct_option_index),
      accepted_answers: asStringArray(item.accepted_answers),
      attempts,
    });
  }
  return rows;
}

export function parseStudentLessonCheck(value: unknown): StudentLessonCheck | null {
  if (!isRecord(value)) return null;
  if (value.has_check === false) return { has_check: false };
  if (value.has_check !== true) return null;

  const checkId = asString(value.check_id);
  const lessonId = asString(value.lesson_id);
  const attemptsUsed = asNumber(value.attempts_used);
  const attemptsRemaining = asNumber(value.attempts_remaining);
  if (!checkId || !lessonId || attemptsUsed === null || attemptsRemaining === null) {
    return null;
  }
  if (!Array.isArray(value.questions)) return null;

  const questions: StudentCheckQuestion[] = [];
  for (const item of value.questions) {
    if (!isRecord(item)) return null;
    const id = asString(item.id);
    const position = asNumber(item.position);
    const prompt = asString(item.prompt);
    const questionType = item.question_type;
    if (!id || position === null || !prompt) return null;
    if (questionType !== "mcq" && questionType !== "short_text") return null;
    if ("correct_option_index" in item || "accepted_answers" in item) return null;
    questions.push({
      id,
      position,
      prompt,
      question_type: questionType,
      options: questionType === "mcq" ? asStringArray(item.options) : null,
    });
  }

  const reveal =
    attemptsUsed >= 2 ? parseReveal(value.reveal) : null;

  return {
    has_check: true,
    check_id: checkId,
    lesson_id: lessonId,
    questions,
    attempts_used: attemptsUsed,
    attempts_remaining: attemptsRemaining,
    best_score_percent: asNumber(value.best_score_percent),
    reveal,
  };
}

export function parseStudentCheckSubmit(value: unknown): StudentCheckSubmitResult | null {
  if (!isRecord(value)) return null;
  const attemptNumber = asNumber(value.attempt_number);
  const correctCount = asNumber(value.correct_count);
  const totalQuestions = asNumber(value.total_questions);
  const score = asNumber(value.score_percent);
  const best = asNumber(value.best_score_percent);
  const remaining = asNumber(value.attempts_remaining);
  if (
    attemptNumber === null ||
    correctCount === null ||
    totalQuestions === null ||
    score === null ||
    best === null ||
    remaining === null
  ) {
    return null;
  }
  const isFinal = value.is_final === true || attemptNumber >= 2;
  return {
    attempt_number: attemptNumber,
    correct_count: correctCount,
    total_questions: totalQuestions,
    score_percent: score,
    best_score_percent: best,
    attempts_remaining: remaining,
    is_final: isFinal,
    reveal: isFinal ? parseReveal(value.reveal) : null,
  };
}

export function answersComplete(
  questions: StudentCheckQuestion[],
  answers: Record<string, StudentCheckAnswer>,
): boolean {
  return questions.every((question) => {
    const answer = answers[question.id];
    if (!answer) return false;
    if (question.question_type === "mcq") {
      return "option_index" in answer && Number.isInteger(answer.option_index);
    }
    return "text" in answer && answer.text.trim().length > 0;
  });
}

export function formatCheckScore(value: number | null): string {
  if (value === null) return "";
  return `${Number(value.toFixed(2))}%`;
}

export function attemptLabel(attemptNumber: number): string {
  if (attemptNumber >= 2) return "Attempt 2 of 2 (final)";
  return "Attempt 1 of 2";
}

export function latestStudentAnswer(
  reveal: StudentCheckRevealQuestion,
): StudentCheckAnswer | null {
  const last = [...reveal.attempts].sort(
    (left, right) => right.attempt_number - left.attempt_number,
  )[0];
  return last?.answer ?? null;
}

export function formatStudentAnswer(
  question: StudentCheckQuestion,
  answer: StudentCheckAnswer | null,
): string {
  if (!answer) return "No answer";
  if (question.question_type === "mcq" && "option_index" in answer) {
    return question.options?.[answer.option_index] ?? `Choice ${answer.option_index + 1}`;
  }
  if ("text" in answer) return answer.text;
  return "No answer";
}

export function formatCorrectAnswer(
  question: StudentCheckQuestion,
  reveal: StudentCheckRevealQuestion,
): string {
  if (question.question_type === "mcq") {
    const index = reveal.correct_option_index;
    if (index === null) return "";
    return question.options?.[index] ?? `Choice ${index + 1}`;
  }
  return (reveal.accepted_answers ?? []).join(", ");
}
