// US-015: browse the audit log and open one entry. Runs offline against a small fake database.
// deno test --node-modules-dir=none --allow-read --allow-env supabase/functions/tests/admin_audit_test.ts
import assert from "node:assert/strict";
import { listAudit } from "../admin-list-audit/handler.ts";
import { getAuditEntry } from "../admin-get-audit-entry/handler.ts";

const assertEquals = (got: unknown, want: unknown, msg?: string) => assert.deepStrictEqual(got, want, msg);

const ADMIN = "00000000-0000-4000-8000-0000000000a1";
const ADMIN_2 = "00000000-0000-4000-8000-0000000000a3";
const INACTIVE = "00000000-0000-4000-8000-0000000000a2";
const TEACHER = "00000000-0000-4000-8000-0000000000b1";
const SCHOOL_A = "10000000-0000-4000-8000-000000000001";
const SCHOOL_B = "10000000-0000-4000-8000-000000000002";
const e = (n: number) => `20000000-0000-4000-8000-0000000000${String(n).padStart(2, "0")}`;

interface Entry {
  id: string; created_at: string; actor_id: string | null; actor_kind: string; tenant_id: string | null;
  action: string; resource_type: string; resource_id: string | null; result: string; reason: string | null;
  details: Record<string, unknown>; ip_address: string | null;
}
function entry(n: number, over: Partial<Entry>): Entry {
  return {
    id: e(n), created_at: "2026-12-01T10:00:00Z", actor_id: ADMIN, actor_kind: "platform_admin", tenant_id: SCHOOL_A,
    action: "tenant.create", resource_type: "tenant", resource_id: SCHOOL_A, result: "success", reason: null,
    details: { subdomain: "school-a", name: "School A" }, ip_address: "203.0.113.7", ...over,
  };
}
// Oldest to newest by date. 5 and 6 share a moment (the id breaks the tie).
const ENTRIES: Entry[] = [
  entry(1, { created_at: "2026-11-01T08:00:00Z" }),
  entry(2, { created_at: "2026-11-15T12:00:00Z", action: "tenant.view_overview", actor_id: ADMIN_2, tenant_id: SCHOOL_B, resource_id: SCHOOL_B, details: { requested_tenant_id: SCHOOL_B } }),
  entry(3, { created_at: "2026-12-01T00:00:00Z", action: "tenant.set_status", result: "denied", reason: "not_platform_admin", actor_id: TEACHER, actor_kind: "user", details: {} }),
  entry(4, { created_at: "2026-12-01T23:59:59Z", action: "tenant.create", tenant_id: SCHOOL_B, resource_id: SCHOOL_B }),
  entry(5, { created_at: "2026-12-02T09:00:00Z", action: "tenant.list", tenant_id: null, resource_id: null, details: { returned: 3 } }),
  entry(6, { created_at: "2026-12-02T09:00:00Z", action: "tenant.list", tenant_id: null, resource_id: null, actor_id: null, actor_kind: "system", details: {} }),
];

const ADMINS: Record<string, { full_name: string; email: string; is_active: boolean }> = {
  [ADMIN]: { full_name: "Ada Admin", email: "ada@platform.test", is_active: true },
  [ADMIN_2]: { full_name: "Bo Admin", email: "bo@platform.test", is_active: true },
  [INACTIVE]: { full_name: "Off Admin", email: "off@platform.test", is_active: false },
};
const SCHOOLS: Record<string, { name: string; subdomain: string }> = {
  [SCHOOL_A]: { name: "School A", subdomain: "school-a" },
  [SCHOOL_B]: { name: "School B", subdomain: "school-b" },
};

type Op = [string, string, unknown];

