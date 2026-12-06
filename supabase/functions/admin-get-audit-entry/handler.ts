// US-015.2: a Platform Admin opens one audit entry with all its details.
//   POST { "id": "<audit entry id>" }
//   200  { "entry": { id, created_at, action, resource_type, resource_id, result, reason,
//                     actor_id, actor_kind, tenant_id, details, ip_address,
//                     admin: { full_name, email } | null,
//                     school: { name, subdomain } | null } }
//   400 invalid_id   404 audit_entry_not_found
// Opening an entry is itself audited (action audit.view, the entry's id as the record, and the entry's
// school when it has one). Built with adminHandler(): active Platform Admins only, checked on every call.
import { adminHandler, HttpError } from "../_shared/admin.ts";
import { withNames } from "../_shared/audit_names.ts";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const ENTRY_COLUMNS =
  "id, created_at, actor_id, actor_kind, tenant_id, action, resource_type, resource_id, result, reason, details, ip_address";

export const getAuditEntry = (testDb?: Parameters<typeof adminHandler>[0]["db"]) =>
  adminHandler(
    { scope: "platform", action: "audit.view", resourceType: "audit_log", db: testDb },
    async ({ db, body }) => {
      const id = body.id;
      if (typeof id !== "string" || !UUID.test(id.trim())) {
        throw new HttpError(400, "invalid_id", "Send the id of one audit entry.");
      }
      const wanted = id.trim().toLowerCase();

      const { data, error } = await db.from("audit_log").select(ENTRY_COLUMNS).eq("id", wanted).maybeSingle();
      if (error) throw new Error(`audit_log read failed: ${error.message}`);
      if (!data) throw new HttpError(404, "audit_entry_not_found");

      const [entry] = await withNames(db, [data]);
      return {
        body: { entry },
        resourceId: wanted,
        // The entry's own school, so the view shows up in that school's trail too.
        tenantId: data.tenant_id ?? null,
      };
    },
  );