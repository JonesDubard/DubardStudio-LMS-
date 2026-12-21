"use client";

import { useRouter } from "next/navigation";
import type { ReportTermOption } from "@/lib/queries/reports";
import { fieldControl, fieldLabel } from "@/lib/ui/styles";

type ReportTermSelectProps = {
  terms: ReportTermOption[];
  selectedTermId: string;
  basePath: string;
  extraParams?: Record<string, string>;
};

export function ReportTermSelect({
  terms,
  selectedTermId,
  basePath,
  extraParams,
}: ReportTermSelectProps) {
  const router = useRouter();

  function handleChange(nextTermId: string) {
    const params = new URLSearchParams(extraParams);
    params.set("term", nextTermId);
    router.push(`${basePath}?${params.toString()}`);
  }

  return (
    <div className="max-w-xs">
      <label className={fieldLabel} htmlFor="report-term-select">
        Term
      </label>
      <select
        id="report-term-select"
        className={fieldControl}
        value={selectedTermId}
        onChange={(event) => handleChange(event.target.value)}
      >
        {terms.map((term) => {
          const yearSuffix = term.academicYearName
            ? ` · ${term.academicYearName}`
            : "";
          const currentSuffix = term.isCurrent ? " (Current)" : "";
          return (
            <option key={term.id} value={term.id}>
              {term.name}
              {yearSuffix}
              {currentSuffix}
            </option>
          );
        })}
      </select>
    </div>
  );
}
