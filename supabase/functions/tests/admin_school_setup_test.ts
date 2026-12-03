// US-010.4: the Platform Admin read of one school's setup steps. Runs offline against a fake database.
// deno test --node-modules-dir=none --allow-read --allow-env supabase/functions/tests/admin_school_setup_test.ts
import assert from "node:assert/strict";
import { schoolSetup } from "../admin-school-setup/handler.ts";
import { schoolScope } from "../_shared/admin.ts";

const assertEquals = (got: unknown, want: unknown, msg?: string) => assert.deepStrictEqual(got, want, msg);

const ADMIN = "00000000-0000-4000-8000-0000000000a1";
const INACTIVE = "00000000-0000-4000-8000-0000000000a2";
const TEACHER = "00000000-0000-4000-8000-0000000000b1";
const SCHOOL_A = "10000000-0000-4000-8000-000000000001";
const SCHOOL_B = "10000000-0000-4000-8000-000000000002";
const NO_SCHOOL = "10000000-0000-4000-8000-0000000000ff";

const REPORT = {
  tenant_id: SCHOOL_A,
  onboarding_status: "in_progress",
  steps: [
    { step: "branding", state: "done" },
    { step: "academic_setup", state: "skipped" },
    { step: "first_teacher_invited", state: "to_do" },
    { step: "first_lesson_published", state: "to_do" },
  ],
};

interface Opts {
  rpcResult?: (fn: string, args: Record<string, unknown>) => { data: unknown; error: { message: string } | null };
}

function fakeDb(opts: Opts = {}) {
  const audit: Record<string, unknown>[] = [];
  const log = { rpc: [] as { fn: string; args: Record<string, unknown> }[], tenantLookups: [] as string[] };
  const users: Record<string, string> = { "admin-token": ADMIN, "inactive-token": INACTIVE, "teacher-token": TEACHER };
  const admins: Record<string, boolean> = { [ADMIN]: true, [INACTIVE]: false };
  const schools = new Set([SCHOOL_A, SCHOOL_B]);
  // deno-lint-ignore no-explicit-any
  const db: any = {
    auth: {
      getUser: (token: string) =>
        Promise.resolve(users[token]
          ? { data: { user: { id: users[token] } }, error: null }
          : { data: { user: null }, error: { message: "bad token" } }),
    },
    from(table: string) {
      if (table === "platform_admins") {
        return { select: () => ({ eq: (_c: string, id: string) => ({ maybeSingle: () => Promise.resolve({ data: id in admins ? { is_active: admins[id] } : null, error: null }) }) }) };
      }
      if (table === "audit_log") return { insert: (row: Record<string, unknown>) => { audit.push(row); return Promise.resolve({ error: null }); } };
      if (table === "tenants") {
        return {
          select: () => ({
            eq: (_c: string, id: string) => ({
              maybeSingle: () => { log.tenantLookups.push(id); return Promise.resolve({ data: schools.has(id) ? { id } : null, error: null }); },
            }),
          }),
        };
      }
      throw new Error(`unexpected table ${table}`);
    },
    rpc(fn: string, args: Record<string, unknown>) {
      log.rpc.push({ fn, args });
      if (opts.rpcResult) return Promise.resolve(opts.rpcResult(fn, args));
      return Promise.resolve({ data: { ...REPORT, tenant_id: args.p_tenant_id }, error: null });
    },
  };
  return { db, audit, log };
}

async function call(f: ReturnType<typeof fakeDb>, body: unknown, token: string | null = "admin-token", method = "POST") {
  const handler = schoolSetup(() => f.db);
  const headers: Record<string, string> = { "Content-Type": "application/json" };
  if (token) headers.Authorization = `Bearer ${token}`;
  const res = await handler(new Request("http://x/admin-school-setup", { method, headers, body: method === "POST" ? JSON.stringify(body) : undefined }));
  const text = await res.text();
  return { status: res.status, json: text ? JSON.parse(text) : null, text };
}

// ---- who is refused ---------------------------------------------------------------

Deno.test("no token: 401, nothing read, no audit row", async () => {
  const f = fakeDb();
  const r = await call(f, { tenant_id: SCHOOL_A }, null);
  assertEquals(r.status, 401);
  assertEquals([f.log.rpc.length, f.log.tenantLookups.length, f.audit.length], [0, 0, 0]);
});

Deno.test("a bad token: 401 and nothing read", async () => {
  const f = fakeDb();
  assertEquals((await call(f, { tenant_id: SCHOOL_A }, "nonsense")).status, 401);
  assertEquals([f.log.rpc.length, f.audit.length], [0, 0]);
});

Deno.test("a signed-in teacher is refused with 403, the steps are not read, and the refusal is audited", async () => {
  const f = fakeDb();
  const r = await call(f, { tenant_id: SCHOOL_A }, "teacher-token");
  assertEquals(r.status, 403);
  assertEquals(r.json.error, "not_platform_admin");
  assertEquals([f.log.rpc.length, f.log.tenantLookups.length], [0, 0]);
  assertEquals(f.audit.length, 1);
  assertEquals([f.audit[0].action, f.audit[0].result, f.audit[0].reason], ["tenant.view_setup", "denied", "not_platform_admin"]);
});

Deno.test("an inactive Platform Admin is refused with 403", async () => {
  const f = fakeDb();
  assertEquals((await call(f, { tenant_id: SCHOOL_A }, "inactive-token")).status, 403);
  assertEquals(f.log.rpc.length, 0);
});