function fakeDb(rows: Entry[] = ENTRIES) {
  const written: Record<string, unknown>[] = [];
  const log = {
    auditReads: 0, limits: [] as number[], selects: [] as string[],
    adminLookups: [] as string[][], schoolLookups: [] as string[][], ops: [] as Op[], failRead: false,
  };
  const users: Record<string, string> = { "admin-token": ADMIN, "inactive-token": INACTIVE, "teacher-token": TEACHER };
  // deno-lint-ignore no-explicit-any
  const db: any = {
    auth: {
      getUser: (token: string) =>
        Promise.resolve(users[token]
          ? { data: { user: { id: users[token] } }, error: null }
          : { data: { user: null }, error: { message: "bad token" } }),
    },
    from(table: string) {
      const ops: Op[] = [];
      const order: { col: string; asc: boolean }[] = [];
      let limit: number | null = null;
      let cols: string[] = [];
      const source = (): Record<string, unknown>[] => {
        if (table === "audit_log") return rows as unknown as Record<string, unknown>[];
        if (table === "platform_admins") return Object.entries(ADMINS).map(([id, a]) => ({ id, ...a }));
        if (table === "tenants") return Object.entries(SCHOOLS).map(([id, s]) => ({ id, ...s }));
        throw new Error(`unexpected table ${table}`);
      };
      const run = () => {
        if (table === "audit_log") {
          log.auditReads++;
          log.ops.push(...ops);
          if (log.failRead) return { data: null, error: { message: "secret internal detail" } };
        }
        let out = source().filter((r) =>
          ops.every(([op, c, v]) => {
            const x = r[c] as string;
            if (op === "eq") return x === v;
            if (op === "gte") return new Date(x) >= new Date(v as string);
            if (op === "lte") return new Date(x) <= new Date(v as string);
            if (op === "lt") return new Date(x) < new Date(v as string);
            if (op === "in") return (v as string[]).includes(x);
            if (op === "or") {
              // only the shape keysetFilter() produces: created_at.lt."C",and(created_at.eq."C",id.lt."I")
              const m = /^created_at\.(lt|gt)\."([^"]+)",and\(created_at\.eq\."([^"]+)",id\.(lt|gt)\."([^"]+)"\)$/.exec(v as string);
              if (!m) throw new Error(`unsupported or(): ${v}`);
              const t = new Date(r.created_at as string).getTime(), c = new Date(m[2]).getTime();
              const before = m[1] === "lt" ? t < c : t > c;
              const sameMoment = t === new Date(m[3]).getTime();
              const idOk = m[4] === "lt" ? (r.id as string) < m[5] : (r.id as string) > m[5];
              return before || (sameMoment && idOk);
            }
            throw new Error(op);
          })
        );
        for (const o of [...order].reverse()) {
          out = [...out].sort((a, b) => {
            const av = String(a[o.col]), bv = String(b[o.col]);
            const ta = o.col === "created_at" ? new Date(av).getTime() : av;
            const tb = o.col === "created_at" ? new Date(bv).getTime() : bv;
            return ta < tb ? (o.asc ? -1 : 1) : ta > tb ? (o.asc ? 1 : -1) : 0;
          });
        }
        if (limit !== null) out = out.slice(0, limit);
        const data = out.map((r) => Object.fromEntries(cols.map((c) => [c, r[c]])));
        return { data, error: null };
      };
      // deno-lint-ignore no-explicit-any
      const q: any = {
        select: (c: string) => {
          if (table === "audit_log") log.selects.push(c);
          cols = c.split(",").map((s) => s.trim()); return q;
        },
        or: (expr: string) => { ops.push(["or", "", expr]); return q; },
        insert: (row: Record<string, unknown>) => { written.push(row); return Promise.resolve({ error: null }); },
        eq: (c: string, v: unknown) => { ops.push(["eq", c, v]); return q; },
        gte: (c: string, v: unknown) => { ops.push(["gte", c, v]); return q; },
        lte: (c: string, v: unknown) => { ops.push(["lte", c, v]); return q; },
        lt: (c: string, v: unknown) => { ops.push(["lt", c, v]); return q; },
        in: (c: string, v: string[]) => {
          if (table === "platform_admins") log.adminLookups.push(v);
          if (table === "tenants") log.schoolLookups.push(v);
          ops.push(["in", c, v]); return q;
        },
        order: (col: string, o?: { ascending?: boolean }) => { order.push({ col, asc: o?.ascending !== false }); return q; },
        limit: (n: number) => { limit = n; log.limits.push(n); return q; },
        maybeSingle: () => {
          if (table === "platform_admins") {
            // the admin check: select("is_active").eq("id", ...)
            const id = ops.find((o) => o[1] === "id")?.[2] as string;
            return Promise.resolve({ data: id in ADMINS ? { is_active: ADMINS[id].is_active } : null, error: null });
          }
          const r = run();
          // deno-lint-ignore no-explicit-any
          return Promise.resolve({ data: ((r.data as any[]) ?? [])[0] ?? null, error: r.error });
        },
        then: (res: (v: unknown) => unknown, rej: (e: unknown) => unknown) => Promise.resolve(run()).then(res, rej),
      };
      return q;
    },
  };
  return { db, written, log };
}
type Fake = ReturnType<typeof fakeDb>;

