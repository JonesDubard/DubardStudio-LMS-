"use client";

import { useEffect, useMemo, useState } from "react";
import {
  LESSON_CHECK_OFFLINE,
  LESSON_CHECK_PRACTICE_NOTE,
} from "@/lib/lessons/check-copy";
import {
  answersComplete,
  attemptLabel,
  formatCheckScore,
  formatCorrectAnswer,
  formatStudentAnswer,
  latestStudentAnswer,
  parseStudentCheckSubmit,
  parseStudentLessonCheck,
  type StudentCheckAnswer,
  type StudentCheckRevealQuestion,
  type StudentCheckSubmitResult,
  type StudentLessonCheck,
} from "@/lib/lessons/student-check";
import { createClient } from "@/lib/supabase/client";
import {
  alertError,
  buttonPrimary,
  fieldControl,
  fieldLabel,
  surfaceCard,
} from "@/lib/ui/styles";

type ActiveCheck = Extract<StudentLessonCheck, { has_check: true }>;

function isBrowserOffline(): boolean {
  return typeof navigator !== "undefined" && navigator.onLine === false;
}

function selectedOption(answer: StudentCheckAnswer | undefined): number | null {
  return answer && "option_index" in answer ? answer.option_index : null;
}

function typedAnswer(answer: StudentCheckAnswer | undefined): string {
  return answer && "text" in answer ? answer.text : "";
}

function submitErrorMessage(message: string): string {
  const text = message.toLowerCase();
  if (text.includes("fetch") || text.includes("network") || text.includes("offline")) {
    return LESSON_CHECK_OFFLINE;
  }
  if (text.includes("invalid_answers")) return "Answer every question, then submit.";
  if (text.includes("no_attempts_remaining")) return "Both attempts are already submitted.";
  if (text.includes("duplicate_submit")) return "This attempt was already saved.";
  if (text.includes("not_found")) return "This Lesson Check is not available.";
  return "The Lesson Check was not submitted. Try again.";
}

