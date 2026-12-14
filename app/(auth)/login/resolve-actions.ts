"use server";

import { looksLikeEmail, syntheticEmail } from "@/lib/auth/synthetic-email";
import { createAdminClient } from "@/lib/supabase/admin";

/**
 * Maps Email or Login ID to the Auth email used by signInWithPassword.
 * Does not reveal whether a handle exists beyond returning a synthetic address
 * for well-formed handles (Auth still rejects bad passwords).
 */
export async function resolveLoginIdentifier(
  identifier: string,
): Promise<{ ok: true; email: string } | { ok: false; error: string }> {
  const value = identifier.trim();
  if (!value) return { ok: false, error: "Enter your email or Login ID." };

  if (looksLikeEmail(value)) {
    return { ok: true, email: value.toLowerCase() };
  }

  const handle = value.toLowerCase();
  if (!/^[a-z0-9]+(?:-[a-z0-9]+)+$/.test(handle)) {
    return { ok: false, error: "Enter a valid email or Login ID." };
  }

  const admin = createAdminClient();
  const found = await admin
    .from("profiles")
    .select("login_handle")
    .eq("login_handle", handle)
    .maybeSingle<{ login_handle: string }>();

  if (found.error) {
    return { ok: false, error: "Could not check that Login ID. Try again." };
  }

  // Always map to synthetic email shape so timing does not leak existence.
  return { ok: true, email: syntheticEmail(found.data?.login_handle ?? handle) };
}
