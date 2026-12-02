"use client";

import { useEffect, useState, useTransition } from "react";
import { Printer } from "lucide-react";
import { Modal } from "@/app/(admin)/admin/academic/_components/Modal";
import {
  fetchReportStudents,
  fetchStudentReport,
} from "@/app/(admin)/admin/reports/actions";
import { DataTable } from "@/components/shared/DataTable";
import type { StudentReportData } from "@/lib/queries/reports";
import type { Class, Term } from "@/lib/types/academic";
import {
  alertError,
  buttonAccent,
  buttonSecondary,
  fieldControl,
  fieldLabel,
} from "@/lib/ui/styles";

type ReportCardsClientProps = {
  classes: Class[];
  terms: Term[];
  initialClassId: string | null;
  initialTermId: string | null;
};

export function ReportCardsClient({
  classes,
  terms,
  initialClassId,
  initialTermId,
}: ReportCardsClientProps) {
  const [classId, setClassId] = useState(initialClassId ?? "");
  const [termId, setTermId] = useState(initialTermId ?? "");
  const [students, setStudents] = useState<{ id: string; name: string }[]>([]);
  const [listError, setListError] = useState<string | null>(null);
  const [listPending, startListTransition] = useTransition();
  const [report, setReport] = useState<StudentReportData | null>(null);
  const [reportError, setReportError] = useState<string | null>(null);
  const [reportPending, startReportTransition] = useTransition();

  useEffect(() => {
    if (!classId || !termId) {
      setStudents([]);
      return;
    }
    startListTransition(() => {
      void fetchReportStudents(classId, termId).then((result) => {
        if (!result.ok) {
          setListError(result.error);
          setStudents([]);
          return;
        }
        setListError(null);
        setStudents(result.students);
      });
    });
  }, [classId, termId]);

  function openReport(studentId: string) {
    if (!termId) return;
    setReportError(null);
    setReport(null);
    startReportTransition(() => {
      void fetchStudentReport(studentId, termId).then((result) => {
        if (!result.ok) {
          setReportError(result.error);
          return;
        }
        setReport(result.report);
      });
    });
  }

  return (
    <div className="space-y-6">
      <div className="grid gap-4 sm:grid-cols-2">
        <div>
          <label className={fieldLabel} htmlFor="report-class">
            Class
          </label>
          <select
            id="report-class"
            className={fieldControl}
            value={classId}
            onChange={(event) => setClassId(event.target.value)}
          >
            <option value="">Select a class</option>
            {classes.map((entry) => (
              <option key={entry.id} value={entry.id}>
                {entry.name}
              </option>
            ))}
          </select>
        </div>
        <div>
          <label className={fieldLabel} htmlFor="report-term">
            Term
          </label>
          <select
            id="report-term"
            className={fieldControl}
            value={termId}
            onChange={(event) => setTermId(event.target.value)}
          >
            <option value="">Select a term</option>
            {terms.map((entry) => (
              <option key={entry.id} value={entry.id}>
                {entry.name}
              </option>
            ))}
          </select>
        </div>
      </div>

      {listError ? (
        <p role="alert" className={alertError}>
          {listError}
        </p>
      ) : null}

      {!classId || !termId ? (
        <p className="rounded-2xl border border-slate-200 bg-white px-4 py-5 text-sm text-ink-secondary">
          Choose a class and term to list students.
        </p>
      ) : listPending ? (
        <p role="status" className="text-sm text-ink-secondary">
          Loading students…
        </p>
      ) : students.length === 0 ? (
        <p className="rounded-2xl border border-slate-200 bg-white px-4 py-5 text-sm text-ink-secondary">
          No active students are enrolled in this class for the selected term&apos;s
          year.
        </p>
      ) : (
        <DataTable
          columns={[
            { key: "student", header: "Student" },
            { key: "actions", header: "Actions" },
          ]}
          rows={students.map((student) => ({
            id: student.id,
            cells: [
              <span key="name" className="font-semibold text-product-navy">
                {student.name}
              </span>,
              <button
                key="view"
                type="button"
                className={buttonSecondary}
                disabled={reportPending}
                onClick={() => openReport(student.id)}
              >
                View Report
              </button>,
            ],
          }))}
        />
      )}

      {reportPending && !report ? (
        <p role="status" className="text-sm text-ink-secondary">
          Loading report…
        </p>
      ) : null}
      {reportError ? (
        <p role="alert" className={alertError}>
          {reportError}
        </p>
      ) : null}

      {report ? (
        <Modal title="Student report card" onClose={() => setReport(null)}>
          <div className="report-print-root space-y-5">
            <div>
              <p className="font-mono text-[10px] font-semibold uppercase tracking-[0.08em] text-emeraldBrand">
                {report.termName}
              </p>
              <h3 className="mt-1 text-xl font-bold tracking-tight text-product-navy">
                {report.studentName}
              </h3>
              <p className="mt-1 text-sm text-ink-secondary">{report.className}</p>
            </div>

            <section className="space-y-2">
              <h4 className="text-sm font-bold text-product-navy">Attendance</h4>
              <p className="text-sm text-ink">
                {report.attendancePercentage}% present/late
                {report.attendanceTotal > 0
                  ? ` (${report.attendancePresent} present, ${report.attendanceLate} late, ${report.attendanceAbsent} absent)`
                  : " — no attendance recorded for this term"}
              </p>
            </section>

            <section className="space-y-2">
              <h4 className="text-sm font-bold text-product-navy">Grades</h4>
              {report.grades.length === 0 ? (
                <p className="text-sm text-ink-secondary">
                  No released grades for this term.
                </p>
              ) : (
                <div className="overflow-x-auto rounded-xl border border-slate-200">
                  <table className="w-full border-collapse text-sm">
                    <thead className="bg-slate-50 text-left">
                      <tr>
                        <th className="px-3 py-2 text-xs font-semibold uppercase tracking-wider text-slate-500">
                          Subject
                        </th>
                        <th className="px-3 py-2 text-xs font-semibold uppercase tracking-wider text-slate-500">
                          Assessment
                        </th>
                        <th className="px-3 py-2 text-xs font-semibold uppercase tracking-wider text-slate-500">
                          Score
                        </th>
                      </tr>
                    </thead>
                    <tbody>
                      {report.grades.map((grade, index) => (
                        <tr
                          key={`${grade.subjectName}-${grade.assessmentTitle}-${index}`}
                          className="border-t border-slate-200"
                        >
                          <td className="px-3 py-2 text-ink">{grade.subjectName}</td>
                          <td className="px-3 py-2 text-ink">
                            {grade.assessmentTitle}
                          </td>
                          <td className="px-3 py-2 font-semibold text-product-navy">
                            {grade.scoreLabel}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
            </section>

            <button
              type="button"
              className={`${buttonAccent} print:hidden`}
              onClick={() => window.print()}
            >
              <Printer size={16} aria-hidden />
              Print / Save as PDF
            </button>
          </div>
        </Modal>
      ) : null}

      <style>{`
        @media print {
          body * {
            visibility: hidden !important;
          }
          .report-print-root,
          .report-print-root * {
            visibility: visible !important;
          }
          .report-print-root {
            position: absolute;
            left: 0;
            top: 0;
            width: 100%;
            padding: 24px;
            background: white;
          }
        }
      `}</style>
    </div>
  );
}
