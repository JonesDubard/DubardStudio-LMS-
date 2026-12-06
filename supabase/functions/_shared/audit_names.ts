// Adds the admin's name and the school's name to audit rows. Used by admin-list-audit and
// admin-get-audit-entry, so the two answers carry the same fields.
export interface AuditRow {
  actor_id: string | null;
  tenant_id: string | null;
  // deno-lint-ignore no-explicit-any
  [k: string]: any;
}

/** Adds the admin's name and the school's name to rows, with two small lookups for just the ids on the page. */
// deno-lint-ignore no-explicit-any
export async function withNames(db: any, rows: AuditRow[]) {
  const unique = (xs: (string | null)[]) => [...new Set(xs.filter((x): x is string => !!x))];
  const adminIds = unique(rows.map((r) => r.actor_id));
  const schoolIds = unique(rows.map((r) => r.tenant_id));

  const admins = new Map<string, { full_name: string | null; email: string | null }>();
  if (adminIds.length > 0) {
    const { data, error } = await db.from("platform_admins").select("id, full_name, email").in("id", adminIds);
    if (error) throw new Error(`platform_admins lookup failed: ${error.message}`);
    for (const a of data ?? []) admins.set(a.id, { full_name: a.full_name ?? null, email: a.email ?? null });
  }
  const schools = new Map<string, { name: string; subdomain: string }>();
  if (schoolIds.length > 0) {
    const { data, error } = await db.from("tenants").select("id, name, subdomain").in("id", schoolIds);
    if (error) throw new Error(`tenants lookup failed: ${error.message}`);
    for (const s of data ?? []) schools.set(s.id, { name: s.name, subdomain: s.subdomain });
  }
  return rows.map((r) => ({
    ...r,
    admin: r.actor_id ? admins.get(r.actor_id) ?? null : null,
    school: r.tenant_id ? schools.get(r.tenant_id) ?? null : null,
  }));
}