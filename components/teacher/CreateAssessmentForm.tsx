"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import {
  createAssessment,
  updateAssessment,
} from "@/lib/queries/assessments";
import type { AssessmentType } from "@/lib/types/assessments";
import {
  alertError,
  buttonPrimary,
  buttonSecondary,
  fieldControl,
  fieldLabel,
  surfaceCard,
} from "@/lib/ui/styles";

const fieldClass = fieldControl;

function toDatetimeLocal(iso: string | null | undefined): string {
  if (!iso) return "";
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return "";
  const pad = (value: number) => String(value).padStart(2, "0");
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}T${pad(date.getHours())}:${pad(date.getMinutes())}`;
}

export function CreateAssessmentForm({
  mode = "create",
  lessonId,
  assessmentId,
  initial,
}: {
  mode?: "create" | "edit";
  lessonId?: string;
  assessmentId?: string;
  initial?: {
    title: string;
    type: AssessmentType;
    dueDate: string | null;
    assessedOn: string | null;
    maxScore: number | null;
    instructions: string | null;
  };
}) {
  const router = useRouter();
  const [title, setTitle] = useState(initial?.title ?? "");
  const [type] = useState<AssessmentType>(initial?.type ?? "assignment");
  const [createType, setCreateType] = useState<AssessmentType>("assignment");
  const [dueDate, setDueDate] = useState(toDatetimeLocal(initial?.dueDate));
  const [assessedOn, setAssessedOn] = useState(initial?.assessedOn ?? "");
  const [maxScore, setMaxScore] = useState(
    initial?.maxScore === null || initial?.maxScore === undefined
      ? ""
      : String(initial.maxScore),
  );
  const [instructions, setInstructions] = useState(initial?.instructions ?? "");
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);

  const activeType = mode === "edit" ? type : createType;

  async function saveCreate(publish: boolean) {
    if (!lessonId) {
      setError("This lesson is not available.");
      return;
    }
    setError(null);
    setPending(true);
    const result = await createAssessment({
      lessonId,
      title,
      type: createType,
      dueDate,
      assessedOn: createType === "assignment" ? "" : assessedOn,
      maxScore,
      instructions,
      publish,
    });
    setPending(false);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    router.push(`/teacher/assessments/${result.id}/submissions`);
    router.refresh();
  }

  async function saveEdit() {
    if (!assessmentId) {
      setError("That assessment is not available.");
      return;
    }
    setError(null);
    setNotice(null);
    setPending(true);
    const result = await updateAssessment(assessmentId, {
      title,
      type,
      dueDate,
      assessedOn: type === "assignment" ? "" : assessedOn,
      maxScore,
      instructions,
    });
    setPending(false);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    setNotice("Assessment updated.");
    router.refresh();
  }

  return (
    <form
      className={`space-y-6 p-6 ${surfaceCard}`}
      onSubmit={(event) => {
        event.preventDefault();
        if (mode === "edit") {
          void saveEdit();
          return;
        }
        void saveCreate(false);
      }}
    >
      {error ? <p className={alertError}>{error}</p> : null}
      {notice ? (
        <p role="status" className="text-sm text-ink-secondary">
          {notice}
        </p>
      ) : null}

      <section className="space-y-5">
        <h2 className="text-base font-semibold tracking-tight text-ink">Details</h2>
        <div>
          <label className={fieldLabel} htmlFor="assessment-title">
            Title
          </label>
          <input
            id="assessment-title"
            className={fieldClass}
            value={title}
            onChange={(event) => setTitle(event.target.value)}
            required
          />
        </div>

        <div>
          <label className={fieldLabel} htmlFor="assessment-type">
            Type
          </label>
          {mode === "edit" ? (
            <input
              id="assessment-type"
              className={`${fieldClass} bg-surface-muted capitalize text-ink-secondary`}
              value={type}
              readOnly
            />
          ) : (
            <select
              id="assessment-type"
              className={fieldClass}
              value={createType}
              onChange={(event) =>
                setCreateType(event.target.value as AssessmentType)
              }
            >
              <option value="assignment">Assignment</option>
              <option value="quiz">Quiz</option>
              <option value="test">Test</option>
              <option value="exam">Exam</option>
            </select>
          )}
          {mode === "edit" ? (
            <p className="mt-1.5 text-xs text-ink-muted">
              Type cannot be changed after creation.
            </p>
          ) : null}
        </div>
      </section>

      <section className="space-y-5">
        <h2 className="text-base font-semibold tracking-tight text-ink">Scoring</h2>
        <div>
          <label className={fieldLabel} htmlFor="assessment-due">
            Due date
          </label>
          <input
            id="assessment-due"
            className={fieldClass}
            type="datetime-local"
            value={dueDate}
            onChange={(event) => setDueDate(event.target.value)}
          />
        </div>

        {activeType !== "assignment" ? (
          <div>
            <label className={fieldLabel} htmlFor="assessment-assessed-on">
              Date done in class (optional)
            </label>
            <input
              id="assessment-assessed-on"
              className={fieldClass}
              type="date"
              value={assessedOn}
              onChange={(event) => setAssessedOn(event.target.value)}
            />
            <p className="mt-1.5 text-xs text-ink-muted">
              The day students sat this {activeType} on paper.
            </p>
          </div>
        ) : null}

        <div>
          <label className={fieldLabel} htmlFor="assessment-max">
            Max score{activeType === "assignment" ? " (optional)" : ""}
          </label>
          <input
            id="assessment-max"
            className={fieldClass}
            inputMode="decimal"
            value={maxScore}
            onChange={(event) => setMaxScore(event.target.value)}
            required={activeType !== "assignment"}
          />
        </div>

        <div>
          <label className={fieldLabel} htmlFor="assessment-instructions">
            Instructions (optional)
          </label>
          <textarea
            id="assessment-instructions"
            className={fieldClass}
            rows={4}
            maxLength={2000}
            value={instructions}
            onChange={(event) => setInstructions(event.target.value)}
          />
          <p className="mt-1.5 text-xs text-ink-muted">
            Shown to students on the assignment page.
          </p>
        </div>
      </section>

      <div className="flex flex-wrap gap-3">
        {mode === "edit" ? (
          <button type="submit" disabled={pending} className={buttonPrimary}>
            {pending ? "Saving..." : "Save changes"}
          </button>
        ) : (
          <>
            <button type="submit" disabled={pending} className={buttonSecondary}>
              Save as Draft
            </button>
            <button
              type="button"
              disabled={pending}
              className={buttonPrimary}
              onClick={() => void saveCreate(true)}
            >
              Publish
            </button>
          </>
        )}
      </div>
    </form>
  );
}
