"use server";

import { randomBytes } from "node:crypto";
import { revalidatePath } from "next/cache";
import { z } from "zod";
import { readAccessTokenClaims } from "@/lib/auth/claims";
import { generateClaimCode, hashClaimCode } from "@/lib/auth/claim-code";
import {
  assertNotSyntheticEmail,
  isSyntheticEmail,
} from "@/lib/auth/synthetic-email";
import { inviteToSchool, type SchoolInviteRole } from "@/lib/invitations/teacherInvite";
import {
  createPersonAccount,
  type PersonAccountRole,
} from "@/lib/people/createPersonAccount";
import { createAdminClient } from "@/lib/supabase/admin";
import { createClient } from "@/lib/supabase/server";

export type ClaimSlip = {
  invitationId: string;
  profileId: string;
  fullName: string;
  role: PersonAccountRole;
  schoolName: string;
  schoolSubdomain: string;
  loginHandle: string;
  claimCode: string;
  expiresAt: string;
};

type ActionResult =
  | { ok: true; mode: "email"; notice: string }
  | { ok: true; mode: "claim"; slip: ClaimSlip }
  | { ok: false; error: string };

function fail(error: string): ActionResult {
  return { ok: false, error };
}

const createSchema = z.object({
  fullName: z.string().trim().min(1, "Enter a full name.").max(200),
  email: z
    .string()
    .trim()
    .max(320)
    .optional()
    .transform((value) => (value && value.length > 0 ? value : undefined)),
  role: z.enum(["teacher", "student", "parent", "school_admin"]),
});

async function requireSchoolAdmin(): Promise<
  | { userId: string; tenantId: string; admin: ReturnType<typeof createAdminClient> }
  | ActionResult
> {
  const supabase = await createClient();
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData.user) return fail("You need to sign in again.");
  const { data: sessionData, error: sessionError } =
    await supabase.auth.getSession();
  const accessToken = sessionData.session?.access_token;
  if (sessionError || !accessToken) return fail("You need to sign in again.");
  const claims = readAccessTokenClaims(accessToken);
  if (!claims.tenantId || !claims.app_roles.includes("school_admin")) {
    return fail("Only a school admin can do that.");
  }
  return {
    userId: userData.user.id,
    tenantId: claims.tenantId,
    admin: createAdminClient(),
  };
}

function revalidatePeople() {
  revalidatePath("/admin/people/teachers");
  revalidatePath("/admin/people/students");
  revalidatePath("/admin/people/parents");
  revalidatePath("/admin/people/admins");
}

export async function createPerson(
  input: z.input<typeof createSchema>,
): Promise<ActionResult> {
  const parsed = createSchema.safeParse(input);
  if (!parsed.success) {
    return fail(parsed.error.issues[0]?.message ?? "Check the form and try again.");
  }
  if (parsed.data.email) {
    const reserved = assertNotSyntheticEmail(parsed.data.email);
    if (reserved) return fail(reserved);
    const emailOk = z.string().email().safeParse(parsed.data.email);
    if (!emailOk.success) return fail("Enter a valid email address.");
  }

  const session = await requireSchoolAdmin();
  if ("ok" in session) return session;

  const school = await session.admin
    .from("tenants")
    .select("name, subdomain")
    .eq("id", session.tenantId)
    .maybeSingle<{ name: string; subdomain: string }>();
  if (school.error || !school.data) return fail("That school was not found.");

  if (parsed.data.role === "school_admin") {
    return fail(
      "Only the platform team can add a School Admin. Contact support to add one.",
    );
  }

  const result = await createPersonAccount(
    session.admin,
    {
      tenantId: session.tenantId,
      role: parsed.data.role,
      fullName: parsed.data.fullName,
      email: parsed.data.email,
      invitedBy: session.userId,
      schoolName: school.data.name,
      schoolSubdomain: school.data.subdomain,
    },
    async (email) => {
      const invite = await inviteToSchool(
        {
          userId: session.userId,
          tenantId: session.tenantId,
          roles: ["school_admin"],
        },
        email,
        parsed.data.role as SchoolInviteRole,
        { db: session.admin, read: session.admin },
      );
      if (!invite.ok) {
        return { ok: false, code: invite.code, message: invite.message };
      }
      return {
        ok: true,
        sent: invite.sent,
        invitationId: invite.invitationId,
        emailError: invite.sent ? undefined : invite.emailError,
      };
    },
  );

  revalidatePeople();

  if (!result.ok) return fail(result.error);
  if (result.mode === "email") {
    if (!result.emailSent) {
      return {
        ok: true,
        mode: "email",
        notice:
          "The invite was saved, but the email did not go out. Use Resend under Pending invitations.",
      };
    }
    return {
      ok: true,
      mode: "email",
      notice: `Invite sent to ${parsed.data.email!.toLowerCase()}.`,
    };
  }

  return {
    ok: true,
    mode: "claim",
    slip: {
      invitationId: result.invitationId,
      profileId: result.profileId,
      fullName: result.fullName,
      role: result.role,
      schoolName: result.schoolName,
      schoolSubdomain: result.schoolSubdomain,
      loginHandle: result.loginHandle,
      claimCode: result.claimCode,
      expiresAt: result.expiresAt,
    },
  };
}

