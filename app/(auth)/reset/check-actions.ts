"use server";

import {
  isSyntheticEmail,
  looksLikeEmail,
  syntheticEmail,
} from "@/lib/auth/synthetic-email";
import { createAdminClient } from "@/lib/supabase/admin";

export type ResetCheckResult =
  | { ok: true; kind: "email"; email: string }
  | { ok: true; kind: "handle_only"; message: string }
  | { ok: false; error: string };

const LOGIN_ID_MESSAGE =
  "This account uses a Login ID, so a reset email can't be sent. Please contact your school administrator to reset your password — they'll issue a new claim code.";

const UNKNOWN_HANDLE_MESSAGE =
  "If this account exists, your school administrator can help you reset your password.";

/** Decide whether forgot-password can email a link, or the account is handle-only. */
export async function checkResetIdentifier(
  identifier: string,
): Promise<ResetCheckResult> {
  const value = identifier.trim();
  if (!value) return { ok: false, error: "Enter your email or Login ID." };

  if (looksLikeEmail(value)) {
    const email = value.toLowerCase();
    if (isSyntheticEmail(email)) {
      return { ok: true, kind: "handle_only", message: LOGIN_ID_MESSAGE };
    }
    return { ok: true, kind: "email", email };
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
      message: LOGIN_ID_MESSAGE,
    };
  }

  // Unknown handle: do not claim an email was sent; give admin guidance without leaking existence.
  void syntheticEmail(handle);
  return {
    ok: true,
    kind: "handle_only",
    message: UNKNOWN_HANDLE_MESSAGE,
  };
}