export function LessonCheckPanel({
  lessonId,
  initial,
  loadError,
}: {
  lessonId: string;
  initial: StudentLessonCheck | null;
  loadError: string | null;
}) {
  const [offline, setOffline] = useState(false);
  const [check, setCheck] = useState<ActiveCheck | null>(
    initial?.has_check ? initial : null,
  );
  const [answers, setAnswers] = useState<Record<string, StudentCheckAnswer>>({});
  const [pending, setPending] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [result, setResult] = useState<StudentCheckSubmitResult | null>(null);
  const [retrying, setRetrying] = useState(false);

  useEffect(() => {
    setOffline(isBrowserOffline());
    function onOnline() {
      setOffline(false);
    }
    function onOffline() {
      setOffline(true);
    }
    window.addEventListener("online", onOnline);
    window.addEventListener("offline", onOffline);
    return () => {
      window.removeEventListener("online", onOnline);
      window.removeEventListener("offline", onOffline);
    };
  }, []);

  const takingAttempt = useMemo(() => {
    if (!check) return 1;
    return Math.min(check.attempts_used + 1, 2);
  }, [check]);

  const exhausted = Boolean(result?.is_final || (check && check.attempts_used >= 2));
  const showAttemptOneResult =
    Boolean(check) &&
    !exhausted &&
    !retrying &&
    Boolean((result && !result.is_final) || check?.attempts_used === 1);
  const showForm = Boolean(check) && !exhausted && !showAttemptOneResult;

  const reveal =
    result?.is_final ? result.reveal : check && check.attempts_used >= 2 ? check.reveal : null;
  const showReveal = Boolean(reveal && reveal.length > 0);

  const canSubmit = Boolean(check) && answersComplete(check!.questions, answers) && !pending;

  async function refreshCheck() {
    const supabase = createClient();
    const loaded = await supabase.rpc("get_student_lesson_check", {
      p_lesson_id: lessonId,
    });
    if (loaded.error) return;
    const parsed = parseStudentLessonCheck(loaded.data);
    if (parsed?.has_check) setCheck(parsed);
  }

  async function onSubmit() {
    if (!check || !canSubmit || pending) return;
    if (isBrowserOffline()) {
      setOffline(true);
      setError(LESSON_CHECK_OFFLINE);
      return;
    }
    setPending(true);
    setError(null);
    try {
      const supabase = createClient();
      const payload = check.questions.map((question) => answers[question.id]);
      const submitted = await supabase.rpc("submit_lesson_check_attempt", {
        p_lesson_id: lessonId,
        p_answers: payload,
      });
      if (submitted.error) {
        setError(submitErrorMessage(submitted.error.message));
        if (submitted.error.message.toLowerCase().includes("duplicate_submit") ||
            submitted.error.message.toLowerCase().includes("no_attempts_remaining")) {
          await refreshCheck();
        }
        return;
      }
      const parsed = parseStudentCheckSubmit(submitted.data);
      if (!parsed) {
        setError("The Lesson Check was not submitted. Try again.");
        return;
      }
      setResult(parsed);
      setRetrying(false);
      setAnswers({});
      setCheck({
        ...check,
        attempts_used: parsed.attempt_number,
        attempts_remaining: parsed.attempts_remaining,
        best_score_percent: parsed.best_score_percent,
        reveal: parsed.reveal,
      });
    } catch {
      setError(
        isBrowserOffline()
          ? LESSON_CHECK_OFFLINE
          : "The Lesson Check was not submitted. Try again.",
      );
    } finally {
      setPending(false);
    }
  }

  if (offline || loadError === "offline") {
    return (
      <section className={`${surfaceCard} space-y-3 p-5`}>
        <h2 className="text-base font-semibold tracking-tight text-ink">Lesson Check</h2>
        <p className="text-sm text-ink-secondary">{LESSON_CHECK_PRACTICE_NOTE}</p>
        <p role="status" className="text-sm text-ink">
          {LESSON_CHECK_OFFLINE}
        </p>
      </section>
    );
  }

  if (loadError) {
    return (
      <section className={`${surfaceCard} space-y-3 p-5`}>
        <h2 className="text-base font-semibold tracking-tight text-ink">Lesson Check</h2>
        <p className="text-sm text-ink-secondary">{LESSON_CHECK_PRACTICE_NOTE}</p>
        <p role="alert" className={alertError}>
          The Lesson Check could not be loaded. Lesson reading is still available.
        </p>
      </section>
    );
  }

  if (!check) return null;

  const displayScore = result?.score_percent ?? check.best_score_percent;
  const displayBest = result?.best_score_percent ?? check.best_score_percent;

  return (
    <section className={`${surfaceCard} space-y-4 p-5`}>
      <div>
        <h2 className="text-base font-semibold tracking-tight text-ink">Lesson Check</h2>
        <p className="mt-2 text-sm text-ink-secondary">{LESSON_CHECK_PRACTICE_NOTE}</p>
      </div>

      {showReveal ? (
        <CompletedCheck
          check={check}
          reveal={reveal ?? []}
          score={displayScore}
          best={displayBest}
        />
      ) : showAttemptOneResult ? (
        <div className="space-y-3">
          <p className="text-sm text-ink">
            Score: {formatCheckScore(displayScore)}
          </p>
          {displayBest !== null ? (
            <p className="text-sm text-ink">Best score: {formatCheckScore(displayBest)}</p>
          ) : null}
          <p className="text-sm text-ink-secondary">1 attempt remaining</p>
          <button
            type="button"
            className={buttonPrimary}
            onClick={() => {
              setRetrying(true);
              setResult(null);
              setError(null);
            }}
          >
            Retry
          </button>
        </div>
      ) : showForm ? (
        <form
          className="space-y-5"
          onSubmit={(event) => {
            event.preventDefault();
            void onSubmit();
          }}
        >
          <p className="text-sm text-ink">{attemptLabel(takingAttempt)}</p>
          {check.best_score_percent !== null ? (
            <p className="text-sm text-ink-secondary">
              Best score: {formatCheckScore(check.best_score_percent)}
            </p>
          ) : null}
          <p className="text-sm text-ink-secondary">
            {check.attempts_remaining === 1
              ? "1 attempt remaining"
              : `${check.attempts_remaining} attempts remaining`}
          </p>
          {check.questions.map((question) => (
            <fieldset key={question.id} className="space-y-2" disabled={pending}>
              <legend className="text-sm font-semibold text-ink">
                {question.position}. {question.prompt}
              </legend>
              {question.question_type === "mcq" ? (
                <div className="space-y-2">
                  {(question.options ?? []).map((option, index) => (
                    <label key={`${question.id}-${index}`} className="flex items-center gap-2 text-sm">
                      <input
                        type="radio"
                        name={`check-${question.id}`}
                        checked={selectedOption(answers[question.id]) === index}
                        onChange={() =>
                          setAnswers((current) => ({
                            ...current,
                            [question.id]: {
                              question_id: question.id,
                              option_index: index,
                            },
                          }))
                        }
                      />
                      {option}
                    </label>
                  ))}
                </div>
              ) : (
                <div>
                  <label className={fieldLabel} htmlFor={`check-text-${question.id}`}>
                    Your answer
                  </label>
                  <input
                    id={`check-text-${question.id}`}
                    type="text"
                    className={fieldControl}
                    value={typedAnswer(answers[question.id])}
                    onChange={(event) =>
                      setAnswers((current) => ({
                        ...current,
                        [question.id]: {
                          question_id: question.id,
                          text: event.target.value,
                        },
                      }))
                    }
                  />
                </div>
              )}
            </fieldset>
          ))}
          {error ? (
            <p role="alert" className={alertError}>
              {error}
            </p>
          ) : null}
          <button type="submit" className={buttonPrimary} disabled={!canSubmit}>
            {pending ? "Submitting..." : "Submit"}
          </button>
        </form>
      ) : null}
    </section>
  );
}

function CompletedCheck({
  check,
  reveal,
  score,
  best,
}: {
  check: ActiveCheck;
  reveal: StudentCheckRevealQuestion[];
  score: number | null;
  best: number | null;
}) {
  return (
    <div className="space-y-4">
      <p className="text-sm text-ink">Final score: {formatCheckScore(score)}</p>
      <p className="text-sm text-ink">Best score: {formatCheckScore(best)}</p>
      <p className="text-sm text-ink-secondary">Attempt 2 of 2 (final)</p>
      <ol className="space-y-4">
        {check.questions.map((question) => {
          const row = reveal.find((item) => item.question_id === question.id);
          if (!row) return null;
          return (
            <li key={question.id} className="space-y-1 text-sm">
              <p className="font-semibold text-ink">
                {question.position}. {question.prompt}
              </p>
              <p className="text-ink-secondary">
                Your answer: {formatStudentAnswer(question, latestStudentAnswer(row))}
              </p>
              <p className="text-ink">
                Correct answer: {formatCorrectAnswer(question, row)}
              </p>
            </li>
          );
        })}
      </ol>
    </div>
  );
}
