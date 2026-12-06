import { describe, expect, it } from "vitest";
import {
    existingPeople,
    reasonText,
    resendImportedInvite,
    resendTargets,
    rowMessage,
    settleResends,
    startCsvImport,
} from "../../lib/import/csv-import-job";

const admin = { userId: "u1", tenantId: "t1", roles: ["school_admin"] };

function fakeDb(result: { data?: unknown; error?: { message: string } | null }) {
    const calls: { fn: string; args: Record<string, unknown> }[] = [];
    return {
        calls,
        rpc: (fn: string, args: Record<string, unknown>) => {
            calls.push({ fn, args });
            return Promise.resolve({ data: result.data ?? null, error: result.error ?? null });
        },
    };
}

describe("startCsvImport", () => {
    it("refuses a teacher without calling the database", async () => {
        const db = fakeDb({ data: "job" });
        const r = await startCsvImport(db, { ...admin, roles: ["teacher"] }, "students", "f.csv", [{ first_name: "A", email: "a@x.org" }]);
        expect(r).toMatchObject({ ok: false, code: "not_school_admin" });
        expect(db.calls).toHaveLength(0);
    });

    it("sends only the known columns, with the school from the token", async () => {
        const db = fakeDb({ data: "job-1" });
        const rows = [{ first_name: " Ama ", last_name: "Kollie", email: "a@x.org", class_name: "JSS 1", line: 2, extra: "x" }];
        const r = await startCsvImport(db, admin, "students", "f.csv", rows);
        expect(r).toEqual({ ok: true, jobId: "job-1" });
        expect(db.calls[0].args).toMatchObject({ p_tenant_id: "t1", p_created_by: "u1", p_people: "students" });
        expect(db.calls[0].args.p_rows).toEqual([{ name: "Ama Kollie", email: "a@x.org", class: "JSS 1", line: 2, parent_email: "" }]);
    });

    it("teacher rows carry class and subject, never a parent", async () => {
        const db = fakeDb({ data: "job-2" });
        await startCsvImport(db, admin, "teachers", "t.csv",
            [{ first_name: "T", last_name: "One", email: "t@x.org", class_name: "JSS 1", subject_name: "Maths", parent_email: "p@x.org" }]);
        expect(db.calls[0].args.p_rows).toEqual([{ name: "T One", email: "t@x.org", class: "JSS 1", subject: "Maths" }]);
    });

    it("passes the database's error code on, as a sentence, never the raw message", async () => {
        const db = fakeDb({ error: { message: "not_school_admin: only an active School Admin of this school can import" } });
        const r = await startCsvImport(db, admin, "students", "f.csv", [{ first_name: "A", email: "a@x.org" }]);
        expect(r).toMatchObject({ ok: false, code: "not_school_admin", message: "Only an active School Admin of this school can import people." });
    });

    it("a second import while one runs gets a clear sentence", async () => {
        const db = fakeDb({ error: { message: "import_running: this school already has an import in progress" } });
        const r = await startCsvImport(db, admin, "students", "f.csv", [{ first_name: "A", email: "a@x.org" }]);
        expect(r).toMatchObject({ ok: false, code: "import_running" });
        expect(r.ok ? "" : r.message).toMatch(/already running/);
    });
});

describe("report helpers", () => {
    it("reason codes become sentences, unknown ones pass through", () => {
        expect(reasonText("class_not_found")).toBe("That class doesn't exist in this school.");
        expect(reasonText("crashed the worker 3 times, skipped")).toBe("crashed the worker 3 times, skipped");
    });
});

describe("existingPeople", () => {
    it("asks the database once for the whole file and keeps only known reasons", async () => {
        const db = fakeDb({ data: { "a@x.org": "already_member", "b@x.org": "already_invited", "c@x.org": "odd" } });
        const m = await existingPeople(db, admin, "students", ["a@x.org", "b@x.org", "c@x.org"]);
        expect(db.calls).toHaveLength(1);
        expect(db.calls[0]).toEqual({
            fn: "csv_import_existing",
            args: { p_tenant_id: "t1", p_caller: "u1", p_people: "students", p_emails: ["a@x.org", "b@x.org", "c@x.org"] }
        });
        expect([...m.entries()]).toEqual([["a@x.org", "already_member"], ["b@x.org", "already_invited"]]);
    });
    it("an empty file needs no call", async () => {
        const db = fakeDb({ data: {} });
        expect((await existingPeople(db, admin, "teachers", [])).size).toBe(0);
        expect(db.calls).toHaveLength(0);
    });
});

