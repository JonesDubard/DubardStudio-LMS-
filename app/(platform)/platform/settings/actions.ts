"use server";

import { revalidatePath } from "next/cache";
import { z } from "zod";
import { createAdminClient } from "@/lib/supabase/admin";
import { createClient } from "@/lib/supabase/server";

type ActionResult =
  | { ok: true; notice?: string }
  | { ok: false; error: string };

function fail(error: string): ActionResult {
  return { ok: false, error };
}

function firstZodMessage(error: z.ZodError): string {
  return error.issues[0]?.message ?? "Check the form and try again.";
}

async function requireActivePlatformAdmin(): Promise<
  { ok: true; userId: string } | { ok: false; error: string }
> {
  const supabase = await createClient();
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData.user) {
    return { ok: false, error: "You need to sign in again." };
  }

  const admin = createAdminClient();
  const row = await admin
    .from("platform_admins")
    .select("id")
    .eq("id", userData.user.id)
    .eq("is_active", true)
    .maybeSingle<{ id: string }>();
  if (row.error || !row.data) {
    return { ok: false, error: "Only a platform admin can do that." };
  }
  return { ok: true, userId: userData.user.id };
}

const profileSchema = z.object({
  fullName: z
    .string()
    .trim()
    .min(1, "Enter your name.")
    .max(200, "Keep the name under 200 characters."),
});

const passwordSchema = z
  .object({
    password: z
      .string()
      .min(8, "Use at least 8 characters.")
      .max(72, "Keep the password under 72 characters."),
    confirmPassword: z.string(),
  })
  .superRefine((value, ctx) => {
    if (value.password !== value.confirmPassword) {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        path: ["confirmPassword"],
        message: "Passwords do not match.",
      });
    }
  });

export async function updatePlatformAdminProfile(input: {
  fullName: string;
}): Promise<ActionResult> {
  const parsed = profileSchema.safeParse(input);
  if (!parsed.success) return fail(firstZodMessage(parsed.error));

  const auth = await requireActivePlatformAdmin();
  if (!auth.ok) return auth;

  const admin = createAdminClient();
  const updated = await admin
    .from("platform_admins")
    .update({ full_name: parsed.data.fullName })
    .eq("id", auth.userId)
    .select("id")
    .maybeSingle<{ id: string }>();

  if (updated.error || !updated.data) {
    return fail(updated.error?.message ?? "Your name was not updated. Try again.");
  }

  revalidatePath("/platform/settings");
  return { ok: true, notice: "Name updated." };
}

export async function updatePlatformAdminPassword(input: {
  password: string;
  confirmPassword: string;
}): Promise<ActionResult> {
  const parsed = passwordSchema.safeParse(input);
  if (!parsed.success) return fail(firstZodMessage(parsed.error));

  const auth = await requireActivePlatformAdmin();
  if (!auth.ok) return auth;

  const supabase = await createClient();
  const { error } = await supabase.auth.updateUser({
    password: parsed.data.password,
  });
  if (error) {
    const message = error.message.toLowerCase();
    if (message.includes("same") || message.includes("identical")) {
      return fail("Choose a password you have not used before.");
    }
    if (message.includes("weak") || message.includes("strength")) {
      return fail("That password is too easy to guess. Choose a stronger one.");
    }
    return fail(error.message || "The password was not updated. Try again.");
  }

  return { ok: true, notice: "Password updated." };
}