/** Regenerate claim code for a pending claim invite, or for a handle-only active user (password reset). */
export async function regeneratePersonClaim(
  profileId: string,
): Promise<ActionResult> {
  if (!z.string().uuid().safeParse(profileId).success) {
    return fail("That person was not found.");
  }
  const session = await requireSchoolAdmin();
  if ("ok" in session) return session;

  const profile = await session.admin
    .from("profiles")
    .select("id, full_name, email, login_handle, tenant_id")
    .eq("id", profileId)
    .eq("tenant_id", session.tenantId)
    .maybeSingle<{
      id: string;
      full_name: string | null;
      email: string | null;
      login_handle: string | null;
      tenant_id: string;
    }>();
  if (profile.error || !profile.data?.login_handle) {
    return fail("Reset password is only available for Login ID accounts.");
  }
  if (profile.data.email && !isSyntheticEmail(profile.data.email)) {
    // Has a real contact email on profile but Auth is still synthetic — still claim-reset.
  }

  const school = await session.admin
    .from("tenants")
    .select("name, subdomain")
    .eq("id", session.tenantId)
    .maybeSingle<{ name: string; subdomain: string }>();
  if (school.error || !school.data) return fail("That school was not found.");

  const membership = await session.admin
    .from("memberships")
    .select("role")
    .eq("profile_id", profileId)
    .neq("status", "removed")
    .limit(1)
    .maybeSingle<{ role: PersonAccountRole }>();
  if (membership.error || !membership.data) {
    return fail("That person was not found.");
  }

  const claimCode = generateClaimCode();
  const tokenHash = hashClaimCode(claimCode);

  const open = await session.admin
    .from("invitations")
    .select("id")
    .eq("tenant_id", session.tenantId)
    .eq("profile_id", profileId)
    .eq("delivery", "claim_code")
    .eq("status", "pending")
    .limit(1)
    .returns<{ id: string }[]>();

  let invitationId: string;
  if (open.data?.[0]?.id) {
    const regen = await session.admin.rpc("regenerate_claim_invitation", {
      p_invitation_id: open.data[0].id,
      p_actor_id: session.userId,
      p_token_hash: tokenHash,
    });
    if (regen.error) return fail(regen.error.message);
    invitationId = open.data[0].id;
  } else {
    const created = await session.admin.rpc("create_claim_invitation", {
      p_tenant_id: session.tenantId,
      p_role: membership.data.role,
      p_login_handle: profile.data.login_handle,
      p_profile_id: profileId,
      p_invited_by: session.userId,
      p_token_hash: tokenHash,
    });
    if (created.error || typeof created.data !== "string") {
      return fail(created.error?.message ?? "Could not create a claim code.");
    }
    invitationId = created.data;
  }

  // Invalidate the old password so only the new claim works.
  const pwd = await session.admin.auth.admin.updateUserById(profileId, {
    password: randomBytes(32).toString("base64url"),
  });
  if (pwd.error) return fail(pwd.error.message);

  await session.admin
    .from("profiles")
    .update({ must_change_password: true, status: "invited" })
    .eq("id", profileId);
  await session.admin
    .from("memberships")
    .update({ status: "invited" })
    .eq("profile_id", profileId)
    .eq("tenant_id", session.tenantId);

  revalidatePeople();

  return {
    ok: true,
    mode: "claim",
    slip: {
      invitationId,
      profileId,
      fullName: profile.data.full_name?.trim() || "Person",
      role: membership.data.role,
      schoolName: school.data.name,
      schoolSubdomain: school.data.subdomain,
      loginHandle: profile.data.login_handle,
      claimCode,
      expiresAt: new Date(Date.now() + 7 * 24 * 60 * 60 * 1000).toISOString(),
    },
  };
}
