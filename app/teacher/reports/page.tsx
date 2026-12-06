import type { Metadata } from "next";
import { ReportCardsClient } from "@/components/reports/ReportCardsClient";
import { readShellBrand } from "@/lib/branding/shell";
import { getAcademicYears, getTerms } from "@/lib/queries/academic";
import { getTeacherAttendanceClasses } from "@/lib/queries/attendance";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = {
  title: "Reports",
};

export default async function TeacherReportsPage() {
  const supabase = await createClient();
  const [teacherClasses, years, brand] = await Promise.all([
    getTeacherAttendanceClasses(supabase),
    getAcademicYears(supabase),
    readShellBrand(),
  ]);

  const classes = [
    ...new Map(
      teacherClasses.map((entry) => [
        entry.classId,
        { id: entry.classId, name: entry.className },
      ]),
    ).values(),
  ].sort((a, b) => a.name.localeCompare(b.name));

  const currentYear = years.find((year) => year.is_current) ?? years[0] ?? null;
  const terms = currentYear ? await getTerms(supabase, currentYear.id) : [];
  const currentTerm =
    terms.find((term) => term.is_current) ?? terms[0] ?? null;

  const schoolName = brand.schoolName?.trim() || "School";
  const schoolLogoUrl = brand.schoolLogoUrl ?? brand.logoUrl;

  return (
    <main className="min-w-0 flex-1">
      <header className="border-b border-slate-200 bg-white px-4 py-5 lg:px-8 lg:py-6">
        <p className="font-mono text-[10px] font-semibold uppercase tracking-[0.08em] text-emeraldBrand">
          Reports
        </p>
        <h1 className="mt-1 break-words text-xl font-bold tracking-tight text-product-navy md:text-2xl">
          Report cards
        </h1>
        <p className="mt-1 text-sm text-ink-secondary">
          View subject averages for students in your classes, then print a
          branded report card.
        </p>
      </header>

      <div className="p-4 lg:p-8">
        {currentYear ? (
          <p className="mb-4 font-mono text-[10px] font-semibold uppercase tracking-[0.08em] text-slate-500">
            Academic year · {currentYear.name}
          </p>
        ) : null}
        <ReportCardsClient
          classes={classes}
          terms={terms}
          initialClassId={classes[0]?.id ?? null}
          initialTermId={currentTerm?.id ?? null}
          schoolName={schoolName}
          schoolLogoUrl={schoolLogoUrl}
        />
      </div>
    </main>
  );
}
