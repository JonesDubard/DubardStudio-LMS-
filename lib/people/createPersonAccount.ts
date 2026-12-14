import { randomBytes } from "node:crypto";
import type { SupabaseClient } from "@supabase/supabase-js";
import { generateClaimCode, hashClaimCode } from "@/lib/auth/claim-code";
import { syntheticEmail } from "@/lib/auth/synthetic-email";

export type PersonAccountRole = "teacher" | "student" | "parent" | "school_admin";

export type CreatePersonInput = {
  tenantId: string;
  role: PersonAccountRole;
  fullName: string;
  email?: string | null;
  invitedBy: string;
  schoolName: string;
  schoolSubdomain: string;
};

export type CreatePersonResult =
  | {
      ok: true;
      mode: "email";
      invitationId?: string;
      emailSent: boolean;
      emailError?: string;
    }
  | {
      ok: true;
      mode: "claim";
      profileId: string;
      invitationId: string;
      loginHandle: string;
      claimCode: string;
      expiresAt: string;
      schoolName: string;
      schoolSubdomain: string;
      fullName: string;
      role: PersonAccountRole;
    }
  | { ok: false; error: string; code?: string };

function randomPassword(): string {
  return randomBytes(32).toString("base64url");
}

export async function createPersonAccount(
  admin: SupabaseClient,
  input: CreatePersonInput,
  sendEmailInvite: (email: string) => Promise<{
    ok: boolean;
    sent?: boolean;
    invitationId?: string;
    emailError?: string;
    code?: string;
    message?: string;
  }>,
): Promise<CreatePersonResult> {
  const fullName = input.fullName.trim();
  if (!fullName || fullName.length > 200) {
    return { ok: false, error: "Enter a full name (up to 200 characters)." };
  }

  const email = input.email?.trim().toLowerCase() || null;
  if (email) {
    const invite = await sendEmailInvite(email);
    if (!invite.ok) {
      return {
        ok: false,
        error: invite.message ?? "The invite was not sent.",
        code: invite.code,
      };
    }
    return {
      ok: true,
      mode: "email",
      invitationId: invite.invitationId,
      emailSent: Boolean(invite.sent),
      emailError: invite.emailError,
    };
  }

  const handleResult = await admin.rpc("allocate_login_handle", {
    p_tenant_id: input.tenantId,
    p_role: input.role,
  });
  if (handleResult.error || typeof handleResult.data !== "string") {
    return {
      ok: false,
      error: handleResult.error?.message ?? "Could not allocate a login ID.",
    };
  }
  const loginHandle = handleResult.data as string;
  const authEmail = syntheticEmail(loginHandle);
  const claimCode = generateClaimCode();
  const tokenHash = hashClaimCode(claimCode);

  const created = await admin.auth.admin.createUser({
    email: authEmail,
    password: randomPassword(),
    email_confirm: true,
    user_metadata: { full_name: fullName, login_handle: loginHandle },
  });
  if (created.error || !created.data.user) {
    return {
      ok: false,
      error: created.error?.message ?? "The account was not created.",
    };
  }
  const userId = created.data.user.id;

  const profile = await admin.from("profiles").insert({
    id: userId,
    tenant_id: input.tenantId,
    full_name: fullName,
    email: authEmail,
    login_handle: loginHandle,
    status: "invited",
    must_change_password: true,
  });
  if (profile.error) {
    await admin.auth.admin.deleteUser(userId);
    return { ok: false, error: profile.error.message };
  }

  const membership = await admin.from("memberships").insert({
    tenant_id: input.tenantId,
    profile_id: userId,
    role: input.role,
    status: "invited",
  });
  if (membership.error) {
    await admin.from("profiles").delete().eq("id", userId);
    await admin.auth.admin.deleteUser(userId);
    return { ok: false, error: membership.error.message };
  }

  const claim = await admin.rpc("create_claim_invitation", {
    p_tenant_id: input.tenantId,
    p_role: input.role,
    p_login_handle: loginHandle,
    p_profile_id: userId,
    p_invited_by: input.invitedBy,
    p_token_hash: tokenHash,
  });
  if (claim.error || typeof claim.data !== "string") {
    await admin.from("memberships").delete().eq("profile_id", userId);
    await admin.from("profiles").delete().eq("id", userId);
    await admin.auth.admin.deleteUser(userId);
    return {
      ok: false,
      error: claim.error?.message ?? "The claim invitation was not created.",
    };
  }

  const expiresAt = new Date(Date.now() + 7 * 24 * 60 * 60 * 1000).toISOString();

  return {
    ok: true,
    mode: "claim",
    profileId: userId,
    invitationId: claim.data as string,
    loginHandle,
    claimCode,
    expiresAt,
    schoolName: input.schoolName,
    schoolSubdomain: input.schoolSubdomain,
    fullName,
    role: input.role,
  };
}
