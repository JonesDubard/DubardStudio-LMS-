"use server";

import { headers } from "next/headers";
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
    // Fail open on misconfigured rate limit so claims still work in local/dev.
    console.error("claim_rate_limit_failed", hit.error.message);
    return true;
  }
  const row = Array.isArray(hit.data) ? hit.data[0] : hit.data;
  return Boolean((row as { allowed?: boolean } | null)?.allowed);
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
    role: row.role,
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
  const contactEmail = input.contactEmail?.trim() || "";
  if (contactEmail) {
    const reserved = assertNotSyntheticEmail(contactEmail);
    if (reserved) return { ok: false, error: reserved };
  }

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

  const updated = await admin.auth.admin.updateUserById(profileId, {
    password,
  });
  if (updated.error) {
    return { ok: false, error: updated.error.message };
  }

  const completed = await admin.rpc("complete_claim", {
    p_token: input.code,
    p_user_id: profileId,
    p_contact_email: contactEmail || null,
    p_contact_phone: input.contactPhone?.trim() || null,
  });
  if (completed.error) {
    console.error("complete_claim_failed", completed.error);
    const code = /^([a-z_]+)/.exec(completed.error.message)?.[1];
    const mapped = claimError(code);
    // Avoid masking Postgres/PostgREST failures as a bad claim code.
    if (mapped === "That claim code is not valid." && code !== "invite_unknown") {
      return {
        ok: false,
        error: "Could not finish claiming. Ask your admin for a new claim code, or try again.",
      };
    }
    return { ok: false, error: mapped };
  }

  return { ok: true, loginHandle: row.login_handle };
}
