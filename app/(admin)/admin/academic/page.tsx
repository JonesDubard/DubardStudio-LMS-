import type { Metadata } from "next";
import Link from "next/link";
import { AcademicSetupStepCard } from "@/components/admin/AcademicSetupStepCard";
import { AcademicSubNav } from "@/components/admin/AcademicSubNav";
import { SaveStructureButton } from "./_components/SaveStructureButton";
import { AddClassButton } from "./classes/_components/AddClassButton";
import { AddSubjectButton } from "./subjects/_components/AddSubjectButton";
import { AddTermButton } from "./terms/_components/AddTermButton";
import { AddYearButton } from "./years/_components/AddYearButton";
import {
  academicYearStatus,
  classNamesBySubjectId,
  getAcademicYears,
  getClasses,
  getClassSubjects,
  getSubjects,
  getTerms,
  termStatus,
} from "@/lib/queries/academic";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = {
  title: "Academic Setup",
};

const steps = [
  {
    id: "years",
    number: "1",
    label: "Academic Years",
    href: "/admin/academic/years",
  },
  { id: "terms", number: "2", label: "Terms", href: "/admin/academic/terms" },
  {
    id: "classes",
    number: "3",
    label: "Classes",
    href: "/admin/academic/classes",
  },
  {
    id: "subjects",
    number: "4",
    label: "Subjects",
    href: "/admin/academic/subjects",
  },
] as const;

function EmptyRow({
  colSpan,
  children,
}: {
  colSpan: number;
  children: string;
}) {
  return (
    <tr>
      <td className="px-4 py-6 text-sm text-ink-secondary" colSpan={colSpan}>
        {children}
      </td>
    </tr>
  );
}

