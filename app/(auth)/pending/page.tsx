import Link from "next/link";
import { redirect } from "next/navigation";
import { AuthError } from "@/components/auth/AuthField";
import { readAccessTokenClaims } from "@/lib/auth/claims";
import { homePathFromAccessToken } from "@/lib/auth/home-path";
import { sessionIsActivated } from "@/lib/auth/session-ready";
import { readShellBrand } from "@/lib/branding/shell";
import { createClient } from "@/lib/supabase/server";
import { buttonPrimary, buttonSecondary } from "@/lib/ui/styles";

type PendingKind = "removed" | "suspended" | "claim" | "unregistered";

async function pendingKindForUser(): Promise<{
  kind: PendingKind;
  hasSession: boolean;
}> {
  const supabase = await createClient();
  const { data: userData } = await supabase.auth.getUser();
  const { data: sessionData } = await supabase.auth.getSession();
  const token = sessionData.session?.access_token;
  if (token) {
    const claims = readAccessTokenClaims(token);
    if (sessionIsActivated(claims)) {
      redirect(homePathFromAccessToken(token));
    }
  }

  if (!userData.user) {
    return { kind: "unregistered", hasSession: false };
  }

  const profile = await supabase
    .from("profiles")
    .select("status")
    .eq("id", userData.user.id)
    .maybeSingle<{ status: string }>();

  const membershipResult = await supabase
    .from("memberships")
    .select("status")
    .eq("profile_id", userData.user.id)
    .returns<{ status: string }[]>();

  const profileStatus = profile.data?.status;
  const membershipStatus = membershipResult.data?.[0]?.status;

  if (profileStatus === "removed" || membershipStatus === "removed") {
    return { kind: "removed", hasSession: true };
  }
  if (profileStatus === "suspended" || membershipStatus === "suspended") {
    return { kind: "suspended", hasSession: true };
  }
  if (profileStatus === "invited" || membershipStatus === "invited") {
    return { kind: "claim", hasSession: true };
  }

  const invitationResult = await supabase
    .from("invitations")
    .select("id")
    .eq("profile_id", userData.user.id)
    .eq("status", "pending")
    .eq("delivery", "claim_code")
    .limit(1)
    .returns<{ id: string }[]>();
  if (invitationResult.data?.[0]?.id) {
    return { kind: "claim", hasSession: true };
  }

  if (!profile.data) {
    return { kind: "unregistered", hasSession: true };
  }

  return { kind: "claim", hasSession: true };
}

function copyFor(
  kind: PendingKind,
  school: string,
): { title: string; body: string; showClaim: boolean } {
  if (kind === "removed") {
    return {
      title: "Access removed",
      body: `Your access to ${school} has been removed by your school administrator. Contact them if you believe this is a mistake.`,
      showClaim: false,
    };
  }
  if (kind === "suspended") {
    return {
      title: "Access paused",
      body: `Your access to ${school} is paused. Contact your school administrator.`,
      showClaim: false,
    };
  }
  if (kind === "claim") {
    return {
      title: "Activate your account",
      body: `You have an invitation to join ${school}. Enter your claim code to activate your account.`,
      showClaim: true,
    };
  }
  return {
    title: "Not connected to a school",
    body: "Your account isn't connected to a school yet. Ask your school administrator for an invitation.",
    showClaim: false,
  };
}

export default async function PendingActivationPage() {
  const brand = await readShellBrand();
  const school = brand.schoolName?.trim() || "your school";
  const { kind } = await pendingKindForUser();
  const copy = copyFor(kind, school);

  return (
    <main className="space-y-4">
      <h1 className="text-xl font-bold">{copy.title}</h1>
      <AuthError>{copy.body}</AuthError>
      {copy.showClaim ? (
        <Link
          href="/claim"
          className={`${buttonPrimary} flex min-h-12 w-full items-center justify-center`}
        >
          Claim account
        </Link>
      ) : null}
      <Link
        href="/login"
        className={`${buttonSecondary} flex min-h-12 w-full items-center justify-center`}
      >
        Back to sign in
      </Link>
    </main>
  );
}
