import type { Metadata } from "next";
import { AttendanceRoster } from "@/components/teacher/AttendanceRoster";
import {
  getAttendanceForDate,
  getClassRosterForAttendance,
  getTeacherAttendanceClasses,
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

export default async function TeacherAttendancePage({
  searchParams,
}: {
  searchParams: Promise<{ classId?: string; yearId?: string; date?: string }>;
}) {
  const params = await searchParams;
  const supabase = await createClient();
  const classes = await getTeacherAttendanceClasses(supabase);

  const requestedClass =
    params.classId && UUID_RE.test(params.classId) ? params.classId : null;
  const requestedYear =
    params.yearId && UUID_RE.test(params.yearId) ? params.yearId : null;

  const selected =
    classes.find(
      (entry) =>
        entry.classId === requestedClass &&
        entry.academicYearId === requestedYear,
    ) ??
    classes.find((entry) => entry.classId === requestedClass) ??
    classes[0] ??
    null;

  const selectedDate = parseDate(params.date);
  const students = selected
    ? await getClassRosterForAttendance(
        supabase,
        selected.classId,
        selected.academicYearId,
      )
    : [];
  const initialMarks = selected
    ? await getAttendanceForDate(supabase, selected.classId, selectedDate)
    : [];

  return (
    <main className="min-w-0 flex-1">
      <header className="border-b border-slate-200 bg-white px-4 py-5 lg:px-8 lg:py-6">
        <p className="font-mono text-[10px] font-semibold uppercase tracking-[0.08em] text-emeraldBrand">
          Attendance
        </p>
        <h1 className="mt-1 break-words text-xl font-bold tracking-tight text-product-navy md:text-2xl">
          Class roster
        </h1>
        <p className="mt-1 text-sm text-ink-secondary">
          Mark students Present, Absent, or Late for a class and date.
        </p>
      </header>

      <div className="p-4 lg:p-8">
        <AttendanceRoster
          classes={classes}
          selectedClassId={selected?.classId ?? null}
          selectedYearId={selected?.academicYearId ?? null}
          selectedDate={selectedDate}
          students={students}
          initialMarks={initialMarks}
        />
      </div>
    </main>
  );
}
