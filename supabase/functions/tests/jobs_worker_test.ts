import nodeAssert from "node:assert/strict";
import { csvImportHandler, hashToken } from "../_shared/jobs/csv-import.ts";
import { isAuthorized, jobsWorker, runBatches } from "../_shared/jobs/worker.ts";
import type { Db, ItemOutcome } from "../_shared/jobs/types.ts";

const assert = (ok: unknown, msg?: string) => nodeAssert.ok(ok, msg);
const assertEquals = (got: unknown, want: unknown, msg?: string) => nodeAssert.deepStrictEqual(got, want, msg);

const TOKEN = "a-long-test-token-1234567890";
const JOB = "11111111-1111-1111-1111-111111111111";
const SCHOOL = "22222222-2222-2222-2222-222222222222";

type Call = { fn: string; args: Record<string, unknown> };

class FakeJobsDb implements Db {
    calls: Call[] = [];
    queue: { msg_id: number; read_ct: number; message: { job_id: string; from: number; to: number } }[] = [];
    status = new Map<number, string>();
    kind = "csv_import";
    importResult: (itemNo: number) => unknown = () => ({ outcome: "done", invitation_id: "inv", send: false });
    markFails = false;
    markReturns = true;
    held = new Set<number>();

    rpc(fn: string, args: Record<string, unknown> = {}) {
        this.calls.push({ fn, args });
        const ok = (data: unknown) => Promise.resolve({ data, error: null });
        switch (fn) {
            case "read_job_batches": {
                const b = this.queue.shift();
                if (!b) return ok([]);
                b.read_ct++;
                this.queue.push(b);
                return ok([{ ...b }]);
            }
            case "release_job_batch":
                return ok(null);
            case "delete_job_batch":
                this.queue = this.queue.filter((q) => q.msg_id !== args.p_msg_id);
                return ok(true);
            case "claim_job_item": {
                const pending = (this.status.get(args.p_item_no as number) ?? "pending") === "pending";
                const busy = pending && this.held.has(args.p_item_no as number);
                return ok([{
                    go: pending && !busy, busy, tenant_id: SCHOOL, kind: this.kind, details: { people: "students" },
                    payload: { name: "Kid", email: "Kid@X.org ", parent_email: "Mum@x.org" }, attempts: 1
                }]);
            }
            case "finish_job_item":
                this.status.set(args.p_item_no as number, args.p_status as string);
                return ok(true);
            case "give_up_job_batch": {
                let n = 0;
                let held = 0;
                for (let i = args.p_from as number; i <= (args.p_to as number); i++) {
                    if ((this.status.get(i) ?? "pending") !== "pending") continue;
                    if (this.held.has(i)) held++;
                    else { this.status.set(i, "failed"); n++; }
                }
                return ok([{ failed: n, held }]);
            }
            case "import_csv_row":
                return ok(this.importResult(args.p_item_no as number));
            case "mark_invitation_sent":
                return Promise.resolve(this.markFails ? { data: null, error: { message: "boom" } } : { data: this.markReturns, error: null });
        }
        return Promise.resolve({ data: null, error: { message: `unknown rpc ${fn}` } });
    }

    from(table: string) {
        const q = {
            select: () => q,
            eq: () => q,
            single: () => Promise.resolve(
                table === "tenants" ? { data: { name: "Hope School", subdomain: "hope" }, error: null }
                    : { data: null, error: { message: "no table" } }),
        };
        return q;
    }
}

const done = (): Promise<ItemOutcome> => Promise.resolve({ status: "done" });
const quiet = () => { };

Deno.test("auth: missing, wrong or unset token is refused; the right one passes", () => {
    const req = (h?: string) => new Request("http://x", { method: "POST", headers: h ? { authorization: h } : {} });
    assertEquals(isAuthorized(req(), TOKEN), false);
    assertEquals(isAuthorized(req("Bearer nope"), TOKEN), false);
    assertEquals(isAuthorized(req(`Bearer ${TOKEN}`), undefined), false);
    assertEquals(isAuthorized(req(`Bearer ${TOKEN}`), "short"), false);
    assertEquals(isAuthorized(req(TOKEN), TOKEN), false);
    assertEquals(isAuthorized(req(`Bearer ${TOKEN}`), TOKEN), true);
});

