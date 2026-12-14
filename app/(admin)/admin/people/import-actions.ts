"use server";

import { revalidatePath } from "next/cache";
import Papa from "papaparse";
import { z } from "zod";
import { readAccessTokenClaims } from "@/lib/auth/claims";
import { assertNotSyntheticEmail } from "@/lib/auth/synthetic-email";
import {
  existingPeople,
  reasonText,
  resendImportedInvite,
  resendTargets,
  rowMessage,
  settleResends,
  startCsvImport,
  type CsvRow as JobCsvRow,
  type ImportPeople,
} from "@/lib/import/csv-import-job";
import { createAdminClient } from "@/lib/supabase/admin";
import { createClient } from "@/lib/supabase/server";

const ROW_LIMIT = 5000;
const MAX_FILE_BYTES = 900 * 1024;
const PAGE_SIZE = 50;
const emailSchema = z.string().trim().email().max(320);
const idSchema = z.string().uuid();

export type ImportRole = "student" | "teacher";

export type ImportRowResult = {
  row: number;
  email: string;
  ok: boolean;
  message: string;
};

export type CheckPeopleResult =
  | { ok: false; error: string }
  | {
    ok: true;
    ready: number;
    rows: ImportRowResult[];
    notes: ImportRowResult[];
  };

export type ImportPeopleResult =
  | { ok: false; error: string }
  | { ok: true; jobId: string; queued: number; rows: ImportRowResult[] };

const STUDENT_COLUMNS = ["first_name", "last_name", "email", "class_name"] as const;
const TEACHER_COLUMNS = [...STUDENT_COLUMNS, "subject_name"] as const;

function fail(error: string): { ok: false; error: string } {
  return { ok: false, error };
}

type AdminSession = { tenantId: string; userId: string; roles: string[] };

async function requireSchoolAdmin(): Promise<AdminSession | { ok: false; error: string }> {
  const supabase = await createClient();
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData.user) return fail("You need to sign in again.");
  const { data: sessionData, error: sessionError } = await supabase.auth.getSession();
  const accessToken = sessionData.session?.access_token;
  if (sessionError || !accessToken) return fail("You need to sign in again.");
  const claims = readAccessTokenClaims(accessToken);
  if (!claims.tenantId || !claims.app_roles.includes("school_admin")) {
    return fail("Only a school admin can import people.");
  }
  return { tenantId: claims.tenantId, userId: userData.user.id, roles: claims.app_roles };
}

type CsvRow = Record<string, string | undefined>;

function cell(row: CsvRow, key: string): string {
  return (row[key] ?? "").trim();
}

const peopleOf = (role: ImportRole): ImportPeople => (role === "student" ? "students" : "teachers");

type Checked =
  | { ok: false; error: string }
  | { ok: true; session: AdminSession; fileName: string; good: JobCsvRow[]; refused: ImportRowResult[]; notes: ImportRowResult[] };

