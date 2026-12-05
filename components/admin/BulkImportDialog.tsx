"use client";

import { useEffect, useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import {
  checkPeopleCsv,
  getImportProgress,
  importPeopleCsv,
  listRecentImports,
  resendImportInvite,
  type CheckPeopleResult,
  type ImportProgress,
  type ImportRole,
  type ImportRowResult,
  type RecentImport,
} from "@/app/(admin)/admin/people/import-actions";
import { Modal } from "@/app/(admin)/admin/academic/_components/Modal";
import { alertError, buttonPrimary, buttonSecondary } from "@/lib/ui/styles";

const POLL_MS = 3000;

const templates: Record<ImportRole, { fileName: string; header: string }> = {
  student: {
    fileName: "students-template.csv",
    header: "first_name,last_name,email,class_name,parent_email\n",
  },
  teacher: {
    fileName: "teachers-template.csv",
    header: "first_name,last_name,email,class_name,subject_name\n",
  },
};

function downloadTemplate(role: ImportRole) {
  const template = templates[role];
  const url = URL.createObjectURL(new Blob([template.header], { type: "text/csv" }));
  const link = document.createElement("a");
  link.href = url;
  link.download = template.fileName;
  link.click();
  URL.revokeObjectURL(url);
}

type Progress = Extract<ImportProgress, { ok: true }>;
type Check = Extract<CheckPeopleResult, { ok: true }>;

export function BulkImportDialog({ role }: { role: ImportRole }) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [file, setFile] = useState<File | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);
  const [check, setCheck] = useState<Check | null>(null);
  const [refused, setRefused] = useState<ImportRowResult[]>([]);
  const [jobId, setJobId] = useState<string | null>(null);
  const [progress, setProgress] = useState<Progress | null>(null);
  const [page, setPage] = useState(0);
  const [recent, setRecent] = useState<RecentImport[]>([]);
  const noun = role === "student" ? "students" : "teachers";
  const finished = progress?.status === "completed" || progress?.status === "failed";

  useEffect(() => {
    if (!jobId) return;
    let stopped = false;
    let timer: ReturnType<typeof setTimeout> | undefined;
    async function poll() {
      const next = await getImportProgress(jobId as string, page);
      if (stopped) return;
      if (!next.ok) {
        setError(next.error);
        return;
      }
      setProgress(next);
      if (next.status === "completed" || next.status === "failed") {
        router.refresh();
        void listRecentImports(role).then((r) => {
          if (!stopped && r.ok) setRecent(r.imports);
        });
        return;
      }
      timer = setTimeout(() => void poll(), POLL_MS);
    }
    void poll();
    return () => {
      stopped = true;
      if (timer) clearTimeout(timer);
    };
  }, [jobId, page, role, router]);

  async function loadRecent() {
    const r = await listRecentImports(role);
    if (r.ok) setRecent(r.imports);
  }

  function reset() {
    setError(null);
    setCheck(null);
    setRefused([]);
    setJobId(null);
    setProgress(null);
    setPage(0);
  }

  function close() {
    if (pending) return;
    setOpen(false);
  }

  function formWithFile(): FormData | null {
    if (!file) {
      setError("Choose a CSV file.");
      return null;
    }
    const body = new FormData();
    body.set("file", file);
    return body;
  }

  async function onCheck(event: FormEvent) {
    event.preventDefault();
    const body = formWithFile();
    if (!body) return;
    reset();
    setPending(true);
    const result = await checkPeopleCsv(role, body);
    setPending(false);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    setCheck(result);
  }

  async function onStart() {
    const body = formWithFile();
    if (!body) return;
    setError(null);
    setPending(true);
    const started = await importPeopleCsv(role, body);
    setPending(false);
    if (!started.ok) {
      setError(started.error);
      return;
    }
    setCheck(null);
    setRefused(started.rows);
    if (started.jobId) setJobId(started.jobId);
    void loadRecent();
  }

  function openReport(id: string) {
    reset();
    setJobId(id);
  }

  return (
    <>
      <button
        type="button"
        className={buttonSecondary}
        onClick={() => {
          reset();
          setFile(null);
          setOpen(true);
          void loadRecent();
        }}
      >
        Bulk Import CSV
      </button>
      {open ? (
        <Modal title={`Import ${noun}`} onClose={close}>
          <form onSubmit={(event) => void onCheck(event)} className="space-y-4">
            <p className="text-sm text-ink-secondary">
              Up to 5,000 rows. First we check the file and show you what will happen. When you
              confirm, everyone gets an invite email to set their own password.
              {role === "student"
                ? " Add a parent_email to invite a parent and link them to the child."
                : " A class and subject together become the teacher's class when they accept. Leave both empty to assign a class later."}
            </p>
            <button type="button" className={buttonSecondary} onClick={() => downloadTemplate(role)}>
              Download sample CSV
            </button>
            <input
              type="file"
              accept=".csv,text/csv"
              className="block w-full text-sm"
              onChange={(event) => {
                setFile(event.target.files?.[0] ?? null);
                setCheck(null);
              }}
            />
            {error ? (
              <p role="alert" className={alertError}>
                {error}
              </p>
            ) : null}
            <button type="submit" className={buttonPrimary} disabled={pending || (!!jobId && !finished)}>
              {pending && !check ? "Checking the file..." : "Check file"}
            </button>
          </form>

          {check ? (
            <div className="mt-5 space-y-3" aria-live="polite">
              <p className="text-sm font-medium">
                {check.ready} {check.ready === 1 ? "row is" : "rows are"} ready.
                {check.rows.length > 0 ? ` ${check.rows.length} can't be imported (see below).` : ""}
              </p>
              {check.notes.length > 0 ? (
                <ReportTable caption="Rows to know about" rows={check.notes} />
              ) : null}
              {check.rows.length > 0 ? <ReportTable caption="Rows that can't be imported" rows={check.rows} /> : null}
              {check.ready > 0 ? (
                <button type="button" className={buttonPrimary} disabled={pending} onClick={() => void onStart()}>
                  {pending ? "Starting..." : `Invite ${check.ready} ${check.ready === 1 ? "person" : "people"}`}
                </button>
              ) : (
                <p className="text-sm">Fix the file and check it again.</p>
              )}
            </div>
          ) : null}

          {jobId ? (
            <div className="mt-5 space-y-2" aria-live="polite">
              <p className="text-sm font-medium">
                {!progress
                  ? "Starting the import..."
                  : finished
                    ? `Finished: ${progress.done} invited, ${progress.skipped} skipped, ${progress.failed} failed.`
                    : `Importing: ${progress.label} rows done. You can close this window, the import keeps going.`}
              </p>
              {progress && progress.problems.length > 0 ? (
                <>
                  <ReportTable
                    caption="Rows that need a look"
                    rows={progress.problems}
                  />
                  <div className="flex gap-2">
                    <button type="button" className={buttonSecondary} disabled={page === 0}
                      onClick={() => setPage((p) => Math.max(0, p - 1))}>
                      Previous
                    </button>
                    <button type="button" className={buttonSecondary} disabled={!progress.hasMore}
                      onClick={() => setPage((p) => p + 1)}>
                      Next
                    </button>
                  </div>
                </>
              ) : null}
            </div>
          ) : null}

          {refused.length > 0 ? (
            <div className="mt-5 space-y-2">
              <p className="text-sm font-medium">
                {refused.length} {refused.length === 1 ? "row was" : "rows were"} not sent. Fix them and upload them again.
              </p>
              <ReportTable caption="Rows not sent" rows={refused} />
            </div>
          ) : null}

          {recent.length > 0 && !check ? (
            <div className="mt-5 space-y-2">
              <p className="text-sm font-medium">Recent imports</p>
              <ul className="divide-y divide-line border border-line text-sm">
                {recent.map((r) => (
                  <li key={r.jobId} className="flex items-center justify-between gap-2 px-3 py-2">
                    <span>
                      {r.fileName} · {new Date(r.createdAt).toLocaleString()} · {r.status === "completed" ? "finished" : r.status} ({r.label})
                    </span>
                    <button type="button" className={buttonSecondary} onClick={() => openReport(r.jobId)}
                      disabled={r.jobId === jobId}>
                      Open report
                    </button>
                  </li>
                ))}
              </ul>
            </div>
          ) : null}
        </Modal>
      ) : null}
    </>
  );
}

