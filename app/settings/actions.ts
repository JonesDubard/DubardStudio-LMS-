"use server";

import { FunctionsHttpError } from "@supabase/supabase-js";
import { revalidatePath } from "next/cache";
import { z } from "zod";
import { firstZodMessage } from "@/lib/academic/schema";
import { assertNotSyntheticEmail, isSyntheticEmail } from "@/lib/auth/synthetic-email";
import { createClient } from "@/lib/supabase/server";

const profileSchema = z.object({
  fullName: z.string().trim().min(1, "Name is required.").max(200),
  email: z.string().trim().email("Enter a valid email address.").max(320).optional(),
  // Optional: leave it out to keep the saved phone, send "" to clear it.
  phone: z
    .string()
    .trim()
    .max(30, "Enter a shorter phone number.")
    .regex(/^[+0-9 ()-]*$/, "Use digits, spaces, + ( ) or - in the phone number.")
    .optional(),
});

export type ProfileUpdateResult =
  | { ok: true; notice: string }
  | { ok: false; error: string };

function fail(error: string): ProfileUpdateResult {
  return { ok: false, error };
}

export async function updateProfile(input: {
  fullName: string;
  email?: string;
  phone?: string;
}): Promise<ProfileUpdateResult> {
  const parsed = profileSchema.safeParse(input);
  if (!parsed.success) return fail(firstZodMessage(parsed.error));

  const supabase = await createClient();
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData.user) return fail("You need to sign in again.");

  const currentEmail = (userData.user.email ?? "").toLowerCase();
  const profileResult = await supabase
    .from("profiles")
    .select("login_handle, email")
    .eq("id", userData.user.id)
    .maybeSingle<{ login_handle: string | null; email: string | null }>();
  if (profileResult.error) return fail(profileResult.error.message);

  const isHandleOnly =
    Boolean(profileResult.data?.login_handle) ||
    isSyntheticEmail(currentEmail) ||
    isSyntheticEmail(profileResult.data?.email);

  const fullName = parsed.data.fullName;
  let email: string | null = null;
  if (!isHandleOnly) {
    if (!parsed.data.email) return fail("Enter a valid email address.");
    const reserved = assertNotSyntheticEmail(parsed.data.email);
    if (reserved) return fail(reserved);
    email = parsed.data.email.toLowerCase();
  }

  // Only the columns a signed-in user may change (full_name, phone, photo_file_id).
  // The database refuses anything else, and refuses any row that is not their own.
  const changes: { full_name: string; phone?: string | null } = { full_name: fullName };
  if (parsed.data.phone !== undefined) {
    changes.phone = parsed.data.phone === "" ? null : parsed.data.phone;
  }

  const { data: rows, error: profileError } = await supabase
    .from("profiles")
    .update(changes)
    .eq("id", userData.user.id)
    .select("id")
    .returns<{ id: string }[]>();

  if (profileError) {
    return fail(
      profileError.message.toLowerCase().includes("row-level security")
        ? "You do not have access to that profile."
        : profileError.message,
    );
  }
  if (!rows || rows.length === 0) {
    return fail("This account has no school profile.");
  }

  // The login address changes only through Supabase Auth, which sends a confirmation
  // to the new address. The database copies the confirmed address to profiles.email
  // (trigger on auth.users), so this code never writes profiles.email.
  let notice = "Saved.";
  if (email && email !== currentEmail) {
    const { data: updated, error: emailError } = await supabase.auth.updateUser({ email });
    if (emailError) {
      return fail(`Your details were saved, but the login address was not. ${emailError.message}`);
    }
    const pending =
      Boolean(updated.user?.new_email) ||
      (updated.user?.email ?? "").toLowerCase() !== email;
    if (pending) {
      notice = "Your details were saved. Check your inbox to confirm the new login address.";
    }
  }

  revalidatePath("/settings");
  revalidatePath("/parent/settings");
  revalidatePath("/teacher/settings");
  revalidatePath("/admin/settings");
  revalidatePath("/feed");
  revalidatePath("/teacher/home");
  revalidatePath("/parent/home");
  revalidatePath("/parent/assignments");
  revalidatePath("/parent/grades");
  revalidatePath("/admin/dashboard");
  return { ok: true, notice };
}

