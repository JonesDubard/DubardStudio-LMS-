"use client";

import { useRouter } from "next/navigation";
import { useEffect, useMemo, useState, useTransition } from "react";
import { saveAttendance } from "@/app/teacher/attendance/actions";
import { DataTable } from "@/components/shared/DataTable";
import type {
  AttendanceMark,
  AttendanceStatus,
  AttendanceStudent,
  TeacherAttendanceClass,
} from "@/lib/queries/attendance";
import {
  alertError,
  buttonAccent,
  fieldControl,
  fieldLabel,
} from "@/lib/ui/styles";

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

function classKey(entry: Pick<TeacherAttendanceClass, "classId" | "academicYearId">) {
  return `${entry.classId}:${entry.academicYearId}`;
}

type AttendanceRosterProps = {
  classes: TeacherAttendanceClass[];
  selectedClassId: string | null;
  selectedYearId: string | null;
  selectedDate: string;
  students: AttendanceStudent[];
  initialMarks: AttendanceMark[];
};

export function AttendanceRoster({
  classes,
  selectedClassId,
  selectedYearId,
  selectedDate,
  students,
  initialMarks,
}: AttendanceRosterProps) {
  const router = useRouter();
  const [pending, startTransition] = useTransition();
  const [statuses, setStatuses] = useState<Record<string, AttendanceStatus>>(() => {
    const next: Record<string, AttendanceStatus> = {};
    for (const student of students) next[student.id] = "present";
    for (const mark of initialMarks) next[mark.studentId] = mark.status;
    return next;
  });
  const [error, setError] = useState<string | null>(null);
  const [message, setMessage] = useState<string | null>(null);

  const selectedKey =
    selectedClassId && selectedYearId
      ? `${selectedClassId}:${selectedYearId}`
      : classes[0]
        ? classKey(classes[0])
        : "";

  const markSignature = useMemo(
    () =>
      `${selectedKey}|${selectedDate}|${students.map((s) => s.id).join(",")}|${initialMarks
        .map((m) => `${m.studentId}:${m.status}`)
        .join(",")}`,
    [initialMarks, selectedDate, selectedKey, students],
  );

  useEffect(() => {
    const next: Record<string, AttendanceStatus> = {};
    for (const student of students) next[student.id] = "present";
    for (const mark of initialMarks) next[mark.studentId] = mark.status;
    setStatuses(next);
    setError(null);
    setMessage(null);
  }, [markSignature, students, initialMarks]);

  function navigate(next: {
    classId: string;
    yearId: string;
    date: string;
  }) {
    const params = new URLSearchParams({
      classId: next.classId,
      yearId: next.yearId,
      date: next.date,
    });
    startTransition(() => {
      router.push(`/teacher/attendance?${params.toString()}`);
    });
  }

  function setStatus(studentId: string, status: AttendanceStatus) {
    setStatuses((current) => ({ ...current, [studentId]: status }));
    setMessage(null);
  }

  async function onSave() {
    if (!selectedClassId) {
      setError("Choose a class first.");
      return;
    }
    setError(null);
    setMessage(null);
    const records = students.map((student) => ({
      studentId: student.id,
      status: statuses[student.id] ?? ("present" as const),
    }));
    const result = await saveAttendance(selectedClassId, selectedDate, records);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    setMessage("Attendance saved.");
    startTransition(() => router.refresh());
  }

  if (classes.length === 0) {
    return (
      <p className="rounded-2xl border border-slate-200 bg-white px-4 py-5 text-sm text-ink-secondary">
        You are not assigned to any classes yet. Ask a school admin to assign you
        before taking attendance.
      </p>
    );
  }

  return (
    <div className="space-y-6">
      <div className="grid gap-4 sm:grid-cols-2">
        <div>
          <label className={fieldLabel} htmlFor="attendance-class">
            Class
          </label>
          <select
            id="attendance-class"
            className={fieldControl}
            value={selectedKey}
            onChange={(event) => {
              const [classId, yearId] = event.target.value.split(":");
              if (!classId || !yearId) return;
              navigate({ classId, yearId, date: selectedDate });
            }}
          >
            {classes.map((entry) => (
              <option key={classKey(entry)} value={classKey(entry)}>
                {entry.className} · {entry.academicYearName}
              </option>
            ))}
          </select>
        </div>
        <div>
          <label className={fieldLabel} htmlFor="attendance-date">
            Date
          </label>
          <input
            id="attendance-date"
            type="date"
            className={fieldControl}
            value={selectedDate}
            onChange={(event) => {
              if (!selectedClassId || !selectedYearId) return;
              navigate({
                classId: selectedClassId,
                yearId: selectedYearId,
                date: event.target.value,
              });
            }}
          />
        </div>
      </div>

      {students.length === 0 ? (
        <p className="rounded-2xl border border-slate-200 bg-white px-4 py-5 text-sm text-ink-secondary">
          No active students are enrolled in this class for the selected year.
        </p>
      ) : (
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
      )}

      <div className="flex flex-col items-start gap-3">
        <button
          type="button"
          className={buttonAccent}
          disabled={pending || students.length === 0}
          onClick={() => void onSave()}
        >
          Save Attendance
        </button>
        {error ? (
          <p role="alert" className={alertError}>
            {error}
          </p>
        ) : null}
        {message ? (
          <p role="status" className="text-sm text-ink-secondary">
            {message}
          </p>
        ) : null}
      </div>
    </div>
  );
}
