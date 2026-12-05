import { type ClaimedItem, type Db, type ItemOutcome, rpc } from "./types.ts";

export interface SchoolInfo {
    id: string;
    name: string;
    subdomain: string;
    logoUrl: string | null;
    primaryColor: string | null;
}

export interface InviteEmail {
    to: string;
    role: "teacher" | "student" | "parent";
    acceptUrl: string;
    school: SchoolInfo;
    inviteeName?: string;
    idempotencyKey: string;
}

export type SendInviteEmail = (mail: InviteEmail) => Promise<{ ok: true } | { ok: false; error: string }>;

export interface CsvImportDeps {
    sendEmail: SendInviteEmail;
    acceptUrl: (token: string, subdomain: string) => string;
    newToken?: () => string;
}

interface RowResult {
    outcome: "done" | "skipped" | "failed";
    reason?: string;
    invitation_id?: string;
    send?: boolean;
    parent?: { outcome: string; invitation_id?: string; send?: boolean; reason?: string };
}

export function newToken(): string {
    const bytes = crypto.getRandomValues(new Uint8Array(32));
    return btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export async function hashToken(token: string): Promise<string> {
    const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(token));
    return Array.from(new Uint8Array(digest)).map((b) => b.toString(16).padStart(2, "0")).join("");
}

export function csvImportHandler(deps: CsvImportDeps) {
    const schools = new Map<string, SchoolInfo>();

    async function school(db: Db, tenantId: string): Promise<SchoolInfo> {
        let s = schools.get(tenantId);
        if (!s) {
            const { data, error } = await db.from("tenants")
                .select("name, subdomain, logo_url, primary_color").eq("id", tenantId).single();
            if (error || !data) throw new Error(`school ${tenantId} not found: ${error?.message ?? "no row"}`);
            const row = data as { name: string; subdomain: string; logo_url: string | null; primary_color: string | null };
            s = { id: tenantId, name: row.name, subdomain: row.subdomain, logoUrl: row.logo_url, primaryColor: row.primary_color };
            schools.set(tenantId, s);
        }
        return s;
    }

    return async (db: Db, item: ClaimedItem): Promise<ItemOutcome> => {
        const make = deps.newToken ?? newToken;
        const token = make();
        const parentToken = make();
        const r = await rpc<RowResult>(db, "import_csv_row", {
            p_job_id: item.jobId,
            p_item_no: item.itemNo,
            p_token_hash: await hashToken(token),
            p_parent_token_hash: await hashToken(parentToken),
        });

        if (r.outcome !== "done") {
            return { status: r.outcome, error: r.reason ?? r.outcome, result: r as unknown as Record<string, unknown> };
        }

        const s = await school(db, item.tenantId);
        const role = item.details.people === "teachers" ? "teacher" : "student";
        const result: Record<string, unknown> = { ...r };

        async function email(invitationId: string, to: string, tok: string, who: InviteEmail["role"], name?: string) {
            const h = await hashToken(tok);
            const mail = await deps.sendEmail({
                to, role: who, acceptUrl: deps.acceptUrl(tok, s.subdomain), school: s,
                inviteeName: name, idempotencyKey: `invite-${invitationId}-${h.slice(0, 16)}`,
            });
            if (!mail.ok) return `email not sent: ${mail.error}`;
            const { data, error } = await db.rpc("mark_invitation_sent", { p_invitation_id: invitationId, p_token_hash: h });
            if (error) return "email sent, sent_at not saved";
            if (data === false) return "email sent, but the invite changed meanwhile";
            return null;
        }

        if (r.send && r.invitation_id) {
            const problem = await email(r.invitation_id, String(item.payload.email).trim().toLowerCase(), token, role,
                String(item.payload.name ?? "").trim() || undefined);
            if (problem) result.email_problem = problem;
        }
        if (r.parent?.send && r.parent.invitation_id) {
            const problem = await email(r.parent.invitation_id, String(item.payload.parent_email).trim().toLowerCase(),
                parentToken, "parent");
            if (problem) result.parent_email_problem = problem;
        }
        if (result.email_problem || result.parent_email_problem || r.parent?.outcome === "failed") {
            result.needs_attention = true;
        }
        return { status: "done", error: null, result };
    };
}