// ---------------------------------------------------------------------------
// Profile photo (US-005.3): uploaded with the NF-03 helper as type "avatars", then saved on the profile
// ---------------------------------------------------------------------------

const PHOTO_LIMIT = 2 * 1024 * 1024;

async function helperMessage(error: unknown): Promise<string> {
  if (error instanceof FunctionsHttpError) {
    try {
      const body = (await error.context.json()) as { error?: { message?: string } };
      if (body?.error?.message) return body.error.message;
    } catch { /* not JSON */ }
  }
  return "The photo could not be uploaded. Please try again.";
}

function revalidatePhotoPages() {
  revalidatePath("/settings");
  revalidatePath("/parent/settings");
  revalidatePath("/teacher/settings");
  revalidatePath("/admin/settings");
  revalidatePath("/feed");
  revalidatePath("/teacher/home");
  revalidatePath("/parent/home");
}

const passwordSchema = z
  .object({
    newPassword: z
      .string()
      .min(8, "Use a password of at least 8 characters.")
      .max(72, "Use a shorter password."),
    confirmPassword: z.string(),
  })
  .superRefine((value, ctx) => {
    if (value.newPassword !== value.confirmPassword) {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        path: ["confirmPassword"],
        message: "Passwords do not match.",
      });
    }
  });

export async function changeOwnPassword(input: {
  newPassword: string;
  confirmPassword: string;
}): Promise<ProfileUpdateResult> {
  const parsed = passwordSchema.safeParse(input);
  if (!parsed.success) return fail(firstZodMessage(parsed.error));

  const supabase = await createClient();
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData.user) return fail("You need to sign in again.");

  const { error } = await supabase.auth.updateUser({
    password: parsed.data.newPassword,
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

export async function uploadProfilePhoto(formData: FormData): Promise<ProfileUpdateResult> {
  const file = formData.get("photo");
  if (!(file instanceof File) || file.size === 0) return fail("Choose a photo.");
  if (file.size > PHOTO_LIMIT) return fail("That photo is larger than 2 MB.");

  const supabase = await createClient();
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData.user) return fail("You need to sign in again.");

  // The helper reads the real file type, enforces the size, builds the path
  // ({school}/avatars/{user id}/...) from the token and writes the files row.
  const uploaded = await supabase.functions.invoke("files-upload", {
    headers: { "x-upload-type": "avatars", "x-file-name": encodeURIComponent(file.name) },
    body: file,
  });
  if (uploaded.error) return fail(await helperMessage(uploaded.error));
  const fileId = (uploaded.data as { file?: { id?: string } } | null)?.file?.id;
  if (!fileId) return fail("The photo was not saved.");

  const { data: rows, error } = await supabase
    .from("profiles")
    .update({ photo_file_id: fileId })
    .eq("id", userData.user.id)
    .select("id")
    .returns<{ id: string }[]>();
  if (error) {
    return fail(
      error.message.includes("invalid_photo")
        ? "That file can't be used as a profile photo."
        : error.message,
    );
  }
  if (!rows || rows.length === 0) return fail("This account has no school profile.");

  revalidatePhotoPages();
  return { ok: true, notice: "Photo saved." };
}

export async function removeProfilePhoto(): Promise<ProfileUpdateResult> {
  const supabase = await createClient();
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData.user) return fail("You need to sign in again.");

  const { data: rows, error } = await supabase
    .from("profiles")
    .update({ photo_file_id: null })
    .eq("id", userData.user.id)
    .select("id")
    .returns<{ id: string }[]>();
  if (error) return fail(error.message);
  if (!rows || rows.length === 0) return fail("This account has no school profile.");

  revalidatePhotoPages();
  return { ok: true, notice: "Photo removed." };
}