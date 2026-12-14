"use server";

import { randomBytes } from "node:crypto";
import { headers } from "next/headers";
import type { SupabaseClient } from "@supabase/supabase-js";
import { createAdminClient } from "@/lib/supabase/admin";
import { normalizeClaimCode } from "@/lib/auth/claim-code";
import { assertNotSyntheticEmail } from "@/lib/auth/synthetic-email";

export type ClaimPreview =
  | {
      ok: true;
      invitationId: string;
      schoolName: string;
      schoolSubdomain: string | null;
      role: string;
      loginHandle: string;
      fullName: string;
    }
  | { ok: false; error: string };

export type ClaimCompleteResult =
  | { ok: true; loginHandle: string }
  | { ok: false; error: string };

function claimError(code: string | null | undefined): string {
  switch (code) {
    case "invite_used":
      return "That claim code was already used.";
    case "invite_revoked":
      return "That claim code was revoked. Ask your admin for a new one.";
    case "invite_expired":
      return "That claim code has expired. Ask your admin for a new one.";
    case "school_suspended":
      return "This school is suspended.";
    case "school_cancelled":
      return "This school is cancelled.";
    case "invalid_email":
      return "Enter a valid contact email, or leave it blank.";
    default:
      return "That claim code is not valid.";
  }
}

async function rateLimitClaim(subject: string): Promise<boolean> {
  const admin = createAdminClient();
  const hit = await admin.rpc("rate_limit_hit", {
    p_bucket: "claim",
    p_subject: subject.slice(0, 200),
    p_limit: 20,
    p_window_seconds: 900,
  });
  if (hit.error) {
    console.error("claim_rate_limit_failed", hit.error.message);
    return true;
  }
  const row = Array.isArray(hit.data) ? hit.data[0] : hit.data;
  return Boolean((row as { allowed?: boolean } | null)?.allowed);
}

/** Activate the claim without relying on complete_claim OUT-param shadowing. */
async function activateClaimAccount(
  admin: SupabaseClient,
  input: {
    profileId: string;
    invitationId: string;
    tenantId: string;
    role: string;
    contactEmail: string | null;
    contactPhone: string | null;
    loginHandle: string;
  },
): Promise<{ ok: true } | { ok: false; error: string }> {
  const profilePatch: {
    status: string;
    must_change_password: boolean;
    email?: string;
    phone?: string | null;
  } = {
    status: "active",
    must_change_password: false,
  };
  if (input.contactEmail) profilePatch.email = input.contactEmail;
  if (input.contactPhone !== null) profilePatch.phone = input.contactPhone;

  const profile = await admin
    .from("profiles")
    .update(profilePatch)
    .eq("id", input.profileId)
    .eq("tenant_id", input.tenantId)
    .select("id");
  if (profile.error || !profile.data?.length) {
    return {
      ok: false,
      error: profile.error?.message ?? "Could not activate the profile.",
    };
  }

  const membership = await admin
    .from("memberships")
    .update({ status: "active" })
    .eq("profile_id", input.profileId)
    .eq("tenant_id", input.tenantId)
    .eq("role", input.role);
  if (membership.error) {
    return { ok: false, error: membership.error.message };
  }

  const invite = await admin
    .from("invitations")
    .update({
      status: "accepted",
      accepted_user_id: input.profileId,
      sent_at: new Date().toISOString(),
    })
    .eq("id", input.invitationId)
    .eq("status", "pending");
  if (invite.error) {
    return { ok: false, error: invite.error.message };
  }

  await admin.from("audit_log").insert({
    actor_id: input.profileId,
    actor_kind: "user",
    tenant_id: input.tenantId,
    action: "person.claimed",
    resource_type: "invitation",
    resource_id: input.invitationId,
    details: {
      role: input.role,
      login_handle: input.loginHandle,
      via: "service_activate",
    },
  });

  return { ok: true };
}

