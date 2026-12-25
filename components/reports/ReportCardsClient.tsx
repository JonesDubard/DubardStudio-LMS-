"use client";

import { useEffect, useState, useTransition } from "react";
import { Printer } from "lucide-react";
import { Modal } from "@/app/(admin)/admin/academic/_components/Modal";
import { ReportCardPrintView } from "@/components/reports/ReportCardPrintView";
import { DataTable } from "@/components/shared/DataTable";
import {
  fetchReportStudents,
  fetchStudentReport,
} from "@/lib/reports/actions";
import type { StudentReportData } from "@/lib/queries/reports";
import type { Class, Term } from "@/lib/types/academic";
import {
  alertError,
  buttonAccent,
  buttonSecondary,
  fieldControl,
  fieldLabel,
} from "@/lib/ui/styles";

export type ReportClassOption = Pick<Class, "id" | "name">;

type ReportCardsClientProps = {
  classes: ReportClassOption[];
  terms: Term[];
  initialClassId: string | null;
  initialTermId: string | null;
  schoolName: string;
  schoolLogoUrl: string | null;
};

export function ReportCardsClient({
  classes,
  terms,
  initialClassId,
  initialTermId,
  schoolName,
  schoolLogoUrl,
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
        <Modal
          title="Student report card"
          printFriendly
          onClose={() => setReport(null)}
        >
          <ReportCardPrintView
            report={report}
            schoolName={schoolName}
            schoolLogoUrl={schoolLogoUrl}
          />
          <button
            type="button"
            className={`${buttonAccent} mt-5 print:hidden`}
            onClick={() => window.print()}
          >
            <Printer size={16} aria-hidden />
            Print / Save as PDF
          </button>
        </Modal>
      ) : null}

      <style>{`
        @media print {
          html, body {
            background: white !important;
            overflow: visible !important;
            height: auto !important;
          }
          body *:not(:has(.report-print-root)):not(.report-print-root):not(.report-print-root *) {
            display: none !important;
          }
          .report-print-root {
            display: block !important;
            position: static !important;
            left: auto;
            top: auto;
            width: 100%;
            max-height: none !important;
            overflow: visible !important;
            padding: 24px;
            background: white;
          }
        }
      `}</style>
    </div>
  );
}
