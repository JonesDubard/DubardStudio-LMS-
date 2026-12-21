import { Award } from "lucide-react";
import { EmptyState } from "@/components/shared/EmptyState";

export type ReportCardAttendance = {
  present: number;
  late: number;
  absent: number;
  total: number;
  percentage: number;
};

type ReportCardViewProps = {
  schoolName: string;
  schoolLogoUrl: string | null;
  termName: string;
  academicYearName: string;
  studentName: string;
  className: string;
  subjects: { subject: string; percentage: number; letterGrade: string }[];
  aggregatePercentage: number | null;
  aggregateLetterGrade: string | null;
  totalScore: number;
  totalMaxScore: number;
  attendance: ReportCardAttendance | null;
  noGradesCopy: string;
};

export function ReportCardView({
  schoolName,
  schoolLogoUrl,
  termName,
  academicYearName,
  studentName,
  className,
  subjects,
  aggregatePercentage,
  aggregateLetterGrade,
  totalScore,
  totalMaxScore,
  attendance,
  noGradesCopy,
}: ReportCardViewProps) {
  return (
    <article className="space-y-5 rounded-2xl border border-slate-200 bg-white p-5 shadow-card md:p-6">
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
            <p className="mt-0.5 text-sm font-medium text-white/90">Report Card</p>
            <p className="mt-0.5 text-xs text-white/80">
              {termName}
              {academicYearName ? ` · ${academicYearName}` : ""}
            </p>
          </div>
        </div>
      </header>

      <div>
        <p className="font-mono text-[10px] font-semibold uppercase tracking-[0.08em] text-brand-primary">
          Student
        </p>
        <h2 className="mt-1 text-xl font-bold tracking-tight text-product-navy">
          {studentName}
        </h2>
        <p className="mt-0.5 text-sm text-ink-secondary">{className}</p>
      </div>

      {subjects.length === 0 ? (
        <EmptyState icon={Award} title={noGradesCopy} />
      ) : (
        <>
          <section className="space-y-2">
            <h3 className="text-sm font-bold text-product-navy">Subjects</h3>
            <div className="overflow-x-auto rounded-xl border border-slate-200">
              <table className="w-full border-collapse text-sm">
                <thead className="bg-slate-50 text-left">
                  <tr>
                    <th className="px-3 py-2 text-xs font-semibold uppercase tracking-wider text-slate-500">
                      Subject
                    </th>
                    <th className="px-3 py-2 text-xs font-semibold uppercase tracking-wider text-slate-500">
                      Percentage
                    </th>
                    <th className="px-3 py-2 text-xs font-semibold uppercase tracking-wider text-slate-500">
                      Letter Grade
                    </th>
                  </tr>
                </thead>
                <tbody>
                  {subjects.map((row) => (
                    <tr key={row.subject} className="border-t border-slate-200">
                      <td className="px-3 py-2 font-semibold text-product-navy">
                        {row.subject}
                      </td>
                      <td className="px-3 py-2 text-ink">{row.percentage}%</td>
                      <td className="px-3 py-2 font-semibold text-product-navy">
                        {row.letterGrade}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </section>

          <footer className="rounded-2xl border border-slate-200 bg-slate-50 px-4 py-3">
            <p className="font-mono text-[10px] font-semibold uppercase tracking-[0.08em] text-slate-500">
              Total aggregate
            </p>
            <div className="mt-1 flex items-baseline gap-3">
              <p className="text-3xl font-bold tracking-tight text-product-navy">
                {aggregatePercentage !== null ? `${aggregatePercentage}%` : "—"}
              </p>
              {aggregateLetterGrade ? (
                <span className="inline-flex items-center rounded-full border border-slate-200 bg-white px-2.5 py-0.5 text-sm font-bold text-product-navy">
                  {aggregateLetterGrade}
                </span>
              ) : null}
            </div>
            {totalMaxScore > 0 ? (
              <p className="mt-1 text-xs text-ink-secondary">
                {totalScore} / {totalMaxScore} points
              </p>
            ) : null}
          </footer>
        </>
      )}

      <section className="space-y-1">
        <h3 className="text-sm font-bold text-product-navy">Attendance</h3>
        {attendance !== null && attendance.total > 0 ? (
          <p className="text-sm text-ink">
            Attendance: {attendance.present} present, {attendance.absent} absent,{" "}
            {attendance.late} late ({attendance.percentage}%)
          </p>
        ) : (
          <p className="text-sm text-ink-secondary">
            No attendance recorded yet for this term
          </p>
        )}
      </section>

      <p className="border-t border-slate-100 pt-4 text-xs text-ink-secondary">
        For a printed copy, contact your school administrator.
      </p>
    </article>
  );
}