Deno.test("GET is refused with 405", async () => {
  const f = fakeDb();
  assertEquals((await call(f, {}, "admin-token", "GET")).status, 405);
  assertEquals(f.log.rpc.length, 0);
});

// ---- exactly one school ---------------------------------------------------------------

Deno.test("no tenant_id: 400 one_school_required, nothing read, the error is audited", async () => {
  const f = fakeDb();
  const r = await call(f, {});
  assertEquals([r.status, r.json.error], [400, "one_school_required"]);
  assertEquals(f.log.rpc.length, 0);
  assertEquals([f.audit[0].result, f.audit[0].reason], ["error", "one_school_required"]);
});

Deno.test("a tenant_id that is not a uuid: 400", async () => {
  const f = fakeDb();
  assertEquals((await call(f, { tenant_id: "nope" })).status, 400);
  assertEquals(f.log.rpc.length, 0);
});

Deno.test("several schools at once are refused", async () => {
  const f = fakeDb();
  assertEquals((await call(f, { tenant_id: SCHOOL_A, tenant_ids: [SCHOOL_A, SCHOOL_B] })).json.error, "one_school_required");
  assertEquals((await call(f, { tenant_id: SCHOOL_A, schools: [SCHOOL_B] })).json.error, "one_school_required");
  assertEquals(f.log.rpc.length, 0);
});

Deno.test("an unknown school: 404 school_not_found, nothing read", async () => {
  const f = fakeDb();
  const r = await call(f, { tenant_id: NO_SCHOOL });
  assertEquals([r.status, r.json.error], [404, "school_not_found"]);
  assertEquals(f.log.rpc.length, 0);
});

// ---- the answer -----------------------------------------------------------------------

Deno.test("an admin gets the status and the four steps, each done, skipped or to_do", async () => {
  const f = fakeDb();
  const r = await call(f, { tenant_id: SCHOOL_A });
  assertEquals(r.status, 200);
  assertEquals(r.json.tenant_id, SCHOOL_A);
  assertEquals(r.json.onboarding_status, "in_progress");
  assertEquals(r.json.steps, REPORT.steps);
});

Deno.test("it reads the school named in the body, through the one database function", async () => {
  const f = fakeDb();
  await call(f, { tenant_id: SCHOOL_B });
  assertEquals(f.log.rpc, [{ fn: "school_setup_report", args: { p_tenant_id: SCHOOL_B } }]);
});

Deno.test("a p_tenant_id in the body cannot redirect the read to another school", async () => {
  const f = fakeDb();
  const r = await call(f, { tenant_id: SCHOOL_A, p_tenant_id: SCHOOL_B });
  assertEquals(r.status, 200);
  assertEquals(f.log.rpc.map((c) => c.args.p_tenant_id), [SCHOOL_A]);
});

Deno.test("US-010.4: a successful read writes an audit entry for that school by that admin", async () => {
  const f = fakeDb();
  await call(f, { tenant_id: SCHOOL_A });
  assertEquals(f.audit.length, 1);
  const a = f.audit[0] as Record<string, unknown>;
  assertEquals(
    [a.action, a.result, a.actorId ?? a.actor_id, a.tenantId ?? a.tenant_id, a.resourceType ?? a.resource_type, a.resourceId ?? a.resource_id],
    ["tenant.view_setup", "success", ADMIN, SCHOOL_A, "tenant", SCHOOL_A],
  );
  assertEquals(a.details, { onboarding_status: "in_progress", done: 1, skipped: 1, to_do: 2 });
});

Deno.test("the database says the school is gone (deleted since the lookup): 404, not 500", async () => {
  const f = fakeDb({ rpcResult: () => ({ data: null, error: { message: "school_not_found: no such school" } }) });
  const r = await call(f, { tenant_id: SCHOOL_A });
  assertEquals([r.status, r.json.error], [404, "school_not_found"]);
});

Deno.test("a database error is a 500 that does not leak the message, and is audited as an error", async () => {
  const f = fakeDb({ rpcResult: () => ({ data: null, error: { message: "secret internal detail" } }) });
  const r = await call(f, { tenant_id: SCHOOL_A });
  assertEquals([r.status, r.json.error], [500, "internal"]);
  assert.ok(!r.text.includes("secret"));
  assertEquals([f.audit[0].result, f.audit[0].reason], ["error", "internal"]);
});

Deno.test("an unexpected answer from the database is a 500, not passed on", async () => {
  for (const bad of [null, {}, { ...REPORT, steps: REPORT.steps.slice(0, 3) }, { ...REPORT, steps: REPORT.steps.map((s) => ({ ...s, state: "maybe" })) }]) {
    const f = fakeDb({ rpcResult: () => ({ data: bad, error: null }) });
    const r = await call(f, { tenant_id: SCHOOL_A });
    assertEquals(r.status, 500, JSON.stringify(bad));
  }
});

// ---- the school scope's rpc ---------------------------------------------------------------

Deno.test("schoolScope.rpc always sends its own school and refuses to send another", () => {
  const calls: { fn: string; args: Record<string, unknown> }[] = [];
  // deno-lint-ignore no-explicit-any
  const db: any = { rpc: (fn: string, args: Record<string, unknown>) => { calls.push({ fn, args }); return Promise.resolve({ data: null, error: null }); } };
  const scope = schoolScope(db, SCHOOL_A);
  scope.rpc("f", { x: 1 });
  assertEquals(calls, [{ fn: "f", args: { x: 1, p_tenant_id: SCHOOL_A } }]);
  assert.throws(() => scope.rpc("f", { p_tenant_id: SCHOOL_B }), /refused/);
  assertEquals(calls.length, 1);
});