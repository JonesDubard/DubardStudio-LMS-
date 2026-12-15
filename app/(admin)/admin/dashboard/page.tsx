import type { Metadata } from "next";
import Link from "next/link";
import {
  Files,
  GraduationCap,
  Palette,
  Users,
} from "lucide-react";
import type { LucideIcon } from "lucide-react";
import { CreateAnnouncementModal } from "@/components/admin/CreateAnnouncementModal";
import { AdminOnboardingChecklist } from "@/components/admin/AdminOnboardingChecklist";
import { AnnouncementCard } from "@/components/shared/AnnouncementCard";
import { ProfileSettingsLink } from "@/components/shared/ProfileSettingsLink";
import { buildAdminOnboardingChecklist } from "@/lib/academic/onboarding-checklist";
import { readShellBrand } from "@/lib/branding/shell";
import {
  getAcademicYears,
  getClasses,
  getSubjects,
  getTerms,
} from "@/lib/queries/academic";
import { getAnnouncements } from "@/lib/queries/announcements";
import { createClient } from "@/lib/supabase/server";
import { surfaceCard } from "@/lib/ui/styles";

export const metadata: Metadata = {
  title: "School Admin Dashboard",
};

function countLabel(count: number, singular: string, plural: string): string {
  return `${count} ${count === 1 ? singular : plural}`;
}

const areas: {
  href: string;
  title: string;
  description: string;
  icon: LucideIcon;
}[] = [
  {
    href: "/admin/branding",
    title: "Branding",
    description: "School name and colours.",
    icon: Palette,
  },
  {
    href: "/admin/people/teachers",
    title: "People",
    description: "Teachers, students, admins, and parents.",
    icon: Users,
  },
  {
    href: "/admin/academic",
    title: "Academic",
    description: "Years, terms, classes, and subjects.",
    icon: GraduationCap,
  },
  {
    href: "/admin/assignments",
    title: "Content",
    description: "Assignments across the school.",
    icon: Files,
  },
];

export default async function AdminDashboardPage() {
  const brand = await readShellBrand();
  const supabase = await createClient();
  const [years, classes, subjects, announcements] = await Promise.all([
    getAcademicYears(supabase),
    getClasses(supabase),
    getSubjects(supabase),
    getAnnouncements(supabase, { role: "school_admin", limit: 8 }),
  ]);
  const currentYear = years.find((year) => year.is_current) ?? null;
  const terms = currentYear ? await getTerms(supabase, currentYear.id) : [];
  const currentTerm = terms.find((term) => term.is_current) ?? null;
  const [courseCountResult, assignmentCountResult, enrollmentCountResult] =
    await Promise.all([
      currentTerm
        ? supabase
            .from("courses")
            .select("id", { count: "exact", head: true })
            .eq("term_id", currentTerm.id)
        : Promise.resolve({ count: 0, error: null }),
      supabase
        .from("teacher_assignments")
        .select("id", { count: "exact", head: true }),
      currentYear
        ? supabase
            .from("enrollments")
            .select("id", { count: "exact", head: true })
            .eq("academic_year_id", currentYear.id)
            .eq("status", "active")
        : Promise.resolve({ count: 0, error: null }),
    ]);
  if (courseCountResult.error) {
    throw new Error(`courses: ${courseCountResult.error.message}`);
  }
  if (assignmentCountResult.error) {
    throw new Error(`teacher_assignments: ${assignmentCountResult.error.message}`);
  }
  if (enrollmentCountResult.error) {
    throw new Error(`enrollments: ${enrollmentCountResult.error.message}`);
  }
  const onboarding = buildAdminOnboardingChecklist({
    currentYearName: currentYear?.name ?? null,
    currentTermName: currentTerm?.name ?? null,
    classCount: classes.length,
    subjectCount: subjects.length,
    courseCount: courseCountResult.count ?? 0,
    teacherAssignmentCount: assignmentCountResult.count ?? 0,
    activeStudentCount: enrollmentCountResult.count ?? 0,
  });
  const schoolName = brand.schoolName ?? "School";

  return (
    <main className="min-w-0 flex-1">
      <header className="border-b border-line bg-surface px-4 py-4 lg:px-8">
        <div className="flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
          <div className="flex min-w-0 items-center gap-3">
            <span className="h-8 w-1 shrink-0 rounded-full bg-brand-primary" aria-hidden />
            <div className="min-w-0">
              <p className="text-xs font-medium uppercase tracking-wide text-ink-muted">
                School Administration
              </p>
              <h1 className="mt-1 break-words text-xl font-semibold tracking-tight text-ink md:text-2xl">
                {schoolName}
              </h1>
              <p className="mt-1 text-sm text-ink-secondary">
                {countLabel(years.length, "academic year", "academic years")} ·{" "}
                {countLabel(terms.length, "term", "terms")} in the current year ·{" "}
                {countLabel(classes.length, "class", "classes")} ·{" "}
                {countLabel(subjects.length, "subject", "subjects")}
              </p>
            </div>
          </div>
          <div className="flex shrink-0 items-center gap-3">
            <CreateAnnouncementModal />
            <ProfileSettingsLink />
          </div>
        </div>
      </header>

      <div className="space-y-8 p-4 lg:p-8">
        <section>
          <h2 className="text-lg font-semibold tracking-tight text-ink">Notices</h2>
          <p className="mt-1 text-sm text-ink-secondary">
            Latest announcements for the school.
          </p>
          {announcements.length === 0 ? (
            <p className="mt-4 text-sm text-ink-secondary">No notices yet.</p>
          ) : (
            <div className="mt-4 grid grid-cols-1 gap-3 md:grid-cols-2">
              {announcements.map((announcement) => (
                <AnnouncementCard
                  key={announcement.id}
                  category={announcement.category}
                  title={announcement.title}
                  description={announcement.description}
                />
              ))}
            </div>
          )}
        </section>

        <AdminOnboardingChecklist {...onboarding} />

        <section>
          <h2 className="text-lg font-semibold tracking-tight text-ink">School setup</h2>
          <p className="mt-1 text-sm text-ink-secondary">
            Open the area you need to manage.
          </p>
          <div className="mt-4 grid grid-cols-1 gap-4 sm:grid-cols-2">
            {areas.map((area) => {
              const Icon = area.icon;
              return (
                <Link
                  key={area.href}
                  href={area.href}
                  className={`${surfaceCard} block p-5 hover:border-brand-border hover:shadow-lift focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-ring`}
                >
                  <span className="flex h-10 w-10 items-center justify-center rounded-lg bg-brand-subtle text-brand-primary">
                    <Icon size={18} strokeWidth={1.75} aria-hidden />
                  </span>
                  <h3 className="mt-4 text-base font-semibold tracking-tight text-ink">
                    {area.title}
                  </h3>
                  <p className="mt-1 text-sm text-ink-secondary">{area.description}</p>
                </Link>
              );
            })}
          </div>
        </section>
      </div>
    </main>
  );
}