export async function previewClaim(code: string): Promise<ClaimPreview> {
  const headerStore = await headers();
  const ip =
    headerStore.get("x-forwarded-for")?.split(",")[0]?.trim() ||
    headerStore.get("x-real-ip") ||
    "unknown";
  if (!(await rateLimitClaim(`preview:${ip}`))) {
    return { ok: false, error: "Too many attempts. Try again later." };
  }

  const normalized = normalizeClaimCode(code);
  if (normalized.length < 10) {
    return { ok: false, error: "Enter the claim code from your slip." };
  }

  const admin = createAdminClient();
  const checked = await admin.rpc("check_claim", { p_token: code });
  if (checked.error) {
    return { ok: false, error: claimError("invite_unknown") };
  }
  const row = Array.isArray(checked.data) ? checked.data[0] : checked.data;
  if (!row || row.problem) {
    return { ok: false, error: claimError(row?.problem) };
  }

  return {
    ok: true,
    invitationId: row.invitation_id,
    schoolName: row.school_name,
    schoolSubdomain: row.school_subdomain,
    role: row.role ?? "",
    loginHandle: row.login_handle,
    fullName: row.full_name || "Student",
  };
}

export async function completeClaim(input: {
  code: string;
  password: string;
  contactEmail?: string;
  contactPhone?: string;
}): Promise<ClaimCompleteResult> {
  const headerStore = await headers();
  const ip =
    headerStore.get("x-forwarded-for")?.split(",")[0]?.trim() ||
    headerStore.get("x-real-ip") ||
    "unknown";
  if (!(await rateLimitClaim(`complete:${ip}`))) {
    return { ok: false, error: "Too many attempts. Try again later." };
  }

  const password = input.password.trim();
  if (password.length < 8) {
    return { ok: false, error: "Use a password of at least 8 characters." };
  }
  const contactEmail = input.contactEmail?.trim().toLowerCase() || "";
  if (contactEmail) {
    const reserved = assertNotSyntheticEmail(contactEmail);
    if (reserved) return { ok: false, error: reserved };
  }
  const contactPhone = input.contactPhone?.trim() || null;

  const admin = createAdminClient();
  const checked = await admin.rpc("check_claim", { p_token: input.code });
  if (checked.error) return { ok: false, error: claimError("invite_unknown") };
  const row = Array.isArray(checked.data) ? checked.data[0] : checked.data;
  if (!row || row.problem) {
    return { ok: false, error: claimError(row?.problem) };
  }

  const profileId = (
    await admin
      .from("invitations")
      .select("profile_id")
      .eq("id", row.invitation_id)
      .maybeSingle<{ profile_id: string }>()
  ).data?.profile_id;
  if (!profileId) return { ok: false, error: claimError("invite_unknown") };

  // Prefer RPC when healthy; fall back to service-role updates if OUT-param
  // shadowing (or other SQL) still breaks complete_claim on older deploys.
  let activated = false;
  const completed = await admin.rpc("complete_claim", {
    p_token: input.code,
    p_user_id: profileId,
    p_contact_email: contactEmail || null,
    p_contact_phone: contactPhone,
  });
  if (!completed.error) {
    activated = true;
  } else {
    console.error("complete_claim_failed", completed.error);
    const fallback = await activateClaimAccount(admin, {
      profileId,
      invitationId: row.invitation_id,
      tenantId: row.tenant_id,
      role: row.role,
      contactEmail: contactEmail || null,
      contactPhone,
      loginHandle: row.login_handle,
    });
    if (!fallback.ok) {
      return {
        ok: false,
        error:
          "Could not finish claiming. Ask your admin for a new claim code, or try again.",
      };
    }
    activated = true;
  }

  const updated = await admin.auth.admin.updateUserById(profileId, {
    password,
  });
  if (updated.error) {
    // Account is active but password was not set — scramble so the unknown
    // prior password cannot be used, and send them to admin reset.
    await admin.auth.admin.updateUserById(profileId, {
      password: randomBytes(32).toString("base64url"),
    });
    return {
      ok: false,
      error:
        activated
          ? "Your account was activated, but the password could not be saved. Ask your admin to reset it."
          : updated.error.message,
    };
  }

  return { ok: true, loginHandle: row.login_handle };
}
