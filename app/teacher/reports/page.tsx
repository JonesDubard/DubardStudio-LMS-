import type { Metadata } from "next";
import { GenerateReportCardButton } from "@/components/teacher/GenerateReportCardButton";
import { surfaceCard } from "@/lib/ui/styles";

export const metadata: Metadata = {
  title: "Reports",
};

export default function TeacherReportsPage() {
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
          Generate student report cards. PDF export will be wired when report
          data is ready.
        </p>
      </header>

      <div className="p-4 lg:p-8">
        <section className={`${surfaceCard} max-w-xl space-y-3 p-5`}>
          <h2 className="text-sm font-bold tracking-tight text-product-navy">
            Generate
          </h2>
          <p className="text-sm text-ink-secondary">
            Choose a class and term later. For now this prepares the teacher
            surface for report-card PDF generation.
          </p>
          <GenerateReportCardButton />
        </section>
      </div>
    </main>
  );
}
