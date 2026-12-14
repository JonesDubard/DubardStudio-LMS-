import Link from "next/link";
import { AuthError } from "@/components/auth/AuthField";
import { buttonPrimary, buttonSecondary } from "@/lib/ui/styles";

export default function PendingActivationPage() {
  return (
    <main className="space-y-4">
      <h1 className="text-xl font-bold">Account not activated yet</h1>
      <AuthError>
        This Login ID exists, but the account has not been claimed. Use your claim
        code, or ask your school admin to reset your password and give you a new
        slip.
      </AuthError>
      <Link href="/claim" className={`${buttonPrimary} flex min-h-12 w-full items-center justify-center`}>
        Claim account
      </Link>
      <Link href="/login" className={`${buttonSecondary} flex min-h-12 w-full items-center justify-center`}>
        Back to sign in
      </Link>
    </main>
  );
}
