"use server";

import { createHash, randomBytes } from "node:crypto";
import { revalidatePath } from "next/cache";
import { z } from "zod";
import { firstZodMessage } from "@/lib/academic/schema";
import { readAccessTokenClaims } from "@/lib/auth/claims";
import { assertNotSyntheticEmail } from "@/lib/auth/synthetic-email";
import {
  inviteToSchool,
  resendSchoolInvite,
  teacherInviteError,
  TEACHER_INVITE_NOT_SENT,
  type Caller,
} from "@/lib/invitations/teacherInvite";
import { parentInviteError, PARENT_INVITE_NOT_SENT } from "@/lib/invitations/parentInvite";
import { studentInviteError, STUDENT_INVITE_NOT_SENT } from "@/lib/invitations/studentInvite";
import { createAdminClient } from "@/lib/supabase/admin";
import { createClient } from "@/lib/supabase/server";

const emailSchema = z.string().trim().email("Enter a valid email address.").max(320);

const inviteRoles = ["teacher", "student", "school_admin", "parent"] as const;
export type InviteRole = (typeof inviteRoles)[number];

export type InviteTeacherResult = { ok: true; notice?: string } | { ok: false; error: string };

function fail(error: string): InviteTeacherResult {
  return { ok: false, error };
}

async function currentCaller(): Promise<Caller | null> {
  const supabase = await createClient();
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData.user) return null;

  const { data: sessionData, error: sessionError } = await supabase.auth.getSession();
  const accessToken = sessionData.session?.access_token;
  if (sessionError || !accessToken) return null;

  const claims = readAccessTokenClaims(accessToken);
  return { userId: userData.user.id, tenantId: claims.tenantId, roles: claims.app_roles };
}

const byRole = {
  teacher: { error: teacherInviteError, notSent: TEACHER_INVITE_NOT_SENT, page: "/admin/people/teachers" },
  parent: { error: parentInviteError, notSent: PARENT_INVITE_NOT_SENT, page: "/admin/people/parents" },
  student: { error: studentInviteError, notSent: STUDENT_INVITE_NOT_SENT, page: "/admin/people/students" },
} as const;

type EmailInviteRole = keyof typeof byRole;

async function inviteByRole(email: string, role: EmailInviteRole): Promise<InviteTeacherResult> {
  const words = byRole[role];
  const parsed = emailSchema.safeParse(email);
  if (!parsed.success) return fail(firstZodMessage(parsed.error));
  const reserved = assertNotSyntheticEmail(parsed.data);
  if (reserved) return fail(reserved);

  const caller = await currentCaller();
  if (!caller) return fail("You need to sign in again.");

  const admin = createAdminClient();
  const result = await inviteToSchool(caller, parsed.data, role, { db: admin, read: admin });
  if (!result.ok) {
    const message = words.error(result.code);
    if (message === words.error("")) console.error(`${role} invite failed`, result.code);
    return fail(message);
  }

  revalidatePath(words.page);
  if (!result.sent) return { ok: true, notice: words.notSent };
  return { ok: true, notice: `Invite sent to ${parsed.data.toLowerCase()}.` };
}

async function resendByRole(invitationId: string, role: EmailInviteRole): Promise<InviteTeacherResult> {
  const words = byRole[role];
  if (!z.string().uuid().safeParse(invitationId).success) {
    return fail(words.error("no_open_invite"));
  }

  const caller = await currentCaller();
  if (!caller) return fail("You need to sign in again.");

  const admin = createAdminClient();
  const result = await resendSchoolInvite(caller, invitationId, role, { db: admin, read: admin });
  if (!result.ok) return fail(words.error(result.code));
  if (!result.sent) return fail("Not sent. The old link no longer works, so press Resend again.");

  revalidatePath(words.page);
  return { ok: true, notice: "Invite sent again. The old link no longer works." };
}

export async function inviteTeacher(email: string): Promise<InviteTeacherResult> {
  return inviteByRole(email, "teacher");
}

export async function resendTeacherInvite(invitationId: string): Promise<InviteTeacherResult> {
  return resendByRole(invitationId, "teacher");
}

export async function inviteParent(email: string): Promise<InviteTeacherResult> {
  return inviteByRole(email, "parent");
}

export async function resendParentInvite(invitationId: string): Promise<InviteTeacherResult> {
  return resendByRole(invitationId, "parent");
}

export async function resendStudentInvite(invitationId: string): Promise<InviteTeacherResult> {
  return resendByRole(invitationId, "student");
}

export async function invitePerson(
  email: string,
  role: InviteRole,
): Promise<InviteTeacherResult> {
  if (role === "teacher") return inviteTeacher(email);
  if (role === "parent") return inviteParent(email);
  if (role === "school_admin") {
    return fail("Only the platform team can add a School Admin. Contact support to add one.");
  }

  const parsed = emailSchema.safeParse(email);
  if (!parsed.success) return fail(firstZodMessage(parsed.error));
  const reserved = assertNotSyntheticEmail(parsed.data);
  if (reserved) return fail(reserved);
  if (!inviteRoles.includes(role)) return fail("That role cannot be invited.");

  const supabase = await createClient();
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData.user) return fail("You need to sign in again.");

  const { data: sessionData, error: sessionError } = await supabase.auth.getSession();
  const accessToken = sessionData.session?.access_token;
  if (sessionError || !accessToken) return fail("You need to sign in again.");

  const claims = readAccessTokenClaims(accessToken);
  if (!claims.tenantId || !claims.app_roles.includes("school_admin")) {
    return fail("Only a school admin can send an invitation.");
  }

  const tokenHash = createHash("sha256").update(randomBytes(32)).digest("hex");
  const admin = createAdminClient();
  const { error } = await admin.from("invitations").insert({
    tenant_id: claims.tenantId,
    email: parsed.data.toLowerCase(),
    role,
    invited_by: userData.user.id,
    token_hash: tokenHash,
    status: "pending",
  });

  if (error) {
    if (error.code === "23505") {
      return fail("An invite for that email and role is already pending.");
    }
    return fail(error.message);
  }

  revalidatePath("/admin/people/teachers");
  revalidatePath("/admin/people/students");
  revalidatePath("/admin/people/admins");
  revalidatePath("/admin/people/parents");
  return { ok: true };
}