async function callList(f: Fake, body: unknown, token: string | null = "admin-token", method = "POST") {
  return await send(listAudit(() => f.db), "admin-list-audit", body, token, method);
}
async function callGet(f: Fake, body: unknown, token: string | null = "admin-token", method = "POST") {
  return await send(getAuditEntry(() => f.db), "admin-get-audit-entry", body, token, method);
}
async function send(handler: (r: Request) => Promise<Response>, name: string, body: unknown, token: string | null, method: string) {
  const headers: Record<string, string> = { "Content-Type": "application/json" };
  if (token) headers.Authorization = `Bearer ${token}`;
  const res = await handler(new Request(`http://x/${name}`, { method, headers, body: method === "POST" ? JSON.stringify(body) : undefined }));
  const text = await res.text();
  return { status: res.status, json: text ? JSON.parse(text) : null };
}
const ids = (r: { json: { entries: { id: string }[] } }) => r.json.entries.map((x) => x.id);
/** A cursor as the paging helper writes it (base64url of {c, i, d}), so tests can make one by hand. */
const cursor = (createdAt: string, id: string, d = "newest") =>
  btoa(JSON.stringify({ c: createdAt, i: id, d })).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
const after = (n: number) => cursor(ENTRIES[n - 1].created_at, e(n));

// ============================================================================
// US-015.3: who is refused (both functions)
// ============================================================================

for (const [label, call, action] of [
  ["list", callList, "audit.list"],
  ["get", callGet, "audit.view"],
] as const) {
  Deno.test(`${label}: no token is 401, nothing is read, no audit row`, async () => {
    const f = fakeDb();
    const r = await call(f, { id: e(1) }, null);
    assertEquals(r.status, 401);
    assertEquals([f.log.auditReads, f.written.length], [0, 0]);
  });

  Deno.test(`${label}: a bad token is 401 and nothing is read`, async () => {
    const f = fakeDb();
    assertEquals((await call(f, { id: e(1) }, "nonsense")).status, 401);
    assertEquals([f.log.auditReads, f.written.length], [0, 0]);
  });

  Deno.test(`${label}: a signed-in teacher is refused with 403, nothing is read, and the refusal is audited`, async () => {
    const f = fakeDb();
    const r = await call(f, { id: e(1) }, "teacher-token");
    assertEquals(r.status, 403);
    assertEquals(r.json.error, "not_platform_admin");
    assertEquals(f.log.auditReads, 0);
    assertEquals(f.written.length, 1);
    assertEquals([f.written[0].action, f.written[0].result, f.written[0].reason, f.written[0].actor_id],
      [action, "denied", "not_platform_admin", TEACHER]);
  });

  Deno.test(`${label}: an inactive Platform Admin is refused with 403`, async () => {
    const f = fakeDb();
    assertEquals((await call(f, { id: e(1) }, "inactive-token")).status, 403);
    assertEquals(f.log.auditReads, 0);
  });

  Deno.test(`${label}: GET is refused with 405 before anything runs`, async () => {
    const f = fakeDb();
    assertEquals((await call(f, {}, "admin-token", "GET")).status, 405);
    assertEquals([f.log.auditReads, f.written.length], [0, 0]);
  });
}

// ============================================================================
// US-015.1: the paged list
// ============================================================================

Deno.test("list: an admin gets the newest entries first, with the id breaking a tie", async () => {
  const f = fakeDb();
  const r = await callList(f, {});
  assertEquals(r.status, 200);
  // 5 and 6 share a moment: the higher id comes first.
  assertEquals(ids(r), [e(6), e(5), e(4), e(3), e(2), e(1)]);
});

