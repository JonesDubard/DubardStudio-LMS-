import { sendInvite, type InviteDeps, type InviteResult, type Rpc } from "../invitations/sendInvite";

export type ImportPeople = "teachers" | "students";

export interface CsvRow {
    first_name?: string;
    last_name?: string;
    email?: string;
    class_name?: string;
    subject_name?: string;
    parent_email?: string;
    line?: number;
}

export interface Caller {
    userId: string;
    tenantId: string;
    roles: string[];
}

export type StartResult = { ok: true; jobId: string } | { ok: false; code: string; message: string };

export async function startCsvImport(
    db: Rpc,
    caller: Caller,
    people: ImportPeople,
    fileName: string,
    rows: CsvRow[],
): Promise<StartResult> {
    if (!caller.roles.includes("school_admin")) {
        return { ok: false, code: "not_school_admin", message: "Only a School Admin can import people." };
    }
    if (rows.length === 0) return { ok: false, code: "invalid_rows", message: "The file has no rows to import." };
    if (rows.length > 5000) return { ok: false, code: "too_many_items", message: "Import at most 5,000 rows at a time." };

    const clean = rows.map((r) => toJobRow(people, r));

    const { data, error } = await db.rpc("start_csv_import", {
        p_tenant_id: caller.tenantId,
        p_created_by: caller.userId,
        p_people: people,
        p_file_name: fileName,
        p_rows: clean,
    });
    if (error) {
        const code = /^([a-z_]+)/.exec(error.message)?.[1] ?? "import_failed";
        return { ok: false, code, message: startErrorText(code) };
    }
    return { ok: true, jobId: data as string };
}

export function startErrorText(code: string): string {
    switch (code) {
        case "import_running":
            return "An import is already running for your school. Wait until it has finished, then start this one.";
        case "not_school_admin":
            return "Only an active School Admin of this school can import people.";
        case "school_suspended":
            return "Your school is suspended, so no one can be invited.";
        case "school_cancelled":
            return "Your school is cancelled, so no one can be invited.";
        case "too_many_items":
            return "Import at most 5,000 rows at a time.";
        default:
            return "The import could not start. Try again in a moment.";
    }
}

export async function existingPeople(
    db: Rpc,
    caller: Caller,
    people: ImportPeople,
    emails: string[],
): Promise<Map<string, "already_member" | "already_invited">> {
    const out = new Map<string, "already_member" | "already_invited">();
    if (emails.length === 0) return out;
    const { data, error } = await db.rpc("csv_import_existing", {
        p_tenant_id: caller.tenantId,
        p_caller: caller.userId,
        p_people: people,
        p_emails: emails,
    });
    if (error) throw new Error(`csv_import_existing: ${error.message}`);
    for (const [email, reason] of Object.entries((data ?? {}) as Record<string, string>)) {
        if (reason === "already_member" || reason === "already_invited") out.set(email, reason);
    }
    return out;
}

const t = (v: string | undefined) => (v ?? "").trim();

export function toJobRow(people: ImportPeople, r: CsvRow): Record<string, string | number> {
    const base = {
        name: `${t(r.first_name)} ${t(r.last_name)}`.trim(),
        email: t(r.email),
        class: t(r.class_name),
        ...(Number.isInteger(r.line) && (r.line as number) > 0 ? { line: r.line as number } : {}),
    };
    return people === "students"
        ? { ...base, parent_email: t(r.parent_email) }
        : { ...base, subject: t(r.subject_name) };
}

export const REASONS: Record<string, string> = {
    invalid_email: "The email address is not valid.",
    missing_name: "The name is missing.",
    class_not_found: "That class doesn't exist in this school.",
    class_ambiguous: "More than one class has that name.",
    subject_not_found: "That subject doesn't exist in this school.",
    subject_not_in_class: "That subject isn't taught in that class.",
    class_and_subject_go_together: "Give both a class and a subject, or neither.",
    no_current_year: "The school has no current academic year yet.",
    already_member: "Already in this school.",
    already_invited: "Already has an open invite.",
    invite_closed: "The invite was revoked or expired while the import ran, so it was not sent.",
    invalid_parent_email: "The parent email is not valid. The student was still added.",
    parent_email_is_student_email: "The parent email is the student's own email. The student was still added.",
    not_school_admin: "The admin who started this import no longer has access.",
    school_suspended: "The school is suspended.",
    school_cancelled: "The school is cancelled.",
};

export function reasonText(code: string | null | undefined): string {
    if (!code) return "";
    return REASONS[code] ?? code;
}


export interface ReportItem {
    status: string;
    error: string | null;
    payload: unknown;
    result: unknown;
}

