"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { publishAssessment } from "@/lib/queries/assessments";
import { alertError, buttonPrimary } from "@/lib/ui/styles";

export function PublishAssessmentButton({
  assessmentId,
  className,
}: {
  assessmentId: string;
  className?: string;
}) {
  const router = useRouter();
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);

  async function onPublish() {
    setError(null);
    setPending(true);
    const result = await publishAssessment(assessmentId);
    setPending(false);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    router.refresh();
  }

  return (
    <div className={className}>
      {error ? <p className={`${alertError} mb-2`}>{error}</p> : null}
      <button
        type="button"
        disabled={pending}
        className={buttonPrimary}
        onClick={() => void onPublish()}
      >
        {pending ? "Publishing…" : "Publish"}
      </button>
    </div>
  );
}