Deno.test("http: 401 without the token, and no queue read", async () => {
    const db = new FakeJobsDb();
    const res = await jobsWorker(() => ({ db, handlers: {}, authToken: TOKEN }))(
        new Request("http://x", { method: "POST" }));
    assertEquals(res.status, 401);
    assertEquals(db.calls.length, 0);
});

Deno.test("batches: every item finished once, batch deleted", async () => {
    const db = new FakeJobsDb();
    db.queue.push({ msg_id: 1, read_ct: 0, message: { job_id: JOB, from: 1, to: 3 } });
    const s = await runBatches({ db, handlers: { csv_import: done }, authToken: TOKEN, log: quiet });
    assertEquals(s, { batches: 1, items: 3, gaveUp: 0 });
    assertEquals(db.queue.length, 0);
    assertEquals(db.calls.filter((c) => c.fn === "finish_job_item").length, 3);
});

Deno.test("batches: at most 5 per call", async () => {
    const db = new FakeJobsDb();
    for (let i = 0; i < 7; i++) db.queue.push({ msg_id: i, read_ct: 0, message: { job_id: JOB, from: i * 2 + 1, to: i * 2 + 2 } });
    const s = await runBatches({ db, handlers: { csv_import: done }, authToken: TOKEN, log: quiet });
    assertEquals(s.batches, 5);
    assertEquals(db.queue.length, 2);
});

Deno.test("crash: the batch is NOT deleted, and a retry skips finished items", async () => {
    const db = new FakeJobsDb();
    db.queue.push({ msg_id: 1, read_ct: 0, message: { job_id: JOB, from: 1, to: 3 } });
    let crash = true;
    const flaky = (_db: Db, item: { itemNo: number }) => {
        if (item.itemNo === 2 && crash) return Promise.reject(new Error("simulated crash"));
        return Promise.resolve({ status: "done" as const });
    };
    const res = await jobsWorker(() => ({ db, handlers: { csv_import: flaky }, authToken: TOKEN, log: quiet }))(
        new Request("http://x", { method: "POST", headers: { authorization: `Bearer ${TOKEN}` } }));
    assertEquals(res.status, 500);
    assertEquals(db.queue.length, 1); // comes back after 60 s
    assertEquals(db.status.get(1), "done");
    crash = false;
    db.calls = [];
    await runBatches({ db, handlers: { csv_import: flaky }, authToken: TOKEN, log: quiet });
    const finished = db.calls.filter((c) => c.fn === "finish_job_item").map((c) => c.args.p_item_no);
    assertEquals(finished, [2, 3]); // item 1 is not done twice
    assertEquals(db.queue.length, 0);
});

Deno.test("give up: a batch read more than 5 times fails only its pending items", async () => {
    const db = new FakeJobsDb();
    db.status.set(1, "done");
    db.queue.push({ msg_id: 9, read_ct: 5, message: { job_id: JOB, from: 1, to: 3 } });
    const s = await runBatches({ db, handlers: { csv_import: done }, authToken: TOKEN, log: quiet });
    assertEquals(s.gaveUp, 2);
    assertEquals(db.status.get(1), "done");
    assertEquals(db.queue.length, 0);
});

Deno.test("unknown kind: the item fails with a reason instead of crashing", async () => {
    const db = new FakeJobsDb();
    db.kind = "parent_digest";
    db.queue.push({ msg_id: 1, read_ct: 0, message: { job_id: JOB, from: 1, to: 1 } });
    await runBatches({ db, handlers: { csv_import: done }, authToken: TOKEN, log: quiet });
    const f = db.calls.find((c) => c.fn === "finish_job_item")!;
    assertEquals(f.args.p_status, "failed");
    assertEquals(f.args.p_error, "no worker for job kind parent_digest");
});

function csvSetup(sendOk = true) {
    const sent: { to: string; acceptUrl: string; role: string; idempotencyKey: string }[] = [];
    let n = 0;
    const handler = csvImportHandler({
        sendEmail: (m) => { sent.push(m); return Promise.resolve(sendOk ? { ok: true } : { ok: false, error: "resend 429" }); },
        acceptUrl: (t, sub) => `https://${sub}.example.org/invite/${t}`,
        newToken: () => `token-number-${++n}-xxxxxxxxxxxxxxxxxxxx`,
    });
    const item = {
        jobId: JOB, itemNo: 1, tenantId: SCHOOL, kind: "csv_import", details: { people: "students" },
        payload: { name: "Kid", email: "Kid@X.org ", parent_email: " Mum@x.org" }, attempts: 1
    };
    return { handler, sent, item };
}

