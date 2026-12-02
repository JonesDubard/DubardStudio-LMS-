import type { Metadata } from "next";
import { ReportCardsClient } from "@/components/admin/ReportCardsClient";
import { readShellBrand } from "@/lib/branding/shell";
import { getAcademicYears, getClasses, getTerms } from "@/lib/queries/academic";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = {
  title: "Report Cards",
};

export default async function AdminReportsPage() {
  const supabase = await createClient();
  const [classes, years, brand] = await Promise.all([
    getClasses(supabase),
    getAcademicYears(supabase),
    readShellBrand(),
  ]);
  const currentYear = years.find((year) => year.is_current) ?? years[0] ?? null;
  const terms = currentYear ? await getTerms(supabase, currentYear.id) : [];
  const currentTerm =
    terms.find((term) => term.is_current) ?? terms[0] ?? null;

  const schoolName = brand.schoolName?.trim() || "School";
  const schoolLogoUrl = brand.schoolLogoUrl ?? brand.logoUrl;

  return (
    <main className="min-w-0 flex-1">
      <header className="border-b border-slate-200 bg-white px-4 py-5 md:px-8 md:py-6">
        <p className="font-mono text-[10px] font-semibold uppercase tracking-[0.08em] text-emeraldBrand">
          Reports
        </p>
        <h1 className="mt-1 break-words text-xl font-bold tracking-tight text-product-navy md:text-2xl">
          Report cards
        </h1>
        <p className="mt-1 text-sm text-ink-secondary">
          Review grades and attendance by class and term, then print a branded
          student report card.
        </p>
      </header>

      <div className="p-4 md:p-8">
        {currentYear ? (
          <p className="mb-4 font-mono text-[10px] font-semibold uppercase tracking-[0.08em] text-slate-500">
            Academic year · {currentYear.name}
          </p>
        ) : (
          <p className="mb-4 text-sm text-ink-secondary">
            Create an academic year and term before generating report cards.
          </p>
        )}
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
