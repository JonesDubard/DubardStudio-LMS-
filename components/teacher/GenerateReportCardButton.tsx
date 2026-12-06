"use client";

import { useState } from "react";
import { FileText } from "lucide-react";
import { buttonAccent } from "@/lib/ui/styles";

export function GenerateReportCardButton() {
  const [message, setMessage] = useState<string | null>(null);

  return (
    <div className="space-y-3">
      <button
        type="button"
        className={buttonAccent}
        onClick={() =>
          setMessage("Report card PDF generation is coming soon.")
        }
      >
        <FileText size={16} aria-hidden />
        Generate Report Card
      </button>
      {message ? (
        <p role="status" className="text-sm text-ink-secondary">
          {message}
        </p>
      ) : null}
    </div>
  );
}
