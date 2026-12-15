import { redirect } from "next/navigation";
import { settingsPathFromAccessToken } from "@/lib/auth/home-path";
import { readAccessTokenClaims } from "@/lib/auth/claims";
import { createClient } from "@/lib/supabase/server";

/** Ensures the signed-in user belongs in this settings shell; otherwise redirects. */
export async function requireSettingsRole(
  allowedRole: "student" | "parent" | "teacher" | "school_admin",
): Promise<void> {
  const supabase = await createClient();
  const { data: sessionData } = await supabase.auth.getSession();
  const token = sessionData.session?.access_token;
  if (!token) {
    redirect("/login");
  }
  const roles = readAccessTokenClaims(token).app_roles;
  if (!roles.includes(allowedRole)) {
    redirect(settingsPathFromAccessToken(token));
  }
}
