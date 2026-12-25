import { createAdminClient } from "@/lib/supabase/admin";
import { assertPlatformAdmin } from "@/lib/platform/schools";

const UUID =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const ACTION = /^[a-z][a-z_]*\.[a-z][a-z_]*$/;
const DATE_ONLY = /^\d{4}-\d{2}-\d{2}$/;
const PAGE_SIZE = 25;

const LIST_COLUMNS =
  "id, created_at, actor_id, actor_kind, tenant_id, action, resource_type, resource_id, result, reason";
const ENTRY_COLUMNS = `${LIST_COLUMNS}, details, ip_address`;

export type AuditListFilters = {
  from: string | null;
  to: string | null;
  tenantId: string | null;
  action: string | null;
  cursor: string | null;
};

export type AuditNamedPerson = {
  full_name: string | null;
  email: string | null;
};

export type AuditNamedSchool = {
  name: string;
  subdomain: string;
};

export type AuditListEntry = {
  id: string;
  created_at: string;
  actor_id: string | null;
  actor_kind: string;
  tenant_id: string | null;
  action: string;
  resource_type: string;
  resource_id: string | null;
  result: string;
  reason: string | null;
  admin: AuditNamedPerson | null;
  school: AuditNamedSchool | null;
};

export type AuditDetailEntry = AuditListEntry & {
  details: Record<string, unknown> | null;
  ip_address: string | null;
};

type AuditRow = {
  id: string;
  created_at: string;
  actor_id: string | null;
  actor_kind: string;
  tenant_id: string | null;
  action: string;
  resource_type: string;
  resource_id: string | null;
  result: string;
  reason: string | null;
  details?: Record<string, unknown> | null;
  ip_address?: string | null;
};

function unique(ids: (string | null)[]): string[] {
  return [...new Set(ids.filter((id): id is string => Boolean(id)))];
}

function parseDateBound(
  value: string | undefined,
  bound: "from" | "to",
): string | null {
  const trimmed = value?.trim() ?? "";
  if (!trimmed) return null;
  if (!DATE_ONLY.test(trimmed)) return null;
  const start = new Date(`${trimmed}T00:00:00.000Z`);
  if (Number.isNaN(start.getTime()) || start.toISOString().slice(0, 10) !== trimmed) {
    return null;
  }
  if (bound === "from") return start.toISOString();
  return new Date(start.getTime() + 86_400_000).toISOString();
}

export function parseAuditFilters(input: {
  from?: string;
  to?: string;
  tenant?: string;
  action?: string;
  cursor?: string;
}): AuditListFilters {
  const tenant = input.tenant?.trim() ?? "";
  const action = input.action?.trim() ?? "";
  const cursor = input.cursor?.trim() ?? "";
  return {
    from: parseDateBound(input.from, "from"),
    to: parseDateBound(input.to, "to"),
    tenantId: UUID.test(tenant) ? tenant.toLowerCase() : null,
    action: ACTION.test(action) ? action : null,
    cursor: cursor || null,
  };
}

function decodeCursor(cursor: string | null): { createdAt: string; id: string } | null {
  if (!cursor) return null;
  try {
    const parsed = JSON.parse(
      Buffer.from(cursor, "base64url").toString("utf8"),
    ) as { c?: unknown; i?: unknown };
    if (typeof parsed.c !== "string" || typeof parsed.i !== "string") return null;
    if (!UUID.test(parsed.i) || Number.isNaN(Date.parse(parsed.c))) return null;
    return { createdAt: parsed.c, id: parsed.i.toLowerCase() };
  } catch {
    return null;
  }
}

function encodeCursor(createdAt: string, id: string): string {
  return Buffer.from(JSON.stringify({ c: createdAt, i: id }), "utf8").toString(
    "base64url",
  );
}

async function writeAudit(input: {
  actorId: string;
  action: "audit.list" | "audit.view";
  resourceId?: string | null;
  tenantId?: string | null;
  details?: Record<string, unknown>;
}): Promise<void> {
  const admin = createAdminClient();
  const { error } = await admin.from("audit_log").insert({
    actor_id: input.actorId,
    actor_kind: "platform_admin",
    tenant_id: input.tenantId ?? null,
    action: input.action,
    resource_type: "audit_log",
    resource_id: input.resourceId ?? null,
    result: "success",
    details: input.details ?? {},
  });
  if (error) {
    console.error("audit_log insert failed", error.message);
  }
}

