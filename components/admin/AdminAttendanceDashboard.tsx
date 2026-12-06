"use client";

import { useRouter } from "next/navigation";
import { useTransition } from "react";
import { Modal } from "@/app/(admin)/admin/academic/_components/Modal";
import type {
  AdminAttendanceClassOverview,
  AttendanceMark,
  AttendanceStatus,
  AttendanceStudent,
} from "@/lib/queries/attendance";
import {
  badgeBase,
  fieldControl,
  fieldLabel,
  surfaceCard,
} from "@/lib/ui/styles";

const statusStyles: Record<AttendanceStatus, string> = {
  present:
    "border-success-border bg-success-subtle text-product-navy ring-1 ring-success-border",
  absent: "border-danger-border bg-danger-subtle text-danger ring-1 ring-danger-border",
  late: "border-warning-border bg-warning-subtle text-warning ring-1 ring-warning-border",
};

const statusLabels: Record<AttendanceStatus, string> = {
  present: "Present",
  absent: "Absent",
  late: "Late",
};

type AdminAttendanceDashboardProps = {
  classes: AdminAttendanceClassOverview[];
  selectedDate: string;
  selectedClassId: string | null;
  selectedClassName: string | null;
  students: AttendanceStudent[];
  marks: AttendanceMark[];
};

export function AdminAttendanceDashboard({
  classes,
  selectedDate,
  selectedClassId,
  selectedClassName,
  students,
  marks,
}: AdminAttendanceDashboardProps) {
  const router = useRouter();
  const [pending, startTransition] = useTransition();

  const markByStudent = new Map(marks.map((mark) => [mark.studentId, mark.status]));

  function navigate(next: { date: string; classId?: string | null }) {
    const params = new URLSearchParams({ date: next.date });
    if (next.classId) params.set("classId", next.classId);
    startTransition(() => {
      router.push(`/admin/attendance?${params.toString()}`);
    });
  }

  function closeModal() {
    navigate({ date: selectedDate, classId: null });
  }

  return (
    <div className="space-y-6">
      <div className="max-w-xs">
        <label className={fieldLabel} htmlFor="admin-attendance-date">
          Date
        </label>
        <input
          id="admin-attendance-date"
          type="date"
          className={fieldControl}
          value={selectedDate}
          disabled={pending}
          onChange={(event) => {
            navigate({ date: event.target.value, classId: null });
          }}
        />
      </div>

      {classes.length === 0 ? (
        <p className="rounded-2xl border border-slate-200 bg-white px-4 py-5 text-sm text-ink-secondary">
          No classes yet. Create classes under Academic before tracking attendance.
        </p>
      ) : (
        <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-3">
          {classes.map((entry) => (
            <button
              key={entry.classId}
              type="button"
              disabled={pending}
              onClick={() =>
                navigate({ date: selectedDate, classId: entry.classId })
              }
              className={`${surfaceCard} flex w-full flex-col items-start gap-3 p-5 text-left hover:border-slate-300 hover:shadow-lift focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-ring disabled:opacity-60`}
            >
              <div className="flex w-full items-start justify-between gap-3">
                <h2 className="text-base font-semibold tracking-tight text-product-navy">
                  {entry.className}
                </h2>
                <span
                  className={`${badgeBase} ${
                    entry.marked
                      ? "border-success-border bg-success-subtle text-product-navy"
                      : "border-warning-border bg-warning-subtle text-warning"
                  }`}
                >
                  {entry.marked ? "Marked" : "Pending"}
                </span>
              </div>
              {entry.marked ? (
                <p className="text-sm text-ink-secondary">
                  {entry.present} Present, {entry.absent} Absent, {entry.late}{" "}
                  Late
                </p>
              ) : (
                <p className="text-sm text-ink-secondary">
                  Attendance not submitted for this date.
                </p>
              )}
            </button>
          ))}
        </div>
      )}

      {selectedClassId ? (
        <Modal
          title={selectedClassName ? `${selectedClassName} · roster` : "Class roster"}
          onClose={closeModal}
        >
          {students.length === 0 ? (
            <p className="text-sm text-ink-secondary">
              {marks.length === 0
                ? "No active students are enrolled in this class for the current academic year."
                : "No roster found for the current academic year."}
            </p>
          ) : (
            <ul className="divide-y divide-slate-200">
              {students.map((student) => {
                const status = markByStudent.get(student.id) ?? null;
                return (
                  <li
                    key={student.id}
                    className="flex items-center justify-between gap-3 py-3"
                  >
                    <span className="font-semibold text-product-navy">
                      {student.name}
                    </span>
                    {status ? (
                      <span className={`${badgeBase} ${statusStyles[status]}`}>
                        {statusLabels[status]}
                      </span>
                    ) : (
                      <span className={`${badgeBase} border-slate-200 bg-slate-50 text-slate-500`}>
                        Unmarked
                      </span>
                    )}
                  </li>
                );
              })}
            </ul>
          )}
        </Modal>
      ) : null}
    </div>
  );
}
