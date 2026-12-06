import type { Metadata } from "next";
import { AdminAttendanceDashboard } from "@/components/admin/AdminAttendanceDashboard";
import { getAcademicYears } from "@/lib/queries/academic";
import {
  getAdminAttendanceOverview,
  getAttendanceForDate,
  getClassRosterForAttendance,
} from "@/lib/queries/attendance";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = {
  title: "Attendance",
};

const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function todayIsoDate(): string {
  const now = new Date();
  const year = now.getFullYear();
  const month = String(now.getMonth() + 1).padStart(2, "0");
  const day = String(now.getDate()).padStart(2, "0");
  return `${year}-${month}-${day}`;
}

function parseDate(value: string | undefined): string {
  if (value && /^\d{4}-\d{2}-\d{2}$/.test(value)) return value;
  return todayIsoDate();
}

export default async function AdminAttendancePage({
  searchParams,
}: {
  searchParams: Promise<{ date?: string; classId?: string }>;
}) {
  const params = await searchParams;
  const selectedDate = parseDate(params.date);
  const requestedClassId =
    params.classId && UUID_RE.test(params.classId) ? params.classId : null;

  const supabase = await createClient();
  const classes = await getAdminAttendanceOverview(supabase, selectedDate);

  const selected =
    classes.find((entry) => entry.classId === requestedClassId) ?? null;

  let students: Awaited<ReturnType<typeof getClassRosterForAttendance>> = [];
  let marks: Awaited<ReturnType<typeof getAttendanceForDate>> = [];

  if (selected) {
    const years = await getAcademicYears(supabase);
    const currentYear = years.find((year) => year.is_current) ?? years[0] ?? null;
    if (currentYear) {
      [students, marks] = await Promise.all([
        getClassRosterForAttendance(supabase, selected.classId, currentYear.id),
        getAttendanceForDate(supabase, selected.classId, selectedDate),
      ]);
    } else {
      marks = await getAttendanceForDate(
        supabase,
        selected.classId,
        selectedDate,
      );
    }
  }

  return (
    <main className="min-w-0 flex-1">
      <header className="border-b border-slate-200 bg-white px-4 py-5 md:px-8 md:py-6">
        <p className="font-mono text-[10px] font-semibold uppercase tracking-[0.08em] text-emeraldBrand">
          Attendance
        </p>
        <h1 className="mt-1 break-words text-xl font-bold tracking-tight text-product-navy md:text-2xl">
          School attendance
        </h1>
        <p className="mt-1 text-sm text-ink-secondary">
          See which classes have been marked for the day and open student
          rosters.
        </p>
      </header>

      <div className="p-4 md:p-8">
        <AdminAttendanceDashboard
          classes={classes}
          selectedDate={selectedDate}
          selectedClassId={selected?.classId ?? null}
          selectedClassName={selected?.className ?? null}
          students={students}
          marks={marks}
        />
      </div>
    </main>
  );
}
