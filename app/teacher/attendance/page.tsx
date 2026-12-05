import type { Metadata } from "next";
import { AttendanceRoster } from "@/components/teacher/AttendanceRoster";

export const metadata: Metadata = {
  title: "Attendance",
};

const MOCK_ROSTER = [
  { id: "stu-1", name: "Amara Johnson" },
  { id: "stu-2", name: "Daniel Mensah" },
  { id: "stu-3", name: "Fatima Kamara" },
  { id: "stu-4", name: "Joseph Williams" },
  { id: "stu-5", name: "Maria Santos" },
  { id: "stu-6", name: "Samuel Cooper" },
];

export default function TeacherAttendancePage() {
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
          Mark students Present, Absent, or Late. Sample roster until attendance
          is connected to the database.
        </p>
      </header>

      <div className="space-y-4 p-4 lg:p-8">
        <p className="font-mono text-[10px] font-semibold uppercase tracking-[0.08em] text-slate-500">
          Grade 9 · Homeroom A · Preview data
        </p>
        <AttendanceRoster students={MOCK_ROSTER} />
      </div>
    </main>
  );
}