Deno.test("csv: student and parent emails go out with the stored links", async () => {
    const db = new FakeJobsDb();
    db.importResult = () => ({
        outcome: "done", invitation_id: "inv-s", send: true,
        parent: { outcome: "invited", invitation_id: "inv-p", send: true }
    });
    const { handler, sent, item } = csvSetup();
    const out = await handler(db, item);
    assertEquals(out.status, "done");
    assertEquals(sent.map((s) => `${s.role} ${s.to}`), ["student kid@x.org", "parent mum@x.org"]);
    assertEquals(sent[0].acceptUrl, "https://hope.example.org/invite/token-number-1-xxxxxxxxxxxxxxxxxxxx");
    // The hashes sent to the database match the tokens in the links.
    const call = db.calls.find((c) => c.fn === "import_csv_row")!;
    assertEquals(call.args.p_token_hash, await hashToken("token-number-1-xxxxxxxxxxxxxxxxxxxx"));
    assertEquals(call.args.p_parent_token_hash, await hashToken("token-number-2-xxxxxxxxxxxxxxxxxxxx"));
    const marks = db.calls.filter((c) => c.fn === "mark_invitation_sent").map((c) => c.args.p_invitation_id);
    assertEquals(marks, ["inv-s", "inv-p"]);
});

Deno.test("csv: nothing is emailed when the database says send = false", async () => {
    const db = new FakeJobsDb();
    db.importResult = () => ({
        outcome: "done", invitation_id: "inv-s", send: false,
        parent: { outcome: "open_invite", invitation_id: "inv-p", send: false }
    });
    const { handler, sent, item } = csvSetup();
    await handler(db, item);
    assertEquals(sent.length, 0);
});

Deno.test("csv: a skipped or failed row passes its reason on, no email", async () => {
    const db = new FakeJobsDb();
    db.importResult = () => ({ outcome: "skipped", reason: "already_member" });
    const { handler, sent, item } = csvSetup();
    const out = await handler(db, item);
    assertEquals([out.status, out.error], ["skipped", "already_member"]);
    assertEquals(sent.length, 0);
});

Deno.test("csv: an email that fails does not fail the row, the report says so", async () => {
    const db = new FakeJobsDb();
    db.importResult = () => ({ outcome: "done", invitation_id: "inv-s", send: true });
    const { handler, item } = csvSetup(false);
    const out = await handler(db, item);
    assertEquals(out.status, "done");
    assertEquals(out.result?.email_problem, "email not sent: resend 429");
    assert(!db.calls.some((c) => c.fn === "mark_invitation_sent"));
});

Deno.test("csv: teachers get role teacher", async () => {
    const db = new FakeJobsDb();
    db.importResult = () => ({ outcome: "done", invitation_id: "inv-t", send: true });
    const { handler, sent, item } = csvSetup();
    const t = { ...item, details: { people: "teachers" }, payload: { name: "T", email: "t@x.org" } };
    await handler(db, t);
    await handler(db, { ...t, itemNo: 2 });
    assertEquals(sent.map((s) => s.role), ["teacher", "teacher"]);
});

Deno.test("mail: uses the app's invite template with the school and the idempotency key", async () => {
    const calls: unknown[][] = [];
    const { mailSender } = await import("../_shared/jobs/invite-mail.ts");
    const send = mailSender(((...args: unknown[]) => { calls.push(args); return Promise.resolve({ id: "m1" }); }) as never);
    const r = await send({
        to: "kid@x.org", role: "student", acceptUrl: "https://hope.example.org/invite/t",
        school: { id: SCHOOL, name: "Hope", subdomain: "hope", logoUrl: null, primaryColor: "#123456" },
        inviteeName: "Kid", idempotencyKey: "invite-1-abc"
    });
    assertEquals(r, { ok: true });
    assertEquals(calls[0][0], "kid@x.org");
    assertEquals(calls[0][1], "invite");
    assertEquals((calls[0][2] as { roleLabel: string }).roleLabel, "student");
    assertEquals(calls[0][3], { idempotencyKey: "invite-1-abc" });
});

