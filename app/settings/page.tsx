import type { Metadata } from "next";
import Link from "next/link";
import { homePathFromAccessToken } from "@/lib/auth/home-path";
import { createClient } from "@/lib/supabase/server";
import { buttonSecondary, surfaceCard } from "@/lib/ui/styles";
import { SignOutButton } from "@/components/shared/SignOutButton";
import { ProfileForm } from "./ProfileForm";

export const metadata: Metadata = {
  title: "Settings",
};

/** A short-lived link to the profile photo, made by the files-sign function. No photo, or any problem: null. */
async function photoLink(
  supabase: Awaited<ReturnType<typeof createClient>>,
  fileId: string | null,
): Promise<string | null> {
  if (!fileId) return null;
  const { data, error } = await supabase.functions.invoke("files-sign", {
    body: { file_id: fileId },
  });
  if (error) return null;
  return (data as { url?: string } | null)?.url ?? null;
}

export default async function SettingsPage({
  searchParams,
}: {
  searchParams: Promise<{ child?: string }>;
}) {
  const { child } = await searchParams;
  const supabase = await createClient();
  const { data: userData } = await supabase.auth.getUser();
  const { data: sessionData } = await supabase.auth.getSession();
  const home = homePathFromAccessToken(sessionData.session?.access_token);
  const backHref =
    home.startsWith("/parent") && child ? `${home}?child=${encodeURIComponent(child)}` : home;

  const profileResult = userData.user
    ? await supabase
        .from("profiles")
        .select("full_name, email, phone, photo_file_id")
        .eq("id", userData.user.id)
        .maybeSingle<{
          full_name: string;
          email: string;
          phone: string | null;
          photo_file_id: string | null;
        }>()
    : { data: null, error: null };

  if (profileResult.error) {
    throw new Error(`profiles: ${profileResult.error.message}`);
  }

  const profile = profileResult.data;
  const loginEmail = userData.user?.email ?? profile?.email ?? "";
  const photoUrl = await photoLink(supabase, profile?.photo_file_id ?? null);

  return (
    <div className="min-h-screen bg-canvas">
      <header className="border-b border-line bg-surface px-4 py-5 md:px-8">
        <div className="mx-auto flex w-full max-w-3xl items-center justify-between gap-3">
          <div className="min-w-0">
            <p className="text-xs font-medium text-ink-muted">Account</p>
            <h1 className="mt-1 text-xl font-semibold tracking-tight text-ink md:text-2xl">
              Settings
            </h1>
          </div>
          <Link href={backHref} className={buttonSecondary}>
            Back
          </Link>
        </div>
      </header>
      <main className="mx-auto w-full max-w-3xl px-4 py-6 md:px-8">
        {profile ? (
          <ProfileForm
            fullName={profile.full_name}
            email={loginEmail}
            phone={profile.phone ?? ""}
            photoUrl={photoUrl}
          />
        ) : (
          <p className={`${surfaceCard} p-5 text-sm leading-6 text-ink-secondary`}>
            This account has no school profile.
          </p>
        )}
        <div className="mt-8 border-t border-line pt-6 pb-[env(safe-area-inset-bottom)]">
          <SignOutButton variant="menu" label="Sign Out" />
          <div className="mt-6">
            <p className="text-sm font-medium text-ink">Signed in somewhere else?</p>
            <p className="mt-1 text-sm text-ink-secondary">
              Log out on every phone and computer where this account is signed in.
            </p>
            <div className="mt-3">
              <SignOutButton variant="menu" label="Log out of all devices" scope="global" />
            </div>
          </div>
        </div>
      </main>
    </div>
  );
}