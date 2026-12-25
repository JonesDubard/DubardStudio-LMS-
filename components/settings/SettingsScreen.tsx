import { SignOutButton } from "@/components/shared/SignOutButton";
import { ChangePasswordForm } from "@/components/settings/ChangePasswordForm";
import { ProfileForm } from "@/components/settings/ProfileForm";
import {
  isSyntheticEmail,
  SYNTHETIC_EMAIL_DOMAIN,
} from "@/lib/auth/synthetic-email";
import { createClient } from "@/lib/supabase/server";
import { surfaceCard } from "@/lib/ui/styles";

function handleFromSyntheticEmail(email: string): string | null {
  if (!isSyntheticEmail(email)) return null;
  const handle = email.trim().toLowerCase().split(`@${SYNTHETIC_EMAIL_DOMAIN}`)[0];
  return handle || null;
}

/** A short-lived link to the profile photo, made by the files-sign function. */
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

export async function SettingsScreen() {
  const supabase = await createClient();
  const { data: userData } = await supabase.auth.getUser();

  const profileResult = userData.user
    ? await supabase
        .from("profiles")
        .select("full_name, email, phone, photo_file_id, login_handle")
        .eq("id", userData.user.id)
        .maybeSingle<{
          full_name: string;
          email: string;
          phone: string | null;
          photo_file_id: string | null;
          login_handle: string | null;
        }>()
    : { data: null, error: null };

  if (profileResult.error) {
    throw new Error(`profiles: ${profileResult.error.message}`);
  }

  const profile = profileResult.data;
  const loginEmail = userData.user?.email ?? profile?.email ?? "";
  const loginHandle =
    profile?.login_handle?.trim() || handleFromSyntheticEmail(loginEmail);
  const isHandleOnly = Boolean(loginHandle) || isSyntheticEmail(loginEmail);
  const photoUrl = await photoLink(supabase, profile?.photo_file_id ?? null);

  return (
    <main className="mx-auto w-full max-w-3xl space-y-6 px-4 py-6 md:px-8">
      <div>
        <p className="text-xs font-medium text-ink-muted">Account</p>
        <h1 className="mt-1 text-xl font-semibold tracking-tight text-ink md:text-2xl">
          Settings
        </h1>
      </div>
      {profile ? (
        <ProfileForm
          fullName={profile.full_name}
          email={isHandleOnly ? "" : loginEmail}
          loginHandle={loginHandle}
          isHandleOnly={isHandleOnly}
          phone={profile.phone ?? ""}
          photoUrl={photoUrl}
        />
      ) : (
        <p className={`${surfaceCard} p-5 text-sm leading-6 text-ink-secondary`}>
          This account has no school profile.
        </p>
      )}
      <ChangePasswordForm />
      <div className="border-t border-line pt-6 pb-[env(safe-area-inset-bottom)]">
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
  );
}