Deno.test("list: rows carry the summary fields only, never details or the IP address", async () => {
  const f = fakeDb();
  const r = await callList(f, {});
  const first = r.json.entries[2]; // entry 4
  assertEquals(Object.keys(first).sort(), [
    "action", "actor_id", "actor_kind", "admin", "created_at", "id", "reason", "resource_id",
    "resource_type", "result", "school", "tenant_id",
  ]);
  assert.ok(!f.log.selects.some((s) => s.includes("details") || s.includes("ip_address")), "the list query never selects details");
});

Deno.test("list: the admin's name and the school's name come with each row; unknown or missing ones are null", async () => {
  const f = fakeDb();
  const r = await callList(f, {});
  const byId = Object.fromEntries(r.json.entries.map((x: { id: string }) => [x.id, x]));
  assertEquals(byId[e(4)].admin, { full_name: "Ada Admin", email: "ada@platform.test" });
  assertEquals(byId[e(4)].school, { name: "School B", subdomain: "school-b" });
  assertEquals(byId[e(2)].admin.full_name, "Bo Admin");
  assertEquals(byId[e(3)].admin, null); // a teacher, not a Platform Admin
  assertEquals(byId[e(5)].school, null); // a platform-wide action
  assertEquals(byId[e(6)].admin, null); // the system
});

Deno.test("list: names are looked up once per page, for the ids on that page only", async () => {
  const f = fakeDb();
  await callList(f, { page_size: 100 });
  assertEquals(f.log.adminLookups.length, 1);
  assertEquals([...f.log.adminLookups[0]].sort(), [ADMIN, ADMIN_2, TEACHER].sort());
  assertEquals([...f.log.schoolLookups[0]].sort(), [SCHOOL_A, SCHOOL_B].sort());
});

Deno.test("list: an empty page makes no name lookups", async () => {
  const f = fakeDb();
  const r = await callList(f, { action: "no.such_action" });
  assertEquals(r.json.entries, []);
  assertEquals([f.log.adminLookups.length, f.log.schoolLookups.length], [0, 0]);
});

Deno.test("list: paging defaults to 20 rows, and the last page has no next cursor", async () => {
  const f = fakeDb();
  const r = await callList(f, {});
  assertEquals(r.json.paging, { page_size: 20, next_cursor: null });
  assertEquals(f.log.limits, [21]);
});

Deno.test("list: next_cursor walks the whole log, including two rows with the same moment", async () => {
  const f = fakeDb();
  const seen: string[] = [];
  let next: string | null = null;
  let pages = 0;
  do {
    const r = await callList(f, next ? { page_size: 1, cursor: next } : { page_size: 1 });
    assertEquals(r.status, 200);
    seen.push(...ids(r));
    next = r.json.paging.next_cursor;
    pages++;
  } while (next && pages < 20);
  // 6 and 5 share a moment: neither is skipped or repeated across the cursor.
  assertEquals(seen, [e(6), e(5), e(4), e(3), e(2), e(1)]);
});

Deno.test("list: pages of 4 give 4 rows and a cursor, then the rest and no cursor", async () => {
  const f = fakeDb();
  const p1 = await callList(f, { page_size: 4 });
  assertEquals(ids(p1), [e(6), e(5), e(4), e(3)]);
  assert.ok(p1.json.paging.next_cursor);
  assertEquals(p1.json.paging.page_size, 4);
  const p2 = await callList(f, { page_size: 4, cursor: p1.json.paging.next_cursor });
  assertEquals(ids(p2), [e(2), e(1)]);
  assertEquals(p2.json.paging, { page_size: 4, next_cursor: null });
  assertEquals(f.log.limits, [5, 5]);
});

Deno.test("list: exactly a full last page has no next cursor", async () => {
  const f = fakeDb();
  assertEquals((await callList(f, { page_size: 6 })).json.paging.next_cursor, null);
  const five = await callList(f, { page_size: 5 });
  assert.ok(five.json.paging.next_cursor);
  assertEquals(ids(await callList(f, { page_size: 5, cursor: five.json.paging.next_cursor })), [e(1)]);
});

Deno.test("list: a cursor at the last row gives an empty page and no next cursor", async () => {
  const f = fakeDb();
  const r = await callList(f, { cursor: after(1) });
  assertEquals([r.status, r.json.entries, r.json.paging.next_cursor], [200, [], null]);
  assertEquals([f.log.adminLookups.length, f.log.schoolLookups.length], [0, 0]);
});

