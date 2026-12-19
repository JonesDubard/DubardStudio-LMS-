"use client";

import { useState, useTransition } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { Copy, Pencil } from "lucide-react";
import { DeleteLessonButton } from "@/components/teacher/DeleteLessonButton";
import { duplicateLesson } from "@/app/teacher/lessons/actions";

export type CopyTermOption = { id: string; label: string };

const iconButton =
  "inline-flex h-9 w-9 items-center justify-center rounded-lg text-ink-muted transition-colors hover:bg-slate-100 hover:text-product-navy focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-ring disabled:cursor-not-allowed disabled:opacity-40 disabled:hover:bg-transparent";

export function LessonRowActions({
  lessonId,
  lessonTitle,
  copyTerms = [],
}: {
  lessonId: string;
  lessonTitle: string;
  /** Terms where the teacher has a course for this lesson's class and subject, other than the lesson's own. */
  copyTerms?: CopyTermOption[];
}) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [termId, setTermId] = useState(copyTerms[0]?.id ?? "");
  const [error, setError] = useState<string | null>(null);
  const [pending, startTransition] = useTransition();

  function close() {
    if (pending) return;
    setOpen(false);
    setError(null);
  }

  function copy() {
    setError(null);
    startTransition(async () => {
      const result = await duplicateLesson(lessonId, { termId });
      if (!result.ok) {
        setError(result.error);
        return;
      }
      setOpen(false);
      router.push(`/teacher/lessons/${result.lessonId}`);
      router.refresh();
    });
  }

  return (
    <div className="flex flex-nowrap items-center gap-1">
      <Link
        href={`/teacher/lessons/${lessonId}`}
        className={iconButton}
        aria-label={`Edit ${lessonTitle}`}
        title="Edit"
      >
        <Pencil size={16} aria-hidden />
      </Link>
      <button
        type="button"
        className={iconButton}
        aria-label={`Copy ${lessonTitle} to another term`}
        title={
          copyTerms.length > 0
            ? "Copy to another term"
            : "No other term has a course for this class and subject"
        }
        disabled={copyTerms.length === 0}
        onClick={() => setOpen(true)}
      >
        <Copy size={16} aria-hidden />
      </button>
      <DeleteLessonButton lessonId={lessonId} lessonTitle={lessonTitle} />

      {open ? (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/40 p-4"
          role="dialog"
          aria-modal="true"
          aria-label={`Copy ${lessonTitle}`}
          onClick={close}
        >
          <div
            className="w-full max-w-sm space-y-4 rounded-xl bg-surface p-5 shadow-xl"
            onClick={(event) => event.stopPropagation()}
          >
            <div>
              <h2 className="text-base font-semibold">Copy to another term</h2>
              <p className="mt-1 break-words text-sm text-ink-secondary">
                {lessonTitle} and its materials become a new draft. The original stays as it is.
              </p>
            </div>
            <div>
              <label htmlFor={`copy-term-${lessonId}`} className="mb-1 block text-sm font-medium">
                Term
              </label>
              <select
                id={`copy-term-${lessonId}`}
                value={termId}
                onChange={(event) => setTermId(event.target.value)}
                className="w-full rounded-lg border border-line bg-surface px-3 py-2 text-sm"
                disabled={pending}
              >
                {copyTerms.map((term) => (
                  <option key={term.id} value={term.id}>
                    {term.label}
                  </option>
                ))}
              </select>
            </div>
            {error ? (
              <p role="alert" className="text-sm text-red-700">
                {error}
              </p>
            ) : null}
            <div className="flex justify-end gap-2">
              <button
                type="button"
                onClick={close}
                disabled={pending}
                className="rounded-lg border border-line px-3 py-2 text-sm"
              >
                Cancel
              </button>
              <button
                type="button"
                onClick={copy}
                disabled={pending || !termId}
                className="rounded-lg bg-product-navy px-3 py-2 text-sm font-medium text-white disabled:opacity-60"
              >
                {pending ? "Copying…" : "Copy"}
              </button>
            </div>
          </div>
        </div>
      ) : null}
    </div>
  );
}