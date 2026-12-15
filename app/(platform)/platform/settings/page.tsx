import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { PlatformPasswordForm } from "@/components/platform/PlatformPasswordForm";
import { PlatformProfileForm } from "@/components/platform/PlatformProfileForm";
import { assertPlatformAdmin } from "@/lib/platform/schools";
import { createAdminClient } from "@/lib/supabase/admin";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = {
  title: "Platform Admin — Settings",
};

export default async function PlatformSettingsPage() {
  await assertPlatformAdmin();

  const supabase = await createClient();
  const { data: userData } = await supabase.auth.getUser();
  if (!userData.user) notFound();

  const admin = createAdminClient();
  const profile = await admin
    .from("platform_admins")
    .select("full_name, email")
    .eq("id", userData.user.id)
    .maybeSingle<{ full_name: string; email: string | null }>();

  if (profile.error || !profile.data) notFound();

  const email = profile.data.email ?? userData.user.email ?? null;

  return (
    <main className="min-w-0 flex-1">
      <div className="mx-auto max-w-2xl space-y-6 p-4 lg:p-8">
        <header>
          <p className="text-xs font-medium text-ink-muted">Platform</p>
          <h1 className="mt-1 text-xl font-semibold tracking-tight md:text-2xl">
            Settings
          </h1>
          <p className="mt-2 text-sm text-ink-secondary">
            Update your name and password for this platform account.
          </p>
        </header>

        <PlatformProfileForm fullName={profile.data.full_name} email={email} />
        <PlatformPasswordForm />
      </div>
    </main>
  );
}
