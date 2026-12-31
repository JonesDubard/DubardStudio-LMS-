"use client";

import { Trash2 } from "lucide-react";
import { useRouter } from "next/navigation";
import { useState } from "react";
import {
  deleteLessonCheck,
  saveLessonCheck,
} from "@/app/teacher/lessons/check-actions";
import {
  LESSON_CHECK_LOCKED,
  LESSON_CHECK_PRACTICE_NOTE,
} from "@/lib/lessons/check-copy";
import {
  MAX_LESSON_CHECK_QUESTIONS,
  MAX_MCQ_OPTIONS,
  MIN_MCQ_OPTIONS,
  type LessonCheckQuestionInput,
} from "@/lib/lessons/check-schema";
import type { TeacherLessonCheck } from "@/lib/queries/lesson-checks";
import {
  alertError,
  buttonPrimary,
  buttonSecondary,
  fieldControl,
  fieldError,
  fieldLabel,
  surfaceCard,
} from "@/lib/ui/styles";

type DraftQuestion =
  | {
      key: string;
      question_type: "mcq";
      prompt: string;
      options: string[];
      correct_option_index: number;
    }
  | {
      key: string;
      question_type: "short_text";
      prompt: string;
      accepted_answers: string[];
    };

function newKey(): string {
  return `${Date.now()}-${Math.random().toString(16).slice(2)}`;
}

function fromSaved(questions: LessonCheckQuestionInput[]): DraftQuestion[] {
  return questions.map((question, index) => {
    if (question.question_type === "mcq") {
      return {
        key: `saved-${index}`,
        question_type: "mcq",
        prompt: question.prompt,
        options: [...question.options],
        correct_option_index: question.correct_option_index,
      };
    }
    return {
      key: `saved-${index}`,
      question_type: "short_text",
      prompt: question.prompt,
      accepted_answers: [...question.accepted_answers],
    };
  });
}

function emptyMcq(): DraftQuestion {
  return {
    key: newKey(),
    question_type: "mcq",
    prompt: "",
    options: ["", ""],
    correct_option_index: 0,
  };
}

function emptyShortText(): DraftQuestion {
  return {
    key: newKey(),
    question_type: "short_text",
    prompt: "",
    accepted_answers: [""],
  };
}

function toInput(questions: DraftQuestion[]): LessonCheckQuestionInput[] {
  return questions.map((question) => {
    if (question.question_type === "mcq") {
      return {
        question_type: "mcq",
        prompt: question.prompt,
        options: question.options,
        correct_option_index: question.correct_option_index,
      };
    }
    return {
      question_type: "short_text",
      prompt: question.prompt,
      accepted_answers: question.accepted_answers.filter(
        (answer) => answer.trim().length > 0,
      ),
    };
  });
}