Deno.test("list: asking for more than 100 rows gives 100 and reads at most 100 (NF-13)", async () => {
  const f = fakeDb();
  const r = await callList(f, { page_size: 5000 });
  assertEquals(r.json.paging.page_size, 100);
  assertEquals(f.log.limits, [100]);
});

Deno.test("list: a bad page_size is 400 invalid_paging and nothing is read", async () => {
  for (const body of [{ page_size: 0 }, { page_size: -1 }, { page_size: 1.5 }, { page_size: "x" }, { page_size: "5" }]) {
    const f = fakeDb();
    const r = await callList(f, body);
    assertEquals(r.status, 400, JSON.stringify(body));
    assertEquals(r.json.error, "invalid_paging");
    assertEquals(f.log.auditReads, 0);
  }
});

Deno.test("list: a bad cursor is 400 invalid_cursor and nothing is read", async () => {
  const bad = [
    "garbage", "", 5, ["x"],
    cursor(ENTRIES[3].created_at, e(4), "oldest"),                    // made for the other direction
    cursor("yesterday", e(4)),                                         // not a time
    cursor(ENTRIES[3].created_at, "not-an-id"),
    cursor('2026-12-01T00:00:00Z",or=(id.neq.0)', e(4)),              // tries to add a filter
    cursor(ENTRIES[3].created_at, 'x"),or=(id.neq.0'),
  ];
  for (const c of bad) {
    const f = fakeDb();
    const r = await callList(f, { cursor: c });
    assertEquals([r.status, r.json.error], [400, "invalid_cursor"], JSON.stringify(c));
    assertEquals(f.log.auditReads, 0);
  }
});

Deno.test("list: filter by school", async () => {
  const f = fakeDb();
  const r = await callList(f, { tenant_id: SCHOOL_B });
  assertEquals(ids(r), [e(4), e(2)]);
});

Deno.test("list: filter by admin", async () => {
  const f = fakeDb();
  assertEquals(ids(await callList(f, { admin_id: ADMIN_2 })), [e(2)]);
  assertEquals(ids(await callList(f, { admin_id: ADMIN })), [e(5), e(4), e(1)]);
});

Deno.test("list: filter by action (exact)", async () => {
  const f = fakeDb();
  assertEquals(ids(await callList(f, { action: "tenant.create" })), [e(4), e(1)]);
  assertEquals(ids(await callList(f, { action: "tenant.cre" })), []);
});

Deno.test("list: a date alone as 'from' starts at the beginning of that day (UTC)", async () => {
  const f = fakeDb();
  assertEquals(ids(await callList(f, { from: "2026-12-01" })), [e(6), e(5), e(4), e(3)]);
});

Deno.test("list: a date alone as 'to' includes the whole of that day, up to its last second", async () => {
  const f = fakeDb();
  assertEquals(ids(await callList(f, { to: "2026-12-01" })), [e(4), e(3), e(2), e(1)]);
});

Deno.test("list: a date range is inclusive at both ends", async () => {
  const f = fakeDb();
  assertEquals(ids(await callList(f, { from: "2026-12-01", to: "2026-12-01" })), [e(4), e(3)]);
});

Deno.test("list: exact times work, with 'to' included and an offset understood", async () => {
  const f = fakeDb();
  assertEquals(ids(await callList(f, { from: "2026-11-15T12:00:00Z", to: "2026-12-01T00:00:00Z" })), [e(3), e(2)]);
  // 13:00+01:00 is 12:00Z, so entry 2 (12:00Z) is the first row in range.
  assertEquals(ids(await callList(f, { from: "2026-11-15T13:00:00+01:00", to: "2026-11-30" })), [e(2)]);
});

Deno.test("list: filters combine (all must match)", async () => {
  const f = fakeDb();
  const r = await callList(f, { from: "2026-11-01", to: "2026-12-31", admin_id: ADMIN, tenant_id: SCHOOL_B, action: "tenant.create" });
  assertEquals(ids(r), [e(4)]);
  assertEquals(r.json.filters, { from: "2026-11-01", to: "2026-12-31", admin_id: ADMIN, tenant_id: SCHOOL_B, action: "tenant.create" });
});

