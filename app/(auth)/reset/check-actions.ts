"use server";

import { looksLikeEmail, syntheticEmail } from "@/lib/auth/synthetic-email";
import { createAdminClient } from "@/lib/supabase/admin";

export type ResetCheckResult =
  | { ok: true; kind: "email"; email: string }
  | { ok: true; kind: "handle_only"; message: string }
  | { ok: false; error: string };

/** Decide whether forgot-password can email a link, or the account is handle-only. */
export async function checkResetIdentifier(
  identifier: string,
): Promise<ResetCheckResult> {
  const value = identifier.trim();
  if (!value) return { ok: false, error: "Enter your email or Login ID." };

  if (looksLikeEmail(value)) {
    return { ok: true, kind: "email", email: value.toLowerCase() };
  }

  const handle = value.toLowerCase();
  const admin = createAdminClient();
  const found = await admin
    .from("profiles")
    .select("login_handle, email")
    .eq("login_handle", handle)
    .maybeSingle<{ login_handle: string; email: string | null }>();

  if (found.error) {
    return { ok: false, error: "Could not check that Login ID. Try again." };
  }

  if (found.data?.login_handle) {
    return {
      ok: true,
      kind: "handle_only",
      message:
        "This account has no email for password reset. Contact your school admin to reset your password.",
    };
  }

  // Unknown handle: do not claim an email was sent; give the same admin guidance.
  void syntheticEmail(handle);
  return {
    ok: true,
    kind: "handle_only",
    message:
      "If this is a Login ID account, it has no email for password reset. Contact your school admin.",
  };
}
