import { describe, expect, it } from "vitest";
import type { Rpc } from "../../lib/invitations/sendInvite";
import type { EmailSender } from "../../lib/email/resend";
import type { Caller } from "../../lib/invitations/teacherInvite";
import {
    inviteParent,
    parentInviteError,
    resendParentInvite,
} from "../../lib/invitations/parentInvite";

const SCHOOL_A = "a0000000-0000-4000-8000-000000000000";
const SCHOOL_B = "b0000000-0000-4000-8000-000000000000";
const ADMIN_A = "a0000000-0000-4000-8000-000000000001";
const ADMIN_B = "b0000000-0000-4000-8000-000000000001";

type Row = Record<string, unknown>;

function fakeDb() {
    const tables: Record<string, Row[]> = {
        tenants: [
            { id: SCHOOL_A, name: "School A", subdomain: "school-a", logo_url: null, primary_color: null },
            { id: SCHOOL_B, name: "School B", subdomain: "school-b", logo_url: null, primary_color: null },
        ],
        profiles: [
            { id: ADMIN_A, full_name: "Admin A" },
            { id: ADMIN_B, full_name: "Admin B" },
        ],
        memberships: [
            { id: "m1", profile_id: ADMIN_A, tenant_id: SCHOOL_A, role: "school_admin", status: "active" },
            { id: "m2", profile_id: ADMIN_B, tenant_id: SCHOOL_B, role: "school_admin", status: "active" },
        ],
        invitations: [],
    };
    const members = new Set<string>();
    const calls: { fn: string; role?: unknown }[] = [];
    let n = 0;

    const db: Rpc = {
        async rpc(fn, a) {
            calls.push({ fn, role: a.p_role });
            const email = String(a.p_email ?? "").trim().toLowerCase();
            const open = () =>
                tables.invitations.find(
                    (r) => r.tenant_id === a.p_tenant_id && r.email === email && r.role === a.p_role && r.status === "pending",
                );
            const add = () => {
                const row = { id: `inv-${++n}`, tenant_id: a.p_tenant_id, email, role: a.p_role, token_hash: a.p_token_hash, status: "pending", sent_at: null };
                tables.invitations.push(row);
                return { data: [{ invitation_id: row.id, reused: false }], error: null };
            };
            if (fn === "create_school_invitation") {
                const admin = tables.memberships.find(
                    (m) => m.profile_id === a.p_invited_by && m.tenant_id === a.p_tenant_id
                        && m.role === "school_admin" && m.status === "active",
                );
                if (!admin) return { data: null, error: { message: "not_school_admin: only an active School Admin of this school can invite" } };
                if (members.has(`${a.p_tenant_id}|${a.p_role}|${email}`)) return { data: null, error: { message: `already_member: ${email} already has this role` } };
                if (open()) return { data: null, error: { message: `already_invited: ${email} already has an open invite` } };
                return add();
            }
            if (fn === "upsert_invitation") {
                const hit = open();
                if (!hit) return add();
                hit.token_hash = a.p_token_hash;
                hit.sent_at = null;
                return { data: [{ invitation_id: hit.id, reused: true }], error: null };
            }
            if (fn === "mark_invitation_sent") {
                const r = tables.invitations.find((x) => x.id === a.p_invitation_id && x.token_hash === a.p_token_hash);
                if (r) r.sent_at = "now";
                return { data: Boolean(r), error: null };
            }
            throw new Error(`unexpected rpc ${fn}`);
        },
    };

    const read = {
        from(table: string) {
            const filters: [string, unknown][] = [];
            const q = {
                select: () => q,
                eq: (col: string, val: unknown) => {
                    filters.push([col, val]);
                    return q;
                },
                maybeSingle: async () => ({
                    data: (tables[table] ?? []).find((r) => filters.every(([c, v]) => r[c] === v)) ?? null,
                    error: null,
                }),
            };
            return q;
        },
    };

    return { db, read, tables, members, calls };
}

function fakeMail(fail = false) {
    const sent: { to: string; acceptUrl: string; roleLabel: string }[] = [];
    const send: EmailSender = async (to, _template, data) => {
        if (fail) return { ok: false, error: "resend_500" };
        const d = data as { acceptUrl: string; roleLabel: string };
        sent.push({ to, acceptUrl: d.acceptUrl, roleLabel: d.roleLabel });
        return { ok: true, id: "e1" };
    };
    return { send, sent };
}

let tok = 0;
function deps(f: ReturnType<typeof fakeDb>, send: EmailSender) {
    return {
        db: f.db,
        read: f.read,
        send,
        newToken: () => `parent-token-${String(++tok).padStart(4, "0")}-padding`,
        acceptUrl: (t: string, sub?: string | null) => `https://${sub}.test/invite/${t}`,
    };
}

const adminA: Caller = { userId: ADMIN_A, tenantId: SCHOOL_A, roles: ["school_admin"] };
const adminB: Caller = { userId: ADMIN_B, tenantId: SCHOOL_B, roles: ["school_admin"] };

