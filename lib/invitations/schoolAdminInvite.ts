import { sendInvite, type InviteDeps, type InviteResult } from "./sendInvite";

export interface SchoolRow {
  id: string;
  name: string;
  contact_email: string;
  contact_name: string | null;
  subdomain?: string | null;
  logo_url?: string | null;
  primary_color?: string | null;
}

export function inviteFirstSchoolAdmin(
  school: SchoolRow,
  deps: InviteDeps,
  platformAdminId: string,
): Promise<InviteResult> {
  return sendInvite(
    {
      tenantId: school.id,
      schoolName: school.name,
      schoolSubdomain: school.subdomain,
      logoUrl: school.logo_url,
      primaryColor: school.primary_color,
      email: school.contact_email,
      inviteeName: school.contact_name ?? undefined,
      role: "school_admin",
      invitedBy: null,
      platformAdminId,
    },
    deps,
  );
}

// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Reader = { from: (table: any) => any };

type AuditWriter = {
  from: (table: "audit_log") => {
    insert: (
      row: Record<string, unknown>,
    ) => PromiseLike<{ error: { message: string } | null }>;
  };
};

async function recordSchoolAdminInviteResend(
  audit: AuditWriter | undefined,
  input: {
    platformAdminId: string;
    tenantId: string;
    invitationId: string;
    email: string;
  },
): Promise<void> {
  if (!audit || typeof audit.from !== "function") return;
  const { error } = await audit.from("audit_log").insert({
    actor_id: input.platformAdminId,
    actor_kind: "platform_admin",
    tenant_id: input.tenantId,
    action: "invite.resend",
    resource_type: "invitation",
    resource_id: input.invitationId,
    result: "success",
    details: { role: "school_admin", email: input.email.trim().toLowerCase() },
  });
  if (error) {
    console.error("school_admin_invite_resend_audit_failed", error.message);
  }
}

type School = { id: string; name: string; subdomain: string | null; logo_url: string | null; primary_color: string | null };

async function loadSchool(tenantId: string, read: Reader): Promise<School | null> {
  const { data } = await read
    .from("tenants")
    .select("id, name, subdomain, logo_url, primary_color")
    .eq("id", tenantId)
    .maybeSingle();
  return (data as School | null) ?? null;
}


export async function inviteSchoolAdmin(
  platformAdminId: string,
  tenantId: string,
  email: string,
  deps: InviteDeps & { read: Reader },
): Promise<InviteResult> {
  const school = await loadSchool(tenantId, deps.read);
  if (!school) return { ok: false, code: "school_not_found", message: "school_not_found" };

  return sendInvite(
    {
      tenantId: school.id,
      schoolName: school.name,
      schoolSubdomain: school.subdomain,
      logoUrl: school.logo_url,
      primaryColor: school.primary_color,
      email,
      role: "school_admin",
      invitedBy: null,
      platformAdminId,
    },
    deps,
  );
}


export async function resendSchoolAdminInvite(
  tenantId: string,
  deps: InviteDeps & { read: Reader; audit?: AuditWriter },
  invitationId?: string,
  platformAdminId?: string,
): Promise<InviteResult> {
  const school = await loadSchool(tenantId, deps.read);
  if (!school) return { ok: false, code: "school_not_found", message: "school_not_found" };

  let query = deps.read
    .from("invitations")
    .select("email")
    .eq("tenant_id", tenantId)
    .eq("role", "school_admin")
    .eq("status", "pending");
  if (invitationId) query = query.eq("id", invitationId);
  const { data: open } = await query.limit(1).maybeSingle();
  if (!open?.email) {
    return { ok: false, code: "no_open_invite", message: "There is no open School Admin invite for this school (already accepted?)." };
  }

  const result = await sendInvite(
    {
      tenantId, schoolName: school.name, schoolSubdomain: school.subdomain, logoUrl: school.logo_url, primaryColor: school.primary_color,
      email: open.email, role: "school_admin", invitedBy: null,
      platformAdminId,
      resend: Boolean(platformAdminId),
    },
    deps,
  );
  if (result.ok && platformAdminId) {
    await recordSchoolAdminInviteResend(deps.audit ?? (deps.db as unknown as AuditWriter), {
      platformAdminId,
      tenantId,
      invitationId: result.invitationId,
      email: open.email,
    });
  }
  return result;
}