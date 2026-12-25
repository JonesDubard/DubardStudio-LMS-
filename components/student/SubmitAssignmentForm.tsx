"use client";

import { useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import { submitAssignment } from "@/lib/queries/assessments";
import { uploadFileViaSignedUrl } from "@/lib/uploads/browser-upload";
import { alertError, buttonPrimary, fieldControl, fieldLabel, surfaceCard } from "@/lib/ui/styles";

export function SubmitAssignmentForm({
  assessmentId,
  mode = "hand-in",
}: {
  assessmentId: string;
  mode?: "hand-in" | "attach";
}) {
  const router = useRouter();
  const [text, setText] = useState("");
  const [file, setFile] = useState<File | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);
  const [status, setStatus] = useState<string | null>(null);

  async function onSubmit(event: FormEvent) {
    event.preventDefault();
    setError(null);
    setStatus(null);
    setPending(true);

    let fileId: string | null = null;
    if (file && file.size > 0) {
      setStatus("Uploading file…");
      const uploaded = await uploadFileViaSignedUrl(
        file,
        { kind: "submission", assessmentId },
        (step) => {
          if (step === "requesting") setStatus("Preparing upload…");
          else if (step === "uploading") setStatus("Uploading file…");
          else if (step === "completing") setStatus("Saving file…");
        },
      );
      if (!uploaded.ok) {
        setPending(false);
        setStatus(null);
        setError(uploaded.error);
        return;
      }
      fileId = uploaded.result.fileId ?? null;
      if (!fileId) {
        setPending(false);
        setStatus(null);
        setError("The file was not saved. Try again.");
        return;
      }
    }

    setStatus(mode === "attach" ? "Attaching…" : "Handing in…");
    const result = await submitAssignment(
      assessmentId,
      mode === "attach" ? "" : text,
      fileId,
    );
    setPending(false);
    setStatus(null);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    setFile(null);
    setText("");
    router.refresh();
  }

  return (
    <form className={`space-y-4 p-5 ${surfaceCard}`} onSubmit={onSubmit}>
      {error ? (
        <p className={alertError}>{error}</p>
      ) : null}
      {status ? (
        <p role="status" className="text-sm text-ink-secondary">
          {status}
        </p>
      ) : null}
      {mode === "hand-in" ? (
        <>
          <label className={fieldLabel} htmlFor="answer">
            Your answer
          </label>
          <textarea
            id="answer"
            rows={6}
            value={text}
            onChange={(event) => setText(event.target.value)}
            className={fieldControl}
          />
        </>
      ) : (
        <p className="text-sm text-ink-secondary">
          Add a file to the work you already handed in.
        </p>
      )}
      <div>
        <label className={fieldLabel} htmlFor="submission-file">
          {mode === "attach" ? "File" : "File (optional)"}
        </label>
        <input
          id="submission-file"
          type="file"
          accept=".pdf,.doc,.docx,.jpg,.jpeg,.png,.webp"
          className="mt-1 block w-full text-sm text-ink-secondary file:mr-3 file:rounded-md file:border file:border-line file:bg-surface file:px-3 file:py-2 file:text-sm file:font-medium file:text-ink"
          onChange={(event) => setFile(event.target.files?.[0] ?? null)}
        />
        <p className="mt-1 text-sm text-ink-secondary">
          PDF, Word, JPEG, PNG, or WebP. Under 10 MB.
        </p>
      </div>
      <button
        type="submit"
        disabled={pending}
        className={`${buttonPrimary} min-h-12 w-full`}
      >
        {pending
          ? status ?? "Working…"
          : mode === "attach"
            ? "Attach file"
            : "Hand in"}
      </button>
    </form>
  );
}