export function LessonCheckEditor({
  lessonId,
  initial,
  canManage,
}: {
  lessonId: string;
  initial: TeacherLessonCheck;
  canManage: boolean;
}) {
  const router = useRouter();
  const [questions, setQuestions] = useState<DraftQuestion[]>(() =>
    fromSaved(initial.questions),
  );
  const [error, setError] = useState<string | null>(null);
  const [saved, setSaved] = useState(false);
  const [pending, setPending] = useState(false);
  const locked = initial.locked;
  const hasCheck = Boolean(initial.checkId) && initial.questions.length > 0;

  function updateQuestion(key: string, next: DraftQuestion) {
    setQuestions((current) =>
      current.map((question) => (question.key === key ? next : question)),
    );
    setSaved(false);
  }

  async function onSave() {
    setError(null);
    setSaved(false);
    setPending(true);
    const result = await saveLessonCheck({
      lessonId,
      questions: toInput(questions),
    });
    setPending(false);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    setSaved(true);
    router.refresh();
  }

  async function onDelete() {
    const warning = initial.hasAttempts
      ? "Students have already started this check. Deleting it will also remove their attempts. This cannot be undone."
      : "Delete this Lesson Check? This cannot be undone.";
    if (!window.confirm(warning)) return;
    setError(null);
    setSaved(false);
    setPending(true);
    const result = await deleteLessonCheck(lessonId);
    setPending(false);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    setQuestions([]);
    router.refresh();
  }

  return (
    <section className={`${surfaceCard} mt-6 p-6`}>
      <h2 className="text-lg font-semibold">Lesson Check</h2>
      <p className="mt-2 text-sm text-ink-secondary">{LESSON_CHECK_PRACTICE_NOTE}</p>

      {!canManage ? (
        <p className="mt-4 text-sm text-ink-secondary">
          Only the teacher who created this lesson can edit its Lesson Check.
        </p>
      ) : (
        <>
          {locked ? (
            <p role="status" className="mt-4 rounded-lg border border-line bg-surface-muted px-3 py-2 text-sm text-ink">
              {LESSON_CHECK_LOCKED}
            </p>
          ) : (
            <p className="mt-4 text-sm text-ink-secondary">
              Add 1 to 5 questions. A check with no questions is treated as no check.
            </p>
          )}

          {error ? (
            <p role="alert" className={`mt-4 ${alertError}`}>
              {error}
            </p>
          ) : null}
          {saved ? (
            <p
              role="status"
              className="mt-4 rounded-lg border border-success-border bg-success-subtle px-3 py-2 text-sm text-success"
            >
              Lesson Check saved.
            </p>
          ) : null}

          <div className="mt-5 space-y-5">
            {questions.map((question, index) => (
              <fieldset
                key={question.key}
                className="rounded-xl border border-line p-4"
                disabled={locked || pending}
              >
                <div className="flex items-start justify-between gap-3">
                  <legend className="text-sm font-semibold text-ink">
                    Question {index + 1}
                  </legend>
                  {!locked ? (
                    <button
                      type="button"
                      className="inline-flex h-9 w-9 items-center justify-center rounded-lg text-danger hover:bg-danger-subtle"
                      onClick={() =>
                        setQuestions((current) =>
                          current.filter((row) => row.key !== question.key),
                        )
                      }
                      aria-label={`Remove question ${index + 1}`}
                    >
                      <Trash2 size={16} aria-hidden />
                    </button>
                  ) : null}
                </div>

                <label className={`${fieldLabel} mt-3`} htmlFor={`check-prompt-${question.key}`}>
                  Prompt
                </label>
                <textarea
                  id={`check-prompt-${question.key}`}
                  rows={2}
                  className={fieldControl}
                  value={question.prompt}
                  onChange={(event) =>
                    updateQuestion(question.key, {
                      ...question,
                      prompt: event.target.value,
                    })
                  }
                />

                <p className="mt-3 text-xs font-medium uppercase tracking-wider text-slate-400">
                  {question.question_type === "mcq" ? "Multiple choice" : "Short text"}
                </p>

                {question.question_type === "mcq" ? (
                  <div className="mt-3 space-y-2">
                    {question.options.map((option, optionIndex) => (
                      <div key={`${question.key}-opt-${optionIndex}`} className="flex items-center gap-2">
                        <input
                          type="radio"
                          name={`correct-${question.key}`}
                          checked={question.correct_option_index === optionIndex}
                          onChange={() =>
                            updateQuestion(question.key, {
                              ...question,
                              correct_option_index: optionIndex,
                            })
                          }
                          aria-label={`Correct choice ${optionIndex + 1}`}
                        />
                        <input
                          type="text"
                          className={fieldControl}
                          value={option}
                          onChange={(event) => {
                            const options = [...question.options];
                            options[optionIndex] = event.target.value;
                            updateQuestion(question.key, { ...question, options });
                          }}
                          aria-label={`Choice ${optionIndex + 1}`}
                        />
                        {question.options.length > MIN_MCQ_OPTIONS ? (
                          <button
                            type="button"
                            className={buttonSecondary}
                            onClick={() => {
                              const options = question.options.filter(
                                (_, current) => current !== optionIndex,
                              );
                              const correct =
                                question.correct_option_index === optionIndex
                                  ? 0
                                  : question.correct_option_index > optionIndex
                                    ? question.correct_option_index - 1
                                    : question.correct_option_index;
                              updateQuestion(question.key, {
                                ...question,
                                options,
                                correct_option_index: correct,
                              });
                            }}
                          >
                            Remove
                          </button>
                        ) : null}
                      </div>
                    ))}
                    {question.options.length < MAX_MCQ_OPTIONS ? (
                      <button
                        type="button"
                        className={buttonSecondary}
                        onClick={() =>
                          updateQuestion(question.key, {
                            ...question,
                            options: [...question.options, ""],
                          })
                        }
                      >
                        Add choice
                      </button>
                    ) : null}
                  </div>
                ) : (
                  <div className="mt-3 space-y-2">
                    <p className={fieldLabel}>Accepted answers</p>
                    {question.accepted_answers.map((answer, answerIndex) => (
                      <div key={`${question.key}-ans-${answerIndex}`} className="flex items-center gap-2">
                        <input
                          type="text"
                          className={fieldControl}
                          value={answer}
                          onChange={(event) => {
                            const accepted_answers = [...question.accepted_answers];
                            accepted_answers[answerIndex] = event.target.value;
                            updateQuestion(question.key, {
                              ...question,
                              accepted_answers,
                            });
                          }}
                          aria-label={`Accepted answer ${answerIndex + 1}`}
                        />
                        {question.accepted_answers.length > 1 ? (
                          <button
                            type="button"
                            className={buttonSecondary}
                            onClick={() =>
                              updateQuestion(question.key, {
                                ...question,
                                accepted_answers: question.accepted_answers.filter(
                                  (_, current) => current !== answerIndex,
                                ),
                              })
                            }
                          >
                            Remove
                          </button>
                        ) : null}
                      </div>
                    ))}
                    <button
                      type="button"
                      className={buttonSecondary}
                      onClick={() =>
                        updateQuestion(question.key, {
                          ...question,
                          accepted_answers: [...question.accepted_answers, ""],
                        })
                      }
                    >
                      Add accepted answer
                    </button>
                  </div>
                )}
              </fieldset>
            ))}
          </div>

          {!locked ? (
            <div className="mt-5 flex flex-wrap gap-3">
              <button
                type="button"
                className={buttonSecondary}
                disabled={pending || questions.length >= MAX_LESSON_CHECK_QUESTIONS}
                onClick={() => setQuestions((current) => [...current, emptyMcq()])}
              >
                Add multiple choice
              </button>
              <button
                type="button"
                className={buttonSecondary}
                disabled={pending || questions.length >= MAX_LESSON_CHECK_QUESTIONS}
                onClick={() =>
                  setQuestions((current) => [...current, emptyShortText()])
                }
              >
                Add short text
              </button>
            </div>
          ) : null}

          {questions.length === 0 ? (
            <p className={`mt-4 ${fieldError}`}>
              A Lesson Check needs 1 to 5 questions.
            </p>
          ) : null}

          <div className="mt-5 flex flex-wrap gap-3">
            {!locked ? (
              <button
                type="button"
                className={buttonPrimary}
                disabled={pending || questions.length === 0}
                onClick={() => void onSave()}
              >
                {pending ? "Saving..." : "Save Lesson Check"}
              </button>
            ) : null}
            {hasCheck || initial.checkId ? (
              <button
                type="button"
                className={buttonSecondary}
                disabled={pending}
                onClick={() => void onDelete()}
              >
                Delete Lesson Check
              </button>
            ) : null}
          </div>
        </>
      )}
    </section>
  );
}
