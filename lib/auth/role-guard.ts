import { redirect } from "next/navigation";
import { readAccessTokenClaims } from "@/lib/auth/claims";
import { homePathForRoles } from "@/lib/auth/home-path";
import { createClient } from "@/lib/supabase/server";

/**
 * Layout-level persona gate. Wrong role (or platform_admin on a school shell)
 * redirects to that user's home via homePathForRoles — no loops when homes
 * live under the matching layout.
 */
export async function requirePersonaRole(
  requiredRole: "school_admin" | "teacher",
): Promise<void> {
  const supabase = await createClient();
  const { data: sessionData } = await supabase.auth.getSession();
  const token = sessionData.session?.access_token;
  if (!token) {
    redirect("/login");
  }
  const roles = readAccessTokenClaims(token).app_roles;
  if (!roles.includes(requiredRole)) {
    redirect(homePathForRoles(roles));
  }
}
