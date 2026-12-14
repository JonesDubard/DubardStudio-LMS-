"use server";

import { revalidatePath } from "next/cache";
import { homePathFromAccessToken } from "@/lib/auth/home-path";
import { createAdminClient } from "@/lib/supabase/admin";
import { createClient } from "@/lib/supabase/server";

export async function clearMustChangePassword(): Promise<
  { ok: true; homePath: string } | { ok: false; error: string }
> {
  const supabase = await createClient();
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData.user) {
    return { ok: false, error: "You need to sign in again." };
  }

  const admin = createAdminClient();
  const updated = await admin
    .from("profiles")
    .update({ must_change_password: false })
    .eq("id", userData.user.id);
  if (updated.error) {
    return { ok: false, error: updated.error.message };
  }

  const { data: sessionData } = await supabase.auth.getSession();
  const homePath = homePathFromAccessToken(sessionData.session?.access_token);
  revalidatePath("/set-password");
  return { ok: true, homePath };
}