Deno.test("list: empty or missing filters mean no filter", async () => {
  const f = fakeDb();
  const r = await callList(f, { from: "", to: null, admin_id: "", tenant_id: null, action: "" });
  assertEquals(ids(r).length, 6);
  assertEquals(r.json.filters, { from: null, to: null, admin_id: null, tenant_id: null, action: null });
  assertEquals(f.log.ops.length, 0);
});

Deno.test("list: filters and the cursor apply together, on every page", async () => {
  const f = fakeDb();
  const p1 = await callList(f, { action: "tenant.create", page_size: 1 });
  assertEquals(ids(p1), [e(4)]);
  const p2 = await callList(f, { action: "tenant.create", page_size: 1, cursor: p1.json.paging.next_cursor });
  assertEquals(ids(p2), [e(1)]);
  assertEquals(p2.json.paging.next_cursor, null);
  assertEquals(f.log.ops.filter((o) => o[0] === "eq" && o[1] === "action").length, 2);
  assertEquals(f.log.ops.filter((o) => o[0] === "or").length, 1);
});

Deno.test("list: bad filter values are 400 with the filter named, nothing is read, and the refusal is audited", async () => {
  const cases: [Record<string, unknown>, string][] = [
    [{ admin_id: "not-an-id" }, "admin_id"],
    [{ tenant_id: "1234" }, "tenant_id"],
    [{ admin_id: 5 }, "admin_id"],
    [{ from: "yesterday" }, "from"],
    [{ to: "2026-02-31" }, "to"],
    [{ from: "2026-13-01" }, "from"],
    [{ from: "2026-12-01T10:00:00" }, "from"], // no time zone
    [{ action: "Tenant.Create" }, "action"],
    [{ action: "tenant" }, "action"],
    [{ action: "tenant.create.extra" }, "action"], // the writer only produces "<thing>.<verb>"
    [{ action: "tenant.create2" }, "action"],
    [{ action: "x.y,or=(id.neq.0)" }, "action"],
    [{ action: ["tenant.create"] }, "action"],
  ];
  for (const [body, name] of cases) {
    const f = fakeDb();
    const r = await callList(f, body);
    assertEquals(r.status, 400, JSON.stringify(body));
    assertEquals(r.json.error, "invalid_filter");
    assert.ok(r.json.message.startsWith(name), `${r.json.message} should name ${name}`);
    assertEquals(f.log.auditReads, 0);
    assertEquals([f.written.length, f.written[0].result, f.written[0].reason], [1, "error", "invalid_filter"]);
  }
});

Deno.test("list: from after to is 400 invalid_date_range", async () => {
  for (const body of [
    { from: "2026-12-05", to: "2026-12-01" },
    { from: "2026-12-05T10:00:00Z", to: "2026-12-05T09:00:00Z" },
  ]) {
    const f = fakeDb();
    const r = await callList(f, body);
    assertEquals([r.status, r.json.error], [400, "invalid_date_range"]);
    assertEquals(f.log.auditReads, 0);
  }
});

Deno.test("list: the same moment for from and to is allowed (one instant)", async () => {
  const f = fakeDb();
  const r = await callList(f, { from: "2026-12-01T00:00:00Z", to: "2026-12-01T00:00:00Z" });
  assertEquals(ids(r), [e(3)]);
});

Deno.test("list: each call is audited with its filters, and the result does not contain its own audit row", async () => {
  const f = fakeDb();
  const r = await callList(f, { action: "tenant.create", page_size: 1 });
  assertEquals(f.written.length, 1);
  const a = f.written[0];
  assertEquals([a.action, a.resource_type, a.result, a.actor_id, a.actor_kind], ["audit.list", "audit_log", "success", ADMIN, "platform_admin"]);
  const d = a.details as Record<string, unknown>;
  assertEquals([d.page_size, d.returned, d.has_more], [1, 1, true]);
  assertEquals((d.filters as Record<string, unknown>).action, "tenant.create");
  assert.ok(!ids(r).includes(a.id as string));
});

Deno.test("list: a database error is a 500 that does not leak the message, and is audited as an error", async () => {
  const f = fakeDb();
  f.log.failRead = true;
  const r = await callList(f, {});
  assertEquals(r.status, 500);
  assertEquals(r.json, { error: "internal" });
  assertEquals([f.written[0].result, f.written[0].reason], ["error", "internal"]);
});