type ReportRow = {
  row: number;
  email: string;
  message: string;
  resend?: { invitationId: string; who: "person" | "parent" }[];
};

function ReportTable({ caption, rows }: { caption: string; rows: ReportRow[] }) {
  return (
    <div className="max-h-64 overflow-auto border border-line">
      <table className="w-full text-sm">
        <caption className="sr-only">{caption}</caption>
        <thead className="bg-surface-muted text-left text-xs text-ink-secondary">
          <tr>
            <th className="px-3 py-2">Row</th>
            <th className="px-3 py-2">Email</th>
            <th className="px-3 py-2">Result</th>
          </tr>
        </thead>
        <tbody className="divide-y divide-line">
          {rows.map((row) => (
            <tr key={`${row.row}-${row.email}`}>
              <td className="px-3 py-2">{row.row}</td>
              <td className="px-3 py-2">{row.email || "—"}</td>
              <td className="px-3 py-2">
                <span>{row.message}</span>
                {row.resend && row.resend.length > 0 ? (
                  <span className="mt-1 flex flex-wrap gap-2">
                    {row.resend.map((t) => (
                      <ResendButton key={t.invitationId} invitationId={t.invitationId}
                        label={t.who === "parent" ? "Resend parent" : "Resend"} />
                    ))}
                  </span>
                ) : null}
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

function ResendButton({ invitationId, label }: { invitationId: string; label: string }) {
  const [pending, setPending] = useState(false);
  const [message, setMessage] = useState<{ ok: boolean; text: string } | null>(null);

  async function onClick() {
    setPending(true);
    setMessage(null);
    const result = await resendImportInvite(invitationId);
    setPending(false);
    setMessage(result.ok ? { ok: true, text: result.notice } : { ok: false, text: result.error });
  }

  return (
    <span className="inline-flex flex-col items-start gap-1">
      <button type="button" className={buttonSecondary} disabled={pending || message?.ok === true}
        onClick={() => void onClick()}>
        {pending ? "Sending..." : label}
      </button>
      {message ? (
        <span role="status" className={`text-xs ${message.ok ? "text-green-700" : "text-red-700"}`}>
          {message.text}
        </span>
      ) : null}
    </span>
  );
}
