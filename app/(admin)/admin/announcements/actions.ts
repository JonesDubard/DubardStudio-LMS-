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

export async function createAnnouncement(
  formData: FormData,
): Promise<ActionResult> {
  const supabase = await createClient();
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData.user) return fail("You need to sign in again.");

  const { data: sessionData, error: sessionError } =
    await supabase.auth.getSession();
  const accessToken = sessionData.session?.access_token;
  if (sessionError || !accessToken) return fail("You need to sign in again.");

  const claims = readAccessTokenClaims(accessToken);
  const canPublish =
    claims.app_roles.includes("school_admin") ||
    claims.app_roles.includes("teacher");
  if (!claims.tenantId || !canPublish) {
    return fail("Only a school admin or teacher can publish announcements.");
  }

  const parsed = announcementSchema.safeParse({
    title: formData.get("title"),
    content: formData.get("message"),
    audience: formData.get("audience") || "all",
  });
  if (!parsed.success) {
    return fail(parsed.error.issues[0]?.message ?? "Check the form and try again.");
  }

  const inserted = await supabase.from("announcements").insert({
    tenant_id: claims.tenantId,
    title: parsed.data.title,
    content: parsed.data.content,
    author_id: userData.user.id,
    audience: parsed.data.audience,
  });

  if (inserted.error) {
    return fail(inserted.error.message);
  }

  revalidatePath("/admin/dashboard");
  revalidatePath("/teacher/home");
  revalidatePath("/feed");
  revalidatePath("/parent/home");
  return { ok: true };
}