describe("report rows", () => {
    const item = (result: unknown, status = "done", error: string | null = null) => ({ status, error, payload: {}, result });

    it("a failed or skipped row shows its reason", () => {
        expect(rowMessage(item(null, "skipped", "already_member"))).toBe("Already in this school.");
        expect(resendTargets(item(null, "failed", "invalid_email"))).toEqual([]);
    });
    it("an email that did not go out offers Resend", () => {
        const i = item({ invitation_id: "inv-s", email_problem: "email not sent: provider_unavailable" });
        expect(rowMessage(i)).toMatch(/did not go out/);
        expect(resendTargets(i)).toEqual([{ invitationId: "inv-s", who: "person" }]);
    });
    it("a parent email that did not go out is shown, with its own Resend", () => {
        const i = item({
            invitation_id: "inv-s", parent: { outcome: "invited", invitation_id: "inv-p" },
            parent_email_problem: "email not sent: not_configured"
        });
        expect(rowMessage(i)).toMatch(/parent's invite email did not go out/);
        expect(resendTargets(i)).toEqual([{ invitationId: "inv-p", who: "parent" }]);
    });
    it("an invite that changed while sending is explained, with no Resend", () => {
        const i = item({ invitation_id: "inv-s", email_problem: "email sent, but the invite changed meanwhile" });
        expect(rowMessage(i)).toMatch(/changed while the email went out/);
        expect(resendTargets(i)).toEqual([]);
    });
    it("a bad parent email is explained on a done row", () => {
        expect(rowMessage(item({ parent: { outcome: "failed", reason: "invalid_parent_email" } })))
            .toBe("The parent email is not valid. The student was still added.");
    });
});

describe("resendImportedInvite", () => {
    function reader(rows: Record<string, unknown>) {
        const filters: Record<string, unknown[]> = {};
        return {
            filters,
            from: (table: string) => {
                const q = {
                    select: () => q,
                    eq: (c: string, v: unknown) => { (filters[table] ??= []).push([c, v]); return q; },
                    not: (c: string, op: string, v: unknown) => { (filters[table] ??= []).push(["not", c, op, v]); return q; },
                    maybeSingle: () => Promise.resolve({ data: rows[table] ?? null, error: null }),
                };
                return q;
            },
        };
    }
    const deps = (rows: Record<string, unknown>) => ({ db: fakeDb({ data: [] }), read: reader(rows) });

    it("refuses a caller who is not an active School Admin", async () => {
        const d = deps({ memberships: null });
        expect(await resendImportedInvite(admin, "inv", d)).toMatchObject({ ok: false, code: "not_school_admin" });
        expect(d.db.calls).toHaveLength(0);
    });
    it("refuses an admin whose profile is no longer active", async () => {
        const d = deps({ memberships: { id: "m" }, profiles: null });
        expect(await resendImportedInvite(admin, "inv", d)).toMatchObject({ ok: false, code: "not_school_admin" });
        expect(d.read.filters.profiles).toEqual(expect.arrayContaining([["status", "active"]]));
    });
    it("only an open invite of this school that an import made", async () => {
        const d = deps({ memberships: { id: "m" }, profiles: { id: "u1" }, invitations: null });
        expect(await resendImportedInvite(admin, "inv", d)).toMatchObject({ ok: false, code: "no_open_invite" });
        expect(d.read.filters.invitations).toEqual(expect.arrayContaining([
            ["tenant_id", "t1"], ["status", "pending"], ["not", "job_id", "is", null],
        ]));
    });
    it("refuses a School Admin invite even if an import made it", async () => {
        const d = deps({ memberships: { id: "m" }, profiles: { id: "u1" }, invitations: { email: "x@x.org", role: "school_admin" } });
        expect(await resendImportedInvite(admin, "inv", d)).toMatchObject({ ok: false, code: "no_open_invite" });
    });
});

describe("settleResends", () => {
    const row = { message: "Invited, but the email did not go out. Use Resend.", resend: [{ invitationId: "a", who: "person" as const }] };
    it("an invite sent again since loses its button and says so", () => {
        const [r] = settleResends([row], [{ id: "a", status: "pending", sent_at: "2026-12-05T17:00:00Z" }]);
        expect(r.resend).toEqual([]);
        expect(r.message).toMatch(/sent again since/);
    });
    it("an accepted invite says so", () => {
        expect(settleResends([row], [{ id: "a", status: "accepted", sent_at: null }])[0].message).toMatch(/accepted since/);
    });
    it("still unsent: the button stays", () => {
        expect(settleResends([row], [{ id: "a", status: "pending", sent_at: null }])[0]).toBe(row);
    });
});