type ItemResult = {
    invitation_id?: string;
    email_problem?: string;
    parent_email_problem?: string;
    parent?: { outcome?: string; reason?: string; invitation_id?: string };
};

const NOT_SENT = /^email not sent/;

export function rowMessage(item: ReportItem): string {
    if (item.status !== "done") return reasonText(item.error);
    const r = (item.result ?? {}) as ItemResult;
    const parts: string[] = [];
    if (r.email_problem) {
        parts.push(NOT_SENT.test(r.email_problem)
            ? "Invited, but the email did not go out. Use Resend."
            : "Invited. The invite was changed while the email went out (for example, resent by an admin).");
    }
    if (r.parent?.outcome === "failed") parts.push(reasonText(r.parent.reason));
    if (r.parent_email_problem) {
        parts.push(NOT_SENT.test(r.parent_email_problem)
            ? "The parent's invite email did not go out. Use Resend parent."
            : "The parent's invite was changed while the email went out.");
    }
    return parts.join(" ");
}

export function resendTargets(item: ReportItem): { invitationId: string; who: "person" | "parent" }[] {
    if (item.status !== "done") return [];
    const r = (item.result ?? {}) as ItemResult;
    const out: { invitationId: string; who: "person" | "parent" }[] = [];
    if (r.email_problem && NOT_SENT.test(r.email_problem) && r.invitation_id) {
        out.push({ invitationId: r.invitation_id, who: "person" });
    }
    if (r.parent_email_problem && NOT_SENT.test(r.parent_email_problem) && r.parent?.invitation_id) {
        out.push({ invitationId: r.parent.invitation_id, who: "parent" });
    }
    return out;
}


export function settleResends<T extends { message: string; resend: { invitationId: string; who: "person" | "parent" }[] }>(
    rows: T[],
    invites: { id: string; status: string; sent_at: string | null }[],
): T[] {
    const byId = new Map(invites.map((i) => [i.id, i]));
    return rows.map((row) => {
        const notes: string[] = [];
        const resend = row.resend.filter((t) => {
            const inv = byId.get(t.invitationId);
            if (!inv) return true;
            const whose = t.who === "parent" ? "The parent's invite" : "The invite";
            if (inv.status === "accepted") notes.push(`${whose} has been accepted since.`);
            else if (inv.status !== "pending") notes.push(`${whose} was closed since.`);
            else if (inv.sent_at) notes.push(`${whose} was sent again since.`);
            else return true;
            return false;
        });
        return notes.length === 0 ? row : { ...row, resend, message: `${row.message} ${notes.join(" ")}` };
    });
}

// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Reader = { from: (table: any) => any };

export async function resendImportedInvite(
    caller: Caller,
    invitationId: string,
    deps: InviteDeps & { read: Reader },
): Promise<InviteResult> {
    const refuse = (code: string): InviteResult => ({ ok: false, code, message: code });
    if (!caller.roles.includes("school_admin")) return refuse("not_school_admin");


    const { data: me } = await deps.read
        .from("memberships")
        .select("id")
        .eq("profile_id", caller.userId)
        .eq("tenant_id", caller.tenantId)
        .eq("role", "school_admin")
        .eq("status", "active")
        .maybeSingle();
    if (!me) return refuse("not_school_admin");
    const { data: profile } = await deps.read
        .from("profiles")
        .select("id")
        .eq("id", caller.userId)
        .eq("tenant_id", caller.tenantId)
        .eq("status", "active")
        .maybeSingle();
    if (!profile) return refuse("not_school_admin");

    const { data: open } = await deps.read
        .from("invitations")
        .select("email, role")
        .eq("id", invitationId)
        .eq("tenant_id", caller.tenantId)
        .eq("status", "pending")
        .not("job_id", "is", null)
        .maybeSingle();
    const inv = open as { email?: string | null; role?: string } | null;
    if (!inv?.email || !["teacher", "student", "parent"].includes(String(inv.role))) return refuse("no_open_invite");

    const { data: school } = await deps.read
        .from("tenants")
        .select("name, subdomain, logo_url, primary_color")
        .eq("id", caller.tenantId)
        .maybeSingle();
    const s = school as { name: string; subdomain: string | null; logo_url: string | null; primary_color: string | null } | null;
    if (!s) return refuse("school_not_found");

    return sendInvite(
        {
            tenantId: caller.tenantId,
            schoolName: s.name,
            schoolSubdomain: s.subdomain,
            logoUrl: s.logo_url,
            primaryColor: s.primary_color,
            email: inv.email,
            role: inv.role as "teacher" | "student" | "parent",
            invitedBy: caller.userId,
        },
        deps,
    );
}
