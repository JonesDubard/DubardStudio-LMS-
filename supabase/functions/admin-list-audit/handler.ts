// US-015.1: a Platform Admin browses the audit log, a page at a time, with filters.
//   POST { "page_size"?: 20, "cursor"?: "<next_cursor of the previous answer>",   (NF-13: at most 100 rows a page)
//          "from"?: "2026-12-01" | "2026-12-01T09:30:00Z",   first moment to include (date alone = start of that day, UTC)
//          "to"?:   "2026-12-31" | "2026-12-31T17:00:00Z",   last moment to include (date alone = the whole day, UTC)
//          "admin_id"?: "<user id of the person who acted>",
//          "tenant_id"?: "<school id>",
//          "action"?: "tenant.create" }               one exact action name, "<thing>.<verb>"
//   400 invalid_paging, invalid_cursor, invalid_filter, invalid_date_range
//   200  { "entries": [ { id, created_at, action, resource_type, resource_id, result, reason,
//                         actor_id, actor_kind, tenant_id,
//                         admin: { full_name, email } | null,
//                         school: { name, subdomain } | null } ],
//          "paging": { page_size, next_cursor | null },   (next_cursor null = this was the last page)
//          "filters": { from, to, admin_id, tenant_id, action } }
// Newest first. The list leaves out `details` and the IP address; admin-get-audit-entry returns one
// entry in full. Every call is itself audited (action audit.list), so who looked at the log is on record.
// Built with adminHandler(): active Platform Admins only, checked on every call.
import { adminHandler, HttpError } from "../_shared/admin.ts";
import { type AuditRow, withNames } from "../_shared/audit_names.ts";
import { keysetFilter, pageOf, parsePaging } from "../_shared/paging.ts";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
/** "<thing>.<verb>", exactly the shape the audit writer (audit.ts) accepts, so nothing else can be in the log. */
const ACTION = /^[a-z][a-z_]*\.[a-z][a-z_]*$/;
const DATE_ONLY = /^\d{4}-\d{2}-\d{2}$/;
const DATE_TIME = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d{1,6})?)?(Z|[+-]\d{2}:\d{2})$/;

export const LIST_COLUMNS =
  "id, created_at, actor_id, actor_kind, tenant_id, action, resource_type, resource_id, result, reason";

/** A row as the list reads it: what withNames() needs, plus what the cursor needs. */
type ListRow = AuditRow & { created_at: string; id: string };

const bad = (filter: string, why: string) => new HttpError(400, "invalid_filter", `${filter}: ${why}`);

/** A filter value that is sent as text; "" and null mean "not set". */
function text(body: Record<string, unknown>, key: string): string | null {
  const v = body[key];
  if (v === undefined || v === null || v === "") return null;
  if (typeof v !== "string") throw bad(key, "must be text");
  return v.trim();
}

function uuidFilter(body: Record<string, unknown>, key: string): string | null {
  const v = text(body, key);
  if (v === null) return null;
  if (!UUID.test(v)) throw bad(key, "must be an id");
  return v.toLowerCase();
}

interface Moment {
  /** ISO text sent to the database. */
  iso: string;
  /** "gte"/"lte" for an exact moment, "lt" for the start of the day after a date-only "to". */
  op: "gte" | "lte" | "lt";
  /** What the caller sent, echoed back. */
  given: string;
}

function moment(body: Record<string, unknown>, key: "from" | "to"): Moment | null {
  const v = text(body, key);
  if (v === null) return null;
  if (DATE_ONLY.test(v)) {
    const start = new Date(`${v}T00:00:00.000Z`);
    // 2026-02-31 parses in some engines; refuse anything that does not round-trip.
    if (Number.isNaN(start.getTime()) || start.toISOString().slice(0, 10) !== v) throw bad(key, "not a real date");
    if (key === "from") return { iso: start.toISOString(), op: "gte", given: v };
    return { iso: new Date(start.getTime() + 86_400_000).toISOString(), op: "lt", given: v };
  }
  if (DATE_TIME.test(v)) {
    const at = new Date(v);
    if (Number.isNaN(at.getTime())) throw bad(key, "not a real date and time");
    return { iso: at.toISOString(), op: key === "from" ? "gte" : "lte", given: v };
  }
  throw bad(key, "use 2026-12-31 or 2026-12-31T17:00:00Z");
}

export interface AuditFilters {
  from: Moment | null;
  to: Moment | null;
  admin_id: string | null;
  tenant_id: string | null;
  action: string | null;
}

export function parseFilters(body: Record<string, unknown>): AuditFilters {
  const f: AuditFilters = {
    from: moment(body, "from"),
    to: moment(body, "to"),
    admin_id: uuidFilter(body, "admin_id"),
    tenant_id: uuidFilter(body, "tenant_id"),
    action: text(body, "action"),
  };
  if (f.action !== null && !ACTION.test(f.action)) throw bad("action", 'use "<thing>.<verb>", e.g. tenant.create');
  if (f.from && f.to && new Date(f.from.iso) >= new Date(f.to.iso) && !(f.to.op === "lte" && f.from.iso === f.to.iso)) {
    throw new HttpError(400, "invalid_date_range", "from must be before to.");
  }
  return f;
}

export const echoFilters = (f: AuditFilters) => ({
  from: f.from?.given ?? null,
  to: f.to?.given ?? null,
  admin_id: f.admin_id,
  tenant_id: f.tenant_id,
  action: f.action,
});

// deno-lint-ignore no-explicit-any
export function applyFilters(q: any, f: AuditFilters) {
  if (f.from) q = q.gte("created_at", f.from.iso);
  if (f.to) q = f.to.op === "lt" ? q.lt("created_at", f.to.iso) : q.lte("created_at", f.to.iso);
  if (f.admin_id) q = q.eq("actor_id", f.admin_id);
  if (f.tenant_id) q = q.eq("tenant_id", f.tenant_id);
  if (f.action) q = q.eq("action", f.action);
  return q;
}

export const listAudit = (testDb?: Parameters<typeof adminHandler>[0]["db"]) =>
  adminHandler(
    { scope: "platform", action: "audit.list", resourceType: "audit_log", db: testDb },
    async ({ db, body }) => {
      const filters = parseFilters(body);
      const paging = parsePaging(body);

      let query = applyFilters(db.from("audit_log").select(LIST_COLUMNS), filters);
      const after = keysetFilter(paging);
      if (after) query = query.or(after);
      const read = await query
        .order("created_at", { ascending: false })
        .order("id", { ascending: false })
        .limit(paging.fetchLimit);
      if (read.error) throw new Error(`audit_log read failed: ${read.error.message}`);

      const { rows, paging: page } = pageOf((read.data ?? []) as ListRow[], paging);
      const entries = await withNames(db, rows);

      return {
        body: { entries, paging: page, filters: echoFilters(filters) },
        details: {
          filters: echoFilters(filters),
          page_size: page.page_size,
          returned: entries.length,
          has_more: page.next_cursor !== null,
        },
      };
    },
  );