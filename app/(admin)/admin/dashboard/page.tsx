import type { Metadata } from "next";
import Link from "next/link";
import {
  CalendarCheck,
  Files,
  GraduationCap,
  Palette,
  Users,
} from "lucide-react";
import type { LucideIcon } from "lucide-react";
import { CreateAnnouncementModal } from "@/components/admin/CreateAnnouncementModal";
import { AdminOnboardingChecklist } from "@/components/admin/AdminOnboardingChecklist";
import { AnnouncementManageList } from "@/components/shared/AnnouncementManageList";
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
import { getAdminAttendanceOverview } from "@/lib/queries/attendance";
import { createClient } from "@/lib/supabase/server";
import { buttonSecondary, surfaceCard } from "@/lib/ui/styles";

export const metadata: Metadata = {
  title: "School Admin Dashboard",
};

function countLabel(count: number, singular: string, plural: string): string {
  return `${count} ${count === 1 ? singular : plural}`;
}

function todayIsoDate(): string {
  const now = new Date();
  const year = now.getFullYear();
  const month = String(now.getMonth() + 1).padStart(2, "0");
  const day = String(now.getDate()).padStart(2, "0");
  return `${year}-${month}-${day}`;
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
  {
    href: "/admin/attendance",
    title: "Attendance",
    description: "Today’s marked and pending classes.",
    icon: CalendarCheck,
  },
];

export default async function AdminDashboardPage() {
  const brand = await readShellBrand();
  const supabase = await createClient();
  const today = todayIsoDate();
  const [years, classes, subjects, announcements, attendance] = await Promise.all([
    getAcademicYears(supabase),
    getClasses(supabase),
    getSubjects(supabase),
    getAnnouncements(supabase, { role: "school_admin", limit: 8 }),
    getAdminAttendanceOverview(supabase, today),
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
  const markedClasses = attendance.filter((entry) => entry.marked).length;
  const pendingClasses = attendance.length - markedClasses;
  const presentCount = attendance.reduce((sum, entry) => sum + entry.present, 0);
  const absentCount = attendance.reduce((sum, entry) => sum + entry.absent, 0);
  const lateCount = attendance.reduce((sum, entry) => sum + entry.late, 0);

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
          <AnnouncementManageList
            announcements={announcements.map((announcement) => ({
              id: announcement.id,
              category: announcement.category,
              title: announcement.title,
              description: announcement.description,
              audience: announcement.audience,
              canManage: true,
            }))}
          />
        </section>

        <AdminOnboardingChecklist {...onboarding} />

        <section className={`${surfaceCard} p-5`}>
          <div className="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
            <div>
              <h2 className="text-lg font-semibold tracking-tight text-ink">
                Attendance today
              </h2>
              <p className="mt-1 text-sm text-ink-secondary">
                {attendance.length === 0
                  ? "Add classes before attendance can be marked."
                  : `${markedClasses} of ${attendance.length} classes marked · ${pendingClasses} pending`}
              </p>
            </div>
            <Link href="/admin/attendance" className={buttonSecondary}>
              Open attendance
            </Link>
          </div>
          {attendance.length > 0 ? (
            <>
              <p className="mt-4 text-sm text-ink">
                Present {presentCount} · Absent {absentCount} · Late {lateCount}
              </p>
              <ul className="mt-4 grid gap-2 sm:grid-cols-2">
                {attendance.map((entry) => (
                  <li
                    key={entry.classId}
                    className="flex items-center justify-between gap-3 rounded-xl border border-slate-200 px-3 py-2 text-sm"
                  >
                    <span className="min-w-0 truncate font-medium text-ink">
                      {entry.className}
                    </span>
                    <span className="shrink-0 text-ink-secondary">
                      {entry.marked
                        ? `P ${entry.present} · A ${entry.absent} · L ${entry.late}`
                        : "Pending"}
                    </span>
                  </li>
                ))}
              </ul>
            </>
          ) : null}
        </section>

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