Deno.test("list: an entry at the very start of the next day belongs to that day, not the one before", async () => {
  const midnight = entry(9, { created_at: "2026-12-02T00:00:00Z" });
  const just = entry(8, { created_at: "2026-12-01T23:59:59.999Z" });
  const f = fakeDb([just, midnight]);
  assertEquals(ids(await callList(f, { to: "2026-12-01" })), [e(8)]);
  assertEquals(ids(await callList(f, { from: "2026-12-02" })), [e(9)]);
  assertEquals(ids(await callList(f, { from: "2026-12-01", to: "2026-12-02" })), [e(9), e(8)]);
});

// ============================================================================
// US-015.2: one entry in full
// ============================================================================

Deno.test("get: returns the whole entry, with details and the IP address", async () => {
  const f = fakeDb();
  const r = await callGet(f, { id: e(2) });
  assertEquals(r.status, 200);
  assertEquals(r.json.entry, {
    ...ENTRIES[1],
    admin: { full_name: "Bo Admin", email: "bo@platform.test" },
    school: { name: "School B", subdomain: "school-b" },
  });
});

Deno.test("get: an entry without a school or an admin still opens", async () => {
  const f = fakeDb();
  const r = await callGet(f, { id: e(6) });
  assertEquals(r.status, 200);
  assertEquals([r.json.entry.admin, r.json.entry.school, r.json.entry.actor_kind], [null, null, "system"]);
});

Deno.test("get: a denied attempt can be opened too, with its reason", async () => {
  const f = fakeDb();
  const r = await callGet(f, { id: e(3) });
  assertEquals([r.json.entry.result, r.json.entry.reason, r.json.entry.actor_id], ["denied", "not_platform_admin", TEACHER]);
});

Deno.test("get: upper case ids are accepted and matched as lower case", async () => {
  const lettered = "2000000a-0000-4000-8000-00000000000b";
  const f = fakeDb([entry(1, { id: lettered })]);
  const r = await callGet(f, { id: lettered.toUpperCase() });
  assertEquals([r.status, r.json.entry.id], [200, lettered]);
  assertEquals(f.log.ops.find((o) => o[0] === "eq" && o[1] === "id")?.[2], lettered);
});

Deno.test("get: an unknown id is 404 audit_entry_not_found, and audited as an error", async () => {
  const f = fakeDb();
  const r = await callGet(f, { id: "20000000-0000-4000-8000-0000000000ff" });
  assertEquals([r.status, r.json.error], [404, "audit_entry_not_found"]);
  assertEquals([f.written[0].action, f.written[0].result, f.written[0].reason], ["audit.view", "error", "audit_entry_not_found"]);
});

Deno.test("get: a missing or bad id is 400 invalid_id and nothing is read", async () => {
  for (const body of [{}, { id: "" }, { id: "abc" }, { id: 5 }, { id: null }, { id: [e(1)] }, { ids: [e(1)] }]) {
    const f = fakeDb();
    const r = await callGet(f, body);
    assertEquals([r.status, r.json.error], [400, "invalid_id"], JSON.stringify(body));
    assertEquals(f.log.auditReads, 0);
  }
});

Deno.test("get: opening an entry is audited against that entry and its school", async () => {
  const f = fakeDb();
  await callGet(f, { id: e(2) });
  const a = f.written[0];
  assertEquals([a.action, a.resource_type, a.resource_id, a.tenant_id, a.result, a.actor_id],
    ["audit.view", "audit_log", e(2), SCHOOL_B, "success", ADMIN]);
});

Deno.test("get: an entry with no school is audited with no school", async () => {
  const f = fakeDb();
  await callGet(f, { id: e(5) });
  assertEquals([f.written[0].resource_id, f.written[0].tenant_id], [e(5), null]);
});

Deno.test("get: a database error is a 500 that does not leak the message", async () => {
  const f = fakeDb();
  f.log.failRead = true;
  const r = await callGet(f, { id: e(1) });
  assertEquals([r.status, r.json], [500, { error: "internal" }]);
  assertEquals(f.written[0].result, "error");
});