describe("inviteParent (US-033.1)", () => {
    it("sends one parent invite through the shared send-invite function", async () => {
        const f = fakeDb();
        const mail = fakeMail();
        const r = await inviteParent(adminA, " Mum@Example.test ", deps(f, mail.send));
        expect(r).toMatchObject({ ok: true, sent: true, reused: false });
        expect(f.tables.invitations).toHaveLength(1);
        expect(f.tables.invitations[0]).toMatchObject({ tenant_id: SCHOOL_A, role: "parent", email: "mum@example.test", sent_at: "now" });
        expect(f.calls[0]).toEqual({ fn: "create_school_invitation", role: "parent" });
        expect(mail.sent).toEqual([
            expect.objectContaining({ to: "mum@example.test", roleLabel: "parent" }),
        ]);
        expect(mail.sent[0].acceptUrl).toMatch(/^https:\/\/school-a\.test\/invite\//);
    });

    it("no duplicate invites: a second invite to the same email sends nothing", async () => {
        const f = fakeDb();
        const mail = fakeMail();
        await inviteParent(adminA, "mum@example.test", deps(f, mail.send));
        const again = await inviteParent(adminA, "MUM@example.test", deps(f, mail.send));
        expect(again).toMatchObject({ ok: false, code: "already_invited" });
        expect(f.tables.invitations).toHaveLength(1);
        expect(mail.sent).toHaveLength(1);
    });

    it("US-033.3: a parent already in this school gets no new invite", async () => {
        const f = fakeDb();
        f.members.add(`${SCHOOL_A}|parent|mum@example.test`);
        const mail = fakeMail();
        const r = await inviteParent(adminA, "mum@example.test", deps(f, mail.send));
        expect(r).toMatchObject({ ok: false, code: "already_member" });
        expect(f.tables.invitations).toHaveLength(0);
        expect(mail.sent).toHaveLength(0);
        expect(parentInviteError("already_member")).toContain("link a child");
    });

    it("a teacher at this school can still be invited as a parent (a different role)", async () => {
        const f = fakeDb();
        f.members.add(`${SCHOOL_A}|teacher|both@example.test`);
        const r = await inviteParent(adminA, "both@example.test", deps(f, fakeMail().send));
        expect(r).toMatchObject({ ok: true, sent: true });
    });

    it("a teacher or a parent can't invite, and nothing reaches the database", async () => {
        for (const roles of [["teacher"], ["parent"]]) {
            const f = fakeDb();
            const mail = fakeMail();
            const caller: Caller = { userId: "x1", tenantId: SCHOOL_A, roles };
            expect(await inviteParent(caller, "x@example.test", deps(f, mail.send))).toMatchObject({ ok: false, code: "not_school_admin" });
            expect(f.calls).toHaveLength(0);
            expect(mail.sent).toHaveLength(0);
        }
    });

    it("another school's admin only ever invites into their own school", async () => {
        const f = fakeDb();
        await inviteParent(adminB, "x@example.test", deps(f, fakeMail().send));
        expect(f.tables.invitations.map((r) => r.tenant_id)).toEqual([SCHOOL_B]);
    });

    it("a failed email keeps the invitation, unsent, so it can be resent", async () => {
        const f = fakeDb();
        const r = await inviteParent(adminA, "x@example.test", deps(f, fakeMail(true).send));
        expect(r).toMatchObject({ ok: true, sent: false });
        expect(f.tables.invitations[0].sent_at).toBeNull();
    });
});

describe("resendParentInvite (US-033.1)", () => {
    it("resends the same parent invitation with a new link", async () => {
        const f = fakeDb();
        const mail = fakeMail();
        await inviteParent(adminA, "mum@example.test", deps(f, mail.send));
        const id = String(f.tables.invitations[0].id);
        const r = await resendParentInvite(adminA, id, deps(f, mail.send));
        expect(r).toMatchObject({ ok: true, sent: true, reused: true, invitationId: id });
        expect(f.tables.invitations).toHaveLength(1);
        expect(mail.sent).toHaveLength(2);
        expect(mail.sent[1].acceptUrl).not.toBe(mail.sent[0].acceptUrl);
    });

    it("only resends parent invites: a teacher invite id is 'not open' here", async () => {
        const f = fakeDb();
        f.tables.invitations.push({ id: "t-inv", tenant_id: SCHOOL_A, email: "t@example.test", role: "teacher", status: "pending" });
        const mail = fakeMail();
        const r = await resendParentInvite(adminA, "t-inv", deps(f, mail.send));
        expect(r).toMatchObject({ ok: false, code: "no_open_invite" });
        expect(mail.sent).toHaveLength(0);
    });

    it("another school's admin can't resend this school's parent invite", async () => {
        const f = fakeDb();
        await inviteParent(adminA, "mum@example.test", deps(f, fakeMail().send));
        const mail = fakeMail();
        const r = await resendParentInvite(adminB, String(f.tables.invitations[0].id), deps(f, mail.send));
        expect(r).toMatchObject({ ok: false, code: "no_open_invite" });
        expect(mail.sent).toHaveLength(0);
    });
});

describe("two resends at the same moment (mark_invitation_sent returns false)", () => {
    it("only the newest link is marked sent; the older email can't mark it", async () => {
        const f = fakeDb();
        await inviteParent(adminA, "mum@example.test", deps(f, fakeMail().send));
        const id = String(f.tables.invitations[0].id);

        let racing = true;
        const marks: unknown[] = [];
        const db: Rpc = {
            async rpc(fn, a) {
                const r = await f.db.rpc(fn, a);
                if (fn === "mark_invitation_sent") marks.push(r.data);
                return r;
            },
        };
        const send: EmailSender = async () => {
            if (racing) {
                racing = false;
                await resendParentInvite(adminA, id, { ...deps(f, fakeMail().send), db });
            }
            return { ok: true, id: "e" };
        };
        await resendParentInvite(adminA, id, { ...deps(f, send), db });

        expect(marks).toEqual([true, false]);
        expect(f.tables.invitations).toHaveLength(1);
        expect(f.tables.invitations[0].sent_at).toBe("now");
    });
});

describe("parentInviteError", () => {
    it("speaks about parents, and falls back to the shared sentences", () => {
        expect(parentInviteError("not_school_admin")).toContain("invite parents");
        expect(parentInviteError("no_open_invite")).toContain("parent may have accepted");
        expect(parentInviteError("already_invited")).toContain("Resend");
        expect(parentInviteError("something_new")).toBe("The invite was not sent. Try again in a moment.");
    });
});