async function readAndCheck(role: ImportRole, formData: FormData): Promise<Checked> {
  if (role !== "student" && role !== "teacher") return fail("That import is not available.");
  const session = await requireSchoolAdmin();
  if ("ok" in session) return session;

  const file = formData.get("file");
  if (!(file instanceof File)) return fail("Choose a CSV file.");
  if (file.size > MAX_FILE_BYTES) return fail("That file is larger than 900 KB. Split it into smaller files.");
  const text = await file.text();

  const parsed = Papa.parse<CsvRow>(text, {
    header: true,
    skipEmptyLines: "greedy",
    transformHeader: (header) => header.trim().toLowerCase(),
  });
  const fields = parsed.meta.fields ?? [];
  const required = role === "student" ? STUDENT_COLUMNS : TEACHER_COLUMNS;
  const missing = required.filter((column) => !fields.includes(column));
  if (missing.length > 0) {
    return fail(`The CSV needs these columns: ${missing.join(", ")}.`);
  }
  const data = parsed.data;
  if (data.length === 0) return fail("The CSV has no rows to import.");
  if (data.length > ROW_LIMIT) {
    return fail(`Import up to ${ROW_LIMIT.toLocaleString("en")} rows at a time.`);
  }

  const supabase = await createClient();
  const [classResult, subjectResult, linkResult] = await Promise.all([
    supabase.from("classes").select("id, name"),
    supabase.from("subjects").select("id, name"),
    supabase.from("class_subjects").select("id, class_id, subject_id"),
  ]);
  if (classResult.error) return fail(classResult.error.message);
  if (subjectResult.error) return fail(subjectResult.error.message);
  if (linkResult.error) return fail(linkResult.error.message);

  const classesByName = new Map<string, { id: string }[]>();
  for (const row of classResult.data ?? []) {
    const key = String(row.name).trim().toLowerCase();
    const list = classesByName.get(key) ?? [];
    list.push({ id: String(row.id) });
    classesByName.set(key, list);
  }
  const subjectsByName = new Map<string, string>();
  for (const row of subjectResult.data ?? []) {
    subjectsByName.set(String(row.name).trim().toLowerCase(), String(row.id));
  }
  const linkByPair = new Map<string, string>();
  for (const row of linkResult.data ?? []) {
    linkByPair.set(`${row.class_id}:${row.subject_id}`, String(row.id));
  }

  const emails = data.map((raw) => cell(raw, "email").toLowerCase()).filter((e) => e !== "");
  let existing: Map<string, "already_member" | "already_invited">;
  try {
    existing = await existingPeople(createAdminClient(), session, peopleOf(role), emails);
  } catch {
    return fail("The file could not be checked. Try again in a moment.");
  }

  const seen = new Set<string>();
  const refused: ImportRowResult[] = [];
  const notes: ImportRowResult[] = [];
  const good: JobCsvRow[] = [];

  for (const [index, raw] of data.entries()) {
    const rowNumber = index + 2; // row 1 is the header
    const email = cell(raw, "email").toLowerCase();
    const parentEmail = cell(raw, "parent_email").toLowerCase();
    let problem = validateRow({
      role,
      email,
      firstName: cell(raw, "first_name"),
      lastName: cell(raw, "last_name"),
      className: cell(raw, "class_name"),
      subjectName: cell(raw, "subject_name"),
      seen,
      classesByName,
      subjectsByName,
      linkByPair,
    });
    const already = existing.get(email);
    if (!problem && already) {
      problem = reasonText(already);
      if (role === "student" && parentEmail) problem += " To link a parent, use People, then Parents.";
    }
    if (problem) {
      refused.push({ row: rowNumber, email, ok: false, message: problem });
      continue;
    }
    seen.add(email);
    if (role === "student" && parentEmail) {
      if (
        !emailSchema.safeParse(parentEmail).success ||
        assertNotSyntheticEmail(parentEmail)
      ) {
        notes.push({ row: rowNumber, email, ok: true, message: reasonText("invalid_parent_email") });
      } else if (parentEmail === email) {
        notes.push({ row: rowNumber, email, ok: true, message: reasonText("parent_email_is_student_email") });
      }
    }
    good.push({
      first_name: cell(raw, "first_name"),
      last_name: cell(raw, "last_name"),
      email,
      class_name: cell(raw, "class_name"),
      subject_name: cell(raw, "subject_name"),
      parent_email: parentEmail,
      line: rowNumber,
    });
  }

  return { ok: true, session, fileName: file.name, good, refused, notes };
}

/** Step 1: check the file and show what will happen. Nothing is saved and no one is emailed. */
export async function checkPeopleCsv(role: ImportRole, formData: FormData): Promise<CheckPeopleResult> {
  const checked = await readAndCheck(role, formData);
  if (!checked.ok) return checked;
  return { ok: true, ready: checked.good.length, rows: checked.refused, notes: checked.notes };
}

/** Step 2, after the admin confirms: check the same file again, then start the job. */
export async function importPeopleCsv(role: ImportRole, formData: FormData): Promise<ImportPeopleResult> {
  const checked = await readAndCheck(role, formData);
  if (!checked.ok) return checked;
  if (checked.good.length === 0) return { ok: true, jobId: "", queued: 0, rows: checked.refused };

  const started = await startCsvImport(
    createAdminClient(),
    checked.session,
    peopleOf(role),
    checked.fileName,
    checked.good,
  );
  if (!started.ok) return fail(started.message);

  revalidatePath("/admin/people/students");
  revalidatePath("/admin/people/teachers");
  return { ok: true, jobId: started.jobId, queued: checked.good.length, rows: checked.refused };
}

function validateRow(input: {
  role: ImportRole;
  email: string;
  firstName: string;
  lastName: string;
  className: string;
  subjectName: string;
  seen: Set<string>;
  classesByName: Map<string, { id: string }[]>;
  subjectsByName: Map<string, string>;
  linkByPair: Map<string, string>;
}): string | null {
  if (!input.firstName || !input.lastName) return "First name and last name are required.";
  if (!emailSchema.safeParse(input.email).success) return "Enter a valid email address.";
  const reserved = assertNotSyntheticEmail(input.email);
  if (reserved) return reserved;
  if (input.seen.has(input.email)) return "That email is repeated in this file.";

  if (input.role === "teacher") {
    if (!input.className && !input.subjectName) return null;
    if (!input.className || !input.subjectName) return reasonText("class_and_subject_go_together");
  } else if (!input.className) {
    return "Class name is required.";
  }

  const matches = input.classesByName.get(input.className.toLowerCase()) ?? [];
  if (matches.length === 0) return `No class is named ${input.className}.`;
  if (matches.length > 1) return `More than one class is named ${input.className}.`;
  const classId = matches[0].id;

  if (input.role === "student") return null;
  const subjectId = input.subjectsByName.get(input.subjectName.toLowerCase());
  if (!subjectId) return `No subject is named ${input.subjectName}.`;
  if (!input.linkByPair.get(`${classId}:${subjectId}`)) {
    return `${input.subjectName} is not linked to ${input.className}.`;
  }
  return null;
}

// ---------------------------------------------------------------------------
// Progress, report, recent imports and resend
// ---------------------------------------------------------------------------

export type ImportProgress =
  | { ok: false; error: string }
  | {
    ok: true;
    status: "queued" | "processing" | "completed" | "failed";
    label: string; // "230 of 500"
    total: number;
    done: number;
    skipped: number;
    failed: number;
    problems: {
      row: number;
      email: string;
      status: string;
      message: string;
      resend: { invitationId: string; who: "person" | "parent" }[];
    }[];
    page: number;
    hasMore: boolean;
  };

export async function getImportProgress(jobId: string, page = 0): Promise<ImportProgress> {
  const id = idSchema.safeParse(jobId);
  if (!id.success) return fail("That import was not found.");
  const session = await requireSchoolAdmin();
  if ("ok" in session) return session;

  const supabase = await createClient();
  const job = await supabase
    .from("jobs")
    .select("status, total_items, done_items, skipped_items, failed_items")
    .eq("id", id.data)
    .eq("kind", "csv_import")
    .maybeSingle<{
      status: "queued" | "processing" | "completed" | "failed"; total_items: number;
      done_items: number; skipped_items: number; failed_items: number
    }>();
  if (job.error) return fail(job.error.message);
  if (!job.data) return fail("That import was not found.");

  const p = Math.max(0, Math.floor(page));
  const items = await supabase
    .from("job_items")
    .select("item_no, status, error, payload, result")
    .eq("job_id", id.data)
    .or("status.in.(skipped,failed),result->>needs_attention.eq.true")
    .order("item_no")
    .range(p * PAGE_SIZE, p * PAGE_SIZE + PAGE_SIZE); // one extra row tells us if there is a next page
  if (items.error) return fail(items.error.message);

  const rows = items.data ?? [];
  const j = job.data;
  let problems = rows.slice(0, PAGE_SIZE).map((r) => ({
    row: Number((r.payload as { line?: number })?.line ?? r.item_no),
    email: String((r.payload as { email?: string })?.email ?? ""),
    status: String(r.status),
    message: rowMessage(r),
    resend: resendTargets(r),
  }));
  const ids = [...new Set(problems.flatMap((p) => p.resend.map((t) => t.invitationId)))];
  if (ids.length > 0) {
    const inv = await supabase.from("invitations").select("id, status, sent_at").in("id", ids);
    if (!inv.error) {
      problems = settleResends(problems, (inv.data ?? []) as { id: string; status: string; sent_at: string | null }[]);
    }
  }
  return {
    ok: true,
    status: j.status,
    label: `${j.done_items + j.skipped_items + j.failed_items} of ${j.total_items}`,
    total: j.total_items,
    done: j.done_items,
    skipped: j.skipped_items,
    failed: j.failed_items,
    page: p,
    hasMore: rows.length > PAGE_SIZE,
    problems,
  };
}

export type RecentImport = {
  jobId: string;
  fileName: string;
  status: "queued" | "processing" | "completed" | "failed";
  createdAt: string;
  label: string;
};

export async function listRecentImports(role: ImportRole): Promise<{ ok: true; imports: RecentImport[] } | { ok: false; error: string }> {
  if (role !== "student" && role !== "teacher") return fail("That import is not available.");
  const session = await requireSchoolAdmin();
  if ("ok" in session) return session;
  const supabase = await createClient();
  const res = await supabase
    .from("jobs")
    .select("id, status, details, created_at, total_items, done_items, skipped_items, failed_items")
    .eq("kind", "csv_import")
    .eq("details->>people", peopleOf(role))
    .order("created_at", { ascending: false })
    .limit(5);
  if (res.error) return fail(res.error.message);
  return {
    ok: true,
    imports: (res.data ?? []).map((j) => ({
      jobId: String(j.id),
      fileName: String((j.details as { file_name?: string } | null)?.file_name || "CSV file"),
      status: j.status as RecentImport["status"],
      createdAt: String(j.created_at),
      label: `${Number(j.done_items) + Number(j.skipped_items) + Number(j.failed_items)} of ${Number(j.total_items)}`,
    })),
  };
}

export async function resendImportInvite(invitationId: string): Promise<{ ok: true; notice: string } | { ok: false; error: string }> {
  if (!idSchema.safeParse(invitationId).success) return fail("That invite is no longer open.");
  const session = await requireSchoolAdmin();
  if ("ok" in session) return session;
  const admin = createAdminClient();
  const result = await resendImportedInvite(session, invitationId, { db: admin, read: admin });
  if (!result.ok) {
    return fail(result.code === "no_open_invite"
      ? "That invite is no longer open. The person may have accepted it already."
      : result.code === "not_school_admin"
        ? "Only an active School Admin of this school can resend invites."
        : "The invite was not sent. Try again in a moment.");
  }
  if (!result.sent) return fail("The email did not go out. Try again in a moment.");
  return { ok: true, notice: "Sent again. The old link no longer works." };
}