export default async function AdminAcademicPage() {
  const supabase = await createClient();
  const [years, classes, subjects] = await Promise.all([
    getAcademicYears(supabase),
    getClasses(supabase),
    getSubjects(supabase),
  ]);
  const currentYear = years.find((year) => year.is_current) ?? null;
  const [terms, linkGroups, enrollmentResult] = await Promise.all([
    currentYear ? getTerms(supabase, currentYear.id) : Promise.resolve([]),
    Promise.all(classes.map((row) => getClassSubjects(supabase, row.id))),
    currentYear
      ? supabase
          .from("enrollments")
          .select("class_id")
          .eq("academic_year_id", currentYear.id)
          .eq("status", "active")
          .returns<{ class_id: string }[]>()
      : Promise.resolve({ data: [] as { class_id: string }[], error: null }),
  ]);
  if (enrollmentResult.error) {
    throw new Error(`enrollments: ${enrollmentResult.error.message}`);
  }
  const studentCountByClass = new Map<string, number>();
  for (const row of enrollmentResult.data ?? []) {
    studentCountByClass.set(row.class_id, (studentCountByClass.get(row.class_id) ?? 0) + 1);
  }
  const classesBySubject = classNamesBySubjectId(classes, linkGroups.flat());
  const filled = {
    years: years.length > 0,
    terms: terms.length > 0,
    classes: classes.length > 0,
    subjects: subjects.length > 0,
  };

  return (
    <main className="min-w-0 flex-1">
      <header className="border-b border-line bg-surface px-4 py-5 lg:px-8 lg:py-6">
        <p className="text-xs font-medium text-ink-muted">Academic / Setup</p>
        <h1 className="mt-1 break-words text-xl font-semibold tracking-tight md:text-2xl">
          Academic Setup
        </h1>
        <p className="mt-1 text-sm text-ink-secondary">
          Configure the academic structure for the school.
        </p>
      </header>

      <div className="space-y-6 p-4 lg:p-8">
        <AcademicSubNav />

        <section className="rounded-lg border border-line bg-surface p-5 shadow-card">
          <p className="text-sm text-ink-secondary">Setup Progress</p>
          <p className="mt-1 font-semibold">Academic Structure</p>

          <div className="mt-5 grid grid-cols-1 gap-3 sm:grid-cols-2 xl:grid-cols-4">
            {steps.map((step) => {
              const active = filled[step.id];
              return (
                <Link
                  key={step.id}
                  href={step.href}
                  className="flex min-h-11 items-center gap-3 rounded-lg px-1 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-ring"
                >
                  <span
                    className={
                      active
                        ? "flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-brand-primary text-sm text-white"
                        : "flex h-8 w-8 shrink-0 items-center justify-center rounded-full border border-line bg-surface-muted text-sm"
                    }
                  >
                    {step.number}
                  </span>
                  <span className="font-medium">{step.label}</span>
                </Link>
              );
            })}
          </div>
        </section>

        <div className="grid grid-cols-1 gap-6 xl:grid-cols-2">
          <AcademicSetupStepCard
            title="Academic Years"
            description="School academic years."
            href="/admin/academic/years"
            headerAction={<AddYearButton />}
          >
            <table className="w-full min-w-[28rem] text-sm [&_tbody_tr]:transition-colors [&_tbody_tr]:duration-150 [&_tbody_tr]:hover:bg-surface-muted">
              <thead className="border-b border-slate-200 bg-slate-50 text-left text-xs font-semibold uppercase tracking-wider text-slate-500">
                <tr>
                  <th className="px-4 py-3">Year</th>
                  <th className="px-4 py-3">Status</th>
                </tr>
              </thead>
              <tbody>
                {years.length === 0 ? (
                  <EmptyRow colSpan={2}>No academic years yet.</EmptyRow>
                ) : (
                  years.map((row) => (
                    <tr key={row.id} className="border-b border-slate-200 transition-colors duration-150 hover:bg-slate-50">
                      <td className="px-4 py-4">{row.name}</td>
                      <td className="px-4 py-4">{academicYearStatus(row)}</td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </AcademicSetupStepCard>

          <AcademicSetupStepCard
            title="Terms"
            description="Terms within the current year."
            href="/admin/academic/terms"
            headerAction={
              <AddTermButton
                years={years.map((year) => ({
                  id: year.id,
                  name: year.name,
                  start_date: year.start_date,
                  end_date: year.end_date,
                }))}
                defaultYearId={currentYear?.id ?? ""}
              />
            }
          >
            <table className="w-full min-w-[28rem] text-sm [&_tbody_tr]:transition-colors [&_tbody_tr]:duration-150 [&_tbody_tr]:hover:bg-surface-muted">
              <thead className="border-b border-slate-200 bg-slate-50 text-left text-xs font-semibold uppercase tracking-wider text-slate-500">
                <tr>
                  <th className="px-4 py-3">Term</th>
                  <th className="px-4 py-3">Status</th>
                </tr>
              </thead>
              <tbody>
                {terms.length === 0 ? (
                  <EmptyRow colSpan={2}>
                    {currentYear
                      ? "No terms for the current academic year."
                      : "No current academic year."}
                  </EmptyRow>
                ) : (
                  terms.map((row) => (
                    <tr key={row.id} className="border-b border-slate-200 transition-colors duration-150 hover:bg-slate-50">
                      <td className="px-4 py-4">{row.name}</td>
                      <td className="px-4 py-4">{termStatus(row)}</td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </AcademicSetupStepCard>

          <AcademicSetupStepCard
            title="Classes"
            description="Classes and grade levels."
            href="/admin/academic/classes"
            headerAction={<AddClassButton />}
          >
            <table className="w-full min-w-[28rem] text-sm [&_tbody_tr]:transition-colors [&_tbody_tr]:duration-150 [&_tbody_tr]:hover:bg-surface-muted">
              <thead className="border-b border-slate-200 bg-slate-50 text-left text-xs font-semibold uppercase tracking-wider text-slate-500">
                <tr>
                  <th className="px-4 py-3">Class</th>
                  <th className="px-4 py-3">Students</th>
                </tr>
              </thead>
              <tbody>
                {classes.length === 0 ? (
                  <EmptyRow colSpan={2}>No classes yet.</EmptyRow>
                ) : (
                  classes.map((row) => (
                    <tr key={row.id} className="border-b border-slate-200 transition-colors duration-150 hover:bg-slate-50">
                      <td className="px-4 py-4">{row.name}</td>
                      <td className="px-4 py-4">{studentCountByClass.get(row.id) ?? 0}</td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </AcademicSetupStepCard>

          <AcademicSetupStepCard
            title="Subjects"
            description="Subjects available to classes."
            href="/admin/academic/subjects"
            headerAction={<AddSubjectButton />}
          >
            <table className="w-full min-w-[28rem] text-sm [&_tbody_tr]:transition-colors [&_tbody_tr]:duration-150 [&_tbody_tr]:hover:bg-surface-muted">
              <thead className="border-b border-slate-200 bg-slate-50 text-left text-xs font-semibold uppercase tracking-wider text-slate-500">
                <tr>
                  <th className="px-4 py-3">Subject</th>
                  <th className="px-4 py-3">Classes</th>
                </tr>
              </thead>
              <tbody>
                {subjects.length === 0 ? (
                  <EmptyRow colSpan={2}>No subjects yet.</EmptyRow>
                ) : (
                  subjects.map((row) => (
                    <tr key={row.id} className="border-b border-slate-200 transition-colors duration-150 hover:bg-slate-50">
                      <td className="px-4 py-4">{row.name}</td>
                      <td className="px-4 py-4">
                        {classesBySubject.get(row.id)?.join(", ") || "—"}
                      </td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </AcademicSetupStepCard>
        </div>

        <div className="flex justify-end">
          <SaveStructureButton />
        </div>
      </div>
    </main>
  );
}