async function withNames(rows: AuditRow[]): Promise<AuditListEntry[]> {
  const admin = createAdminClient();
  const adminIds = unique(rows.map((row) => row.actor_id));
  const schoolIds = unique(rows.map((row) => row.tenant_id));

  const admins = new Map<string, AuditNamedPerson>();
  if (adminIds.length > 0) {
    const result = await admin
      .from("platform_admins")
      .select("id, full_name, email")
      .in("id", adminIds)
      .returns<{ id: string; full_name: string | null; email: string | null }[]>();
    if (result.error) throw new Error(`platform_admins: ${result.error.message}`);
    for (const row of result.data ?? []) {
      admins.set(row.id, {
        full_name: row.full_name ?? null,
        email: row.email ?? null,
      });
    }
  }

  const schools = new Map<string, AuditNamedSchool>();
  if (schoolIds.length > 0) {
    const result = await admin
      .from("tenants")
      .select("id, name, subdomain")
      .in("id", schoolIds)
      .returns<{ id: string; name: string; subdomain: string }[]>();
    if (result.error) throw new Error(`tenants: ${result.error.message}`);
    for (const row of result.data ?? []) {
      schools.set(row.id, { name: row.name, subdomain: row.subdomain });
    }
  }

  return rows.map((row) => ({
    id: row.id,
    created_at: row.created_at,
    actor_id: row.actor_id,
    actor_kind: row.actor_kind,
    tenant_id: row.tenant_id,
    action: row.action,
    resource_type: row.resource_type,
    resource_id: row.resource_id,
    result: row.result,
    reason: row.reason,
    admin: row.actor_id ? (admins.get(row.actor_id) ?? null) : null,
    school: row.tenant_id ? (schools.get(row.tenant_id) ?? null) : null,
  }));
}

export async function listAuditEntries(filters: AuditListFilters): Promise<{
  entries: AuditListEntry[];
  nextCursor: string | null;
}> {
  const { userId } = await assertPlatformAdmin();
  const admin = createAdminClient();
  let query = admin.from("audit_log").select(LIST_COLUMNS);

  if (filters.from) query = query.gte("created_at", filters.from);
  if (filters.to) query = query.lt("created_at", filters.to);
  if (filters.tenantId) query = query.eq("tenant_id", filters.tenantId);
  if (filters.action) query = query.eq("action", filters.action);

  const cursor = decodeCursor(filters.cursor);
  if (cursor) {
    query = query.or(
      `created_at.lt.${cursor.createdAt},and(created_at.eq.${cursor.createdAt},id.lt.${cursor.id})`,
    );
  }

  const result = await query
    .order("created_at", { ascending: false })
    .order("id", { ascending: false })
    .limit(PAGE_SIZE + 1)
    .returns<AuditRow[]>();
  if (result.error) throw new Error(`audit_log: ${result.error.message}`);

  const rows = result.data ?? [];
  const hasMore = rows.length > PAGE_SIZE;
  const page = hasMore ? rows.slice(0, PAGE_SIZE) : rows;
  const last = page[page.length - 1];
  const entries = await withNames(page);

  await writeAudit({
    actorId: userId,
    action: "audit.list",
    details: {
      from: filters.from,
      to: filters.to,
      tenant_id: filters.tenantId,
      action: filters.action,
      returned: entries.length,
    },
  });

  return {
    entries,
    nextCursor: hasMore && last ? encodeCursor(last.created_at, last.id) : null,
  };
}

export async function getAuditEntry(id: string): Promise<AuditDetailEntry | null> {
  const { userId } = await assertPlatformAdmin();
  if (!UUID.test(id)) return null;

  const admin = createAdminClient();
  const result = await admin
    .from("audit_log")
    .select(ENTRY_COLUMNS)
    .eq("id", id)
    .maybeSingle<AuditRow>();
  if (result.error) throw new Error(`audit_log: ${result.error.message}`);
  if (!result.data) return null;

  const [named] = await withNames([result.data]);
  await writeAudit({
    actorId: userId,
    action: "audit.view",
    resourceId: result.data.id,
    tenantId: result.data.tenant_id,
  });

  return {
    ...named,
    details: result.data.details ?? null,
    ip_address: result.data.ip_address ?? null,
  };
}

export function actorLabel(entry: AuditListEntry): string {
  if (entry.admin?.full_name?.trim()) return entry.admin.full_name.trim();
  if (entry.admin?.email) return entry.admin.email;
  if (entry.actor_kind === "system") return "System";
  if (entry.actor_id) return entry.actor_id;
  return "Unknown";
}

export function schoolLabel(entry: AuditListEntry): string {
  if (entry.school) return `${entry.school.name} (${entry.school.subdomain})`;
  return "Platform";
}