Deno.test("mail: a failed send comes back as its error code, never throws", async () => {
    const { mailSender } = await import("../_shared/jobs/invite-mail.ts");
    const send = mailSender((() => Promise.reject(Object.assign(new Error("x"), { code: "not_configured" }))) as never);
    const r = await send({
        to: "kid@x.org", role: "parent", acceptUrl: "https://h/i/t",
        school: { id: SCHOOL, name: "Hope", subdomain: "hope", logoUrl: null, primaryColor: null }, idempotencyKey: "k"
    });
    assertEquals(r, { ok: false, error: "not_configured" });
});

Deno.test("lease: an item another worker holds is skipped, and the batch stays on the queue", async () => {
    const db = new FakeJobsDb();
    db.held.add(2);
    db.queue.push({ msg_id: 1, read_ct: 0, message: { job_id: JOB, from: 1, to: 3 } });
    const s = await runBatches({ db, handlers: { csv_import: done }, authToken: TOKEN, log: quiet });
    assertEquals(s.items, 2);
    assertEquals(db.status.get(2), undefined, "item 2 is left to the worker that holds it");
    assertEquals(db.queue.length, 1, "not deleted: it is checked again later");
    assert(!db.calls.some((c) => c.fn === "delete_job_batch"));
    for (const c of db.calls.filter((c) => c.fn === "claim_job_item")) assertEquals(c.args.p_lease_seconds, 120);
});

Deno.test("time budget: after 100 s no new item starts, and the rest of the batch is handed back at once", async () => {
    const db = new FakeJobsDb();
    db.queue.push({ msg_id: 1, read_ct: 0, message: { job_id: JOB, from: 1, to: 5 } });
    db.queue.push({ msg_id: 2, read_ct: 0, message: { job_id: JOB, from: 6, to: 10 } });
    let clock = 0;
    const slow = () => { clock += 40_000; return Promise.resolve({ status: "done" as const }); }; // 40 s per item
    const s = await runBatches({ db, handlers: { csv_import: slow }, authToken: TOKEN, log: quiet, now: () => clock });
    assertEquals(s.items, 3); // starts at 0 s, 40 s and 80 s; at 120 s it stops
    assertEquals(db.calls.filter((c) => c.fn === "release_job_batch").map((c) => c.args.p_msg_id), [1]);
    assert(!db.calls.some((c) => c.fn === "delete_job_batch"));
    assertEquals(db.calls.filter((c) => c.fn === "read_job_batches").length, 1, "no second batch is read");
});

Deno.test("csv: an email whose invite changed meanwhile is reported, and flags the row", async () => {
    const db = new FakeJobsDb();
    db.markReturns = false;
    db.importResult = () => ({ outcome: "done", invitation_id: "inv-s", send: true });
    const { handler, item } = csvSetup();
    const out = await handler(db, item);
    assertEquals(out.result?.email_problem, "email sent, but the invite changed meanwhile");
    assertEquals(out.result?.needs_attention, true);
});

Deno.test("csv: a parent email that fails is reported on the row and flags it", async () => {
    const db = new FakeJobsDb();
    db.importResult = () => ({
        outcome: "done", invitation_id: "inv-s", send: false,
        parent: { outcome: "invited", invitation_id: "inv-p", send: true },
    });
    const { handler, item } = csvSetup(false);
    const out = await handler(db, item);
    assertEquals(out.result?.parent_email_problem, "email not sent: resend 429");
    assertEquals(out.result?.needs_attention, true);
    assertEquals(out.result?.email_problem, undefined);
});

Deno.test("csv: a clean row is not flagged", async () => {
    const db = new FakeJobsDb();
    db.importResult = () => ({ outcome: "done", invitation_id: "inv-s", send: true });
    const { handler, item } = csvSetup();
    const out = await handler(db, item);
    assertEquals(out.result?.needs_attention, undefined);
});

Deno.test("give up: a row another worker holds is left alone, and the batch is kept", async () => {
    const db = new FakeJobsDb();
    db.held.add(2);
    db.queue.push({ msg_id: 9, read_ct: 5, message: { job_id: JOB, from: 1, to: 3 } });
    const s = await runBatches({ db, handlers: { csv_import: done }, authToken: TOKEN, log: quiet });
    assertEquals(s.gaveUp, 2);
    assertEquals(db.status.get(2), undefined, "the held row is not failed");
    assertEquals(db.queue.length, 1, "kept, so the held row is checked again later");
    assert(!db.calls.some((c) => c.fn === "delete_job_batch"));
});
