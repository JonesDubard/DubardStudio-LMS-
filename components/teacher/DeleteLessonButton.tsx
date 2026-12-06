"use client";

import { useEffect, useState } from "react";
import { Trash2 } from "lucide-react";
import { useRouter } from "next/navigation";
import { deleteLesson } from "@/app/teacher/lessons/actions";
import {
  alertError,
  buttonPrimary,
  buttonSecondary,
} from "@/lib/ui/styles";

export function DeleteLessonButton({
  lessonId,
  lessonTitle,
}: {
  lessonId: string;
  lessonTitle: string;
}) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (!open) return;
    function onKey(event: KeyboardEvent) {
      if (event.key === "Escape" && !pending) setOpen(false);
    }
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [open, pending]);

  async function onConfirm() {
    setPending(true);
    setError(null);
    const result = await deleteLesson(lessonId);
    setPending(false);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    setOpen(false);
    router.refresh();
  }

  return (
    <>
      <button
        type="button"
        className="inline-flex h-9 w-9 items-center justify-center rounded-lg text-ink-muted transition-colors hover:bg-danger-subtle hover:text-danger focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-danger-border"
        onClick={() => {
          setError(null);
          setOpen(true);
        }}
        aria-label={`Delete ${lessonTitle}`}
        title="Delete"
      >
        <Trash2 size={16} aria-hidden />
      </button>

      {open ? (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-overlay p-4">
          <div
            role="dialog"
            aria-modal="true"
            aria-labelledby={`delete-lesson-${lessonId}`}
            className="w-full max-w-md rounded-2xl border border-slate-200 bg-white p-6 shadow-xl"
          >
            <h2
              id={`delete-lesson-${lessonId}`}
              className="text-lg font-bold tracking-tight text-product-navy"
            >
              Delete lesson
            </h2>
            <p className="mt-3 text-sm text-slate-500">
              Are you sure you want to delete this lesson? This cannot be undone.
            </p>
            {error ? <p className={`mt-3 ${alertError}`}>{error}</p> : null}
            <div className="mt-5 flex justify-end gap-2">
              <button
                type="button"
                className={buttonSecondary}
                disabled={pending}
                onClick={() => setOpen(false)}
              >
                Cancel
              </button>
              <button
                type="button"
                className={buttonPrimary}
                disabled={pending}
                onClick={() => void onConfirm()}
              >
                {pending ? "Deleting..." : "Delete"}
              </button>
            </div>
          </div>
        </div>
      ) : null}
    </>
  );
}
