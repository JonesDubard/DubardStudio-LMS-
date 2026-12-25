import type { Metadata } from "next";
import { Award } from "lucide-react";
import { redirect } from "next/navigation";
import { ReportCardView } from "@/components/reports/ReportCardView";
import { ReportTermSelect } from "@/components/reports/ReportTermSelect";
import { EmptyState } from "@/components/shared/EmptyState";
import { PageHeader } from "@/components/shared/PageHeader";
import { readShellBrand } from "@/lib/branding/shell";
import {
  getStudentReportData,
  letterGradeFromPercentage,
  listStudentReportTerms,
} from "@/lib/queries/reports";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = {
  title: "Report Card",
};

export default async function StudentReportCardPage({
  searchParams,
}: {
  searchParams: Promise<{ term?: string }>;
}) {
  const { term } = await searchParams;
  const supabase = await createClient();
  const { data: userData } = await supabase.auth.getUser();
  if (!userData.user) {
    redirect("/login");
  }

  const [brand, { terms, selectedTerm }] = await Promise.all([
    readShellBrand(),
    listStudentReportTerms(supabase, userData.user.id, term),
  ]);

  const report = selectedTerm
    ? await getStudentReportData(supabase, userData.user.id, selectedTerm.id)
    : null;

  const schoolName = brand.schoolName?.trim() || "School";
  const schoolLogoUrl = brand.schoolLogoUrl ?? brand.logoUrl;

  return (
    <>
      <PageHeader
        variant="section"
        eyebrow="Student"
        title="Report Card"
        backHref="/grades"
        backLabel="Back to grades"
      />
      <main className="mx-auto w-full max-w-3xl space-y-6 px-4 py-6 md:px-8">
        {terms.length > 0 && selectedTerm ? (
          <ReportTermSelect
            terms={terms}
            selectedTermId={selectedTerm.id}
            basePath="/reports"
          />
        ) : null}

        {!selectedTerm || !report ? (
          <EmptyState
            icon={Award}
            title="No report card available yet."
            description="You'll see your report card here once your school sets up a term and your teachers release grades."
          />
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
            noGradesCopy={`No released grades yet for ${report.termName}. You'll see your report card here once your teachers release grades.`}
          />
        )}
      </main>
    </>
  );
}
