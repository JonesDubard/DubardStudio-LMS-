"use client";

import { useState } from "react";
import { DataTable } from "@/components/shared/DataTable";

export type AttendanceStatus = "present" | "absent" | "late";

export type AttendanceRosterStudent = {
  id: string;
  name: string;
};

const STATUS_OPTIONS: { value: AttendanceStatus; label: string }[] = [
  { value: "present", label: "Present" },
  { value: "absent", label: "Absent" },
  { value: "late", label: "Late" },
];

const statusStyles: Record<AttendanceStatus, string> = {
  present:
    "border-success-border bg-success-subtle text-product-navy ring-1 ring-success-border",
  absent: "border-danger-border bg-danger-subtle text-danger ring-1 ring-danger-border",
  late: "border-warning-border bg-warning-subtle text-warning ring-1 ring-warning-border",
};

type AttendanceRosterProps = {
  students: AttendanceRosterStudent[];
};

export function AttendanceRoster({ students }: AttendanceRosterProps) {
  const [statuses, setStatuses] = useState<Record<string, AttendanceStatus>>(() =>
    Object.fromEntries(students.map((student) => [student.id, "present" as const])),
  );

  function setStatus(studentId: string, status: AttendanceStatus) {
    setStatuses((current) => ({ ...current, [studentId]: status }));
  }

  return (
    <DataTable
      columns={[
        { key: "student", header: "Student" },
        { key: "status", header: "Attendance" },
      ]}
      rows={students.map((student) => {
        const status = statuses[student.id] ?? "present";
        return {
          id: student.id,
          cells: [
            <span key="name" className="font-semibold text-product-navy">
              {student.name}
            </span>,
            <div
              key="status"
              className="flex flex-wrap gap-2"
              role="group"
              aria-label={`Attendance for ${student.name}`}
            >
              {STATUS_OPTIONS.map((option) => {
                const active = status === option.value;
                return (
                  <button
                    key={option.value}
                    type="button"
                    aria-pressed={active}
                    onClick={() => setStatus(student.id, option.value)}
                    className={`rounded-full border px-2.5 py-1 text-xs font-semibold tracking-wide transition-colors ${
                      active
                        ? statusStyles[option.value]
                        : "border-slate-200 bg-white text-slate-500 hover:bg-slate-50"
                    }`}
                  >
                    {option.label}
                  </button>
                );
              })}
            </div>,
          ],
        };
      })}
    />
  );
}
