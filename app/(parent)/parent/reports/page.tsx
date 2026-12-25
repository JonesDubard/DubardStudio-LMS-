import type { Metadata } from "next";
import { Award } from "lucide-react";
import { ChildSwitcher, NoLinkedChildren } from "@/components/parent/ChildSwitcher";
import { ReportCardView } from "@/components/reports/ReportCardView";
import { ReportTermSelect } from "@/components/reports/ReportTermSelect";
import { EmptyState } from "@/components/shared/EmptyState";
import { PageHeader } from "@/components/shared/PageHeader";
import { readShellBrand } from "@/lib/branding/shell";
import { getParentChildren } from "@/lib/queries/parent";
import {
  getStudentReportData,
  letterGradeFromPercentage,
  listStudentReportTerms,
} from "@/lib/queries/reports";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = {
  title: "Report Card",
};

export default async function ParentReportCardPage({
  searchParams,
}: {
  searchParams: Promise<{ child?: string; term?: string }>;
}) {
  const { child, term } = await searchParams;
  const supabase = await createClient();
  const [brand, { children, selected }] = await Promise.all([
    readShellBrand(),
    getParentChildren(supabase, child),
  ]);

  const gradesHref = selected
    ? `/parent/grades?child=${encodeURIComponent(selected.id)}`
    : "/parent/grades";

  const header = (
    <PageHeader
      variant="section"
      eyebrow="Parent"
      title="Report Card"
      backHref={gradesHref}
      backLabel="Back to grades"
    />
  );

  if (!selected) {
    return (
      <>
        {header}
        <main className="mx-auto w-full max-w-3xl space-y-6 px-4 py-6 md:px-8">
          <NoLinkedChildren />
        </main>
      </>
    );
  }

  const { terms, selectedTerm } = await listStudentReportTerms(
    supabase,
    selected.id,
    term,
  );
  const report = selectedTerm
    ? await getStudentReportData(supabase, selected.id, selectedTerm.id)
    : null;

  const schoolName = brand.schoolName?.trim() || "School";
  const schoolLogoUrl = brand.schoolLogoUrl ?? brand.logoUrl;
  const noGradesCopy = `No released grades yet for ${selected.name} this term.`;

  return (
    <>
      {header}
      <main className="mx-auto w-full max-w-3xl space-y-6 px-4 py-6 md:px-8">
        <ChildSwitcher
          linked={children}
          selectedId={selected.id}
          basePath="/parent/reports"
        />

        {terms.length > 0 && selectedTerm ? (
          <ReportTermSelect
            terms={terms}
            selectedTermId={selectedTerm.id}
            basePath="/parent/reports"
            extraParams={{ child: selected.id }}
          />
        ) : null}

        {!selectedTerm || !report ? (
          <EmptyState icon={Award} title={noGradesCopy} />
        ) : (
          <ReportCardView
            schoolName={schoolName}
            schoolLogoUrl={schoolLogoUrl}
            termName={report.termName}
            academicYearName={selectedTerm.academicYearName}
            studentName={report.studentName}
            className={report.className}
            subjects={report.subjects}
            aggregatePercentage={report.aggregatePercentage}
            aggregateLetterGrade={
              report.aggregatePercentage !== null
                ? letterGradeFromPercentage(report.aggregatePercentage)
                : null
            }
            totalScore={report.totalScore}
            totalMaxScore={report.totalMaxScore}
            attendance={{
              present: report.attendancePresent,
              late: report.attendanceLate,
              absent: report.attendanceAbsent,
              total: report.attendanceTotal,
              percentage: report.attendancePercentage,
            }}
            noGradesCopy={noGradesCopy}
          />
        )}
      </main>
    </>
  );
}
