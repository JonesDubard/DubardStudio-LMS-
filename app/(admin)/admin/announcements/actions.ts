"use server";

import { revalidatePath } from "next/cache";
import { z } from "zod";
import { readAccessTokenClaims } from "@/lib/auth/claims";
import { createClient } from "@/lib/supabase/server";

type ActionResult = { ok: true } | { ok: false; error: string };

function fail(error: string): ActionResult {
  return { ok: false, error };
}

const announcementSchema = z.object({
  title: z.string().trim().min(1, "Enter a title."),
  content: z.string().trim().min(1, "Enter a message."),
  audience: z.enum(["all", "teachers", "students", "parents"]).default("all"),
});

const idSchema = z.string().uuid();

function revalidateAnnouncementPaths() {
  revalidatePath("/admin/dashboard");
  revalidatePath("/teacher/home");
  revalidatePath("/teacher/announcements");
  revalidatePath("/feed");
  revalidatePath("/parent/home");
}

async function requireAnnouncementPublisher(): Promise<
  | {
      ok: true;
      userId: string;
      tenantId: string;
      isAdmin: boolean;
      supabase: Awaited<ReturnType<typeof createClient>>;
    }
  | { ok: false; error: string }
> {
  const supabase = await createClient();
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData.user) {
    return { ok: false, error: "You need to sign in again." };
  }

  const { data: sessionData, error: sessionError } =
    await supabase.auth.getSession();
  const accessToken = sessionData.session?.access_token;
  if (sessionError || !accessToken) {
    return { ok: false, error: "You need to sign in again." };
  }

  const claims = readAccessTokenClaims(accessToken);
  const isAdmin = claims.app_roles.includes("school_admin");
  const isTeacher = claims.app_roles.includes("teacher");
  if (!claims.tenantId || (!isAdmin && !isTeacher)) {
    return {
      ok: false,
      error: "Only a school admin or teacher can manage announcements.",
    };
  }

  return {
    ok: true,
    userId: userData.user.id,
    tenantId: claims.tenantId,
    isAdmin,
    supabase,
  };
}

async function canModifyAnnouncement(
  auth: {
    userId: string;
    isAdmin: boolean;
    supabase: Awaited<ReturnType<typeof createClient>>;
  },
  announcementId: string,
): Promise<{ ok: true } | { ok: false; error: string }> {
  const existing = await auth.supabase
    .from("announcements")
    .select("id, author_id")
    .eq("id", announcementId)
    .maybeSingle<{ id: string; author_id: string }>();
  if (existing.error) return fail(existing.error.message);
  if (!existing.data) return fail("That announcement was not found.");
  if (!auth.isAdmin && existing.data.author_id !== auth.userId) {
    return fail("You can only change announcements you created.");
  }
  return { ok: true };
}

export async function createAnnouncement(
  formData: FormData,
): Promise<ActionResult> {
  const auth = await requireAnnouncementPublisher();
  if (!auth.ok) return auth;

  const parsed = announcementSchema.safeParse({
    title: formData.get("title"),
    content: formData.get("message"),
    audience: formData.get("audience") || "all",
  });
  if (!parsed.success) {
    return fail(parsed.error.issues[0]?.message ?? "Check the form and try again.");
  }

  const inserted = await auth.supabase.from("announcements").insert({
    tenant_id: auth.tenantId,
    title: parsed.data.title,
    content: parsed.data.content,
    author_id: auth.userId,
    audience: parsed.data.audience,
  });

  if (inserted.error) {
    return fail(inserted.error.message);
  }

  revalidateAnnouncementPaths();
  return { ok: true };
}

export async function updateAnnouncement(
  announcementId: string,
  formData: FormData,
): Promise<ActionResult> {
  if (!idSchema.safeParse(announcementId).success) {
    return fail("That announcement was not found.");
  }

  const auth = await requireAnnouncementPublisher();
  if (!auth.ok) return auth;

  const allowed = await canModifyAnnouncement(auth, announcementId);
  if (!allowed.ok) return allowed;

  const parsed = announcementSchema.safeParse({
    title: formData.get("title"),
    content: formData.get("message"),
    audience: formData.get("audience") || "all",
  });
  if (!parsed.success) {
    return fail(parsed.error.issues[0]?.message ?? "Check the form and try again.");
  }

  const updated = await auth.supabase
    .from("announcements")
    .update({
      title: parsed.data.title,
      content: parsed.data.content,
      audience: parsed.data.audience,
    })
    .eq("id", announcementId)
    .select("id")
    .returns<{ id: string }[]>();

  if (updated.error) return fail(updated.error.message);
  if (!updated.data || updated.data.length === 0) {
    return fail("That announcement could not be updated.");
  }

  revalidateAnnouncementPaths();
  return { ok: true };
}

export async function deleteAnnouncement(
  announcementId: string,
): Promise<ActionResult> {
  if (!idSchema.safeParse(announcementId).success) {
    return fail("That announcement was not found.");
  }

  const auth = await requireAnnouncementPublisher();
  if (!auth.ok) return auth;

  const allowed = await canModifyAnnouncement(auth, announcementId);
  if (!allowed.ok) return allowed;

  const deleted = await auth.supabase
    .from("announcements")
    .delete()
    .eq("id", announcementId)
    .select("id")
    .returns<{ id: string }[]>();

  if (deleted.error) return fail(deleted.error.message);
  if (!deleted.data || deleted.data.length === 0) {
    return fail("That announcement could not be deleted.");
  }

  revalidateAnnouncementPaths();
  return { ok: true };
}
