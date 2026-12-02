import type { StudentReportData } from "@/lib/queries/reports";

type ReportCardPrintViewProps = {
  report: StudentReportData;
  schoolName: string;
  schoolLogoUrl: string | null;
};

export function ReportCardPrintView({
  report,
  schoolName,
  schoolLogoUrl,
}: ReportCardPrintViewProps) {
  const aggregateLabel =
    report.aggregatePercentage === null
      ? "—"
      : `${report.aggregatePercentage}%`;

  return (
    <div className="report-print-root space-y-5">
      <header className="overflow-hidden rounded-2xl bg-brand-primary text-white">
        <div className="flex items-center gap-4 px-5 py-4">
          {schoolLogoUrl ? (
            // eslint-disable-next-line @next/next/no-img-element
            <img
              src={schoolLogoUrl}
              alt={`${schoolName} logo`}
              className="h-14 w-14 rounded-xl bg-white object-contain p-1"
            />
          ) : (
            <div className="flex h-14 min-w-14 items-center justify-center rounded-xl bg-white/15 px-3 text-sm font-bold tracking-tight">
              {schoolName}
            </div>
          )}
          <div className="min-w-0">
            <p className="truncate text-lg font-bold tracking-tight">{schoolName}</p>
            <p className="mt-0.5 text-sm text-white/85">{report.termName}</p>
          </div>
        </div>
      </header>

      <div>
        <p className="font-mono text-[10px] font-semibold uppercase tracking-[0.08em] text-brand-primary">
          Student report card
        </p>
        <h3 className="mt-1 text-xl font-bold tracking-tight text-product-navy">
          {report.studentName}
        </h3>
        <p className="mt-1 text-sm text-ink-secondary">{report.className}</p>
      </div>

      <section className="rounded-2xl border border-slate-200 bg-slate-50 px-4 py-3">
        <p className="font-mono text-[10px] font-semibold uppercase tracking-[0.08em] text-slate-500">
          Total aggregate average
        </p>
        <p className="mt-1 text-3xl font-bold tracking-tight text-product-navy">
          {aggregateLabel}
        </p>
        {report.totalMaxScore > 0 ? (
          <p className="mt-1 text-xs text-ink-secondary">
            {report.totalScore} / {report.totalMaxScore} points
          </p>
        ) : (
          <p className="mt-1 text-xs text-ink-secondary">No scored assessments yet.</p>
        )}
      </section>

      <section className="space-y-2">
        <h4 className="text-sm font-bold text-product-navy">Attendance</h4>
        <p className="text-sm text-ink">
          {report.attendancePercentage}% present/late
          {report.attendanceTotal > 0
            ? ` (${report.attendancePresent} present, ${report.attendanceLate} late, ${report.attendanceAbsent} absent)`
            : " — no attendance recorded for this term"}
        </p>
      </section>

      <section className="space-y-2">
        <h4 className="text-sm font-bold text-product-navy">Score breakdown</h4>
        {report.grades.length === 0 ? (
          <p className="text-sm text-ink-secondary">
            No grades recorded for this term.
          </p>
        ) : (
          <div className="overflow-x-auto rounded-xl border border-slate-200">
            <table className="w-full border-collapse text-sm">
              <thead className="bg-slate-50 text-left">
                <tr>
                  <th className="px-3 py-2 text-xs font-semibold uppercase tracking-wider text-slate-500">
                    Subject
                  </th>
                  <th className="px-3 py-2 text-xs font-semibold uppercase tracking-wider text-slate-500">
                    Type
                  </th>
                  <th className="px-3 py-2 text-xs font-semibold uppercase tracking-wider text-slate-500">
                    Assessment
                  </th>
                  <th className="px-3 py-2 text-xs font-semibold uppercase tracking-wider text-slate-500">
                    Score
                  </th>
                </tr>
              </thead>
              <tbody>
                {report.grades.map((grade, index) => (
                  <tr
                    key={`${grade.subjectName}-${grade.assessmentTitle}-${index}`}
                    className="border-t border-slate-200"
                  >
                    <td className="px-3 py-2 text-ink">{grade.subjectName}</td>
                    <td className="px-3 py-2 capitalize text-ink-secondary">
                      {grade.assessmentType}
                    </td>
                    <td className="px-3 py-2 text-ink">{grade.assessmentTitle}</td>
                    <td className="px-3 py-2 font-semibold text-product-navy">
                      {grade.scoreLabel}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </div>
  );
}
