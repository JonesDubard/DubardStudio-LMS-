"use client";

import { useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import { clearMustChangePassword } from "@/app/(auth)/set-password/actions";
import { AuthError, AuthField, AuthSubmit } from "@/components/auth/AuthField";
import { createClient } from "@/lib/supabase/client";

export default function SetPasswordPage() {
  const router = useRouter();
  const [password, setPassword] = useState("");
  const [confirm, setConfirm] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);

  async function onSubmit(event: FormEvent) {
    event.preventDefault();
    if (pending) return;
    if (password.length < 8) {
      setError("Use a password of at least 8 characters.");
      return;
    }
    if (password !== confirm) {
      setError("Passwords do not match.");
      return;
    }
    setPending(true);
    setError(null);
    try {
      const supabase = createClient();
      const { error: updateError } = await supabase.auth.updateUser({ password });
      if (updateError) {
        setError(updateError.message);
        return;
      }
      const cleared = await clearMustChangePassword();
      if (!cleared.ok) {
        setError(cleared.error);
        return;
      }
      router.push(cleared.homePath);
      router.refresh();
    } catch {
      setError("Could not set the password. Try again.");
    } finally {
      setPending(false);
    }
  }

  return (
    <main className="mx-auto flex min-h-screen max-w-md flex-col justify-center p-6">
      <form className="space-y-4" onSubmit={onSubmit}>
        <h1 className="text-xl font-bold">Set your password</h1>
        <p className="text-sm text-ink-secondary">
          Choose a password before continuing to TerraLearn.
        </p>
        {error ? <AuthError>{error}</AuthError> : null}
        <AuthField
          id="password"
          label="New password"
          type="password"
          autoComplete="new-password"
          value={password}
          onChange={setPassword}
        />
        <AuthField
          id="confirm"
          label="Confirm password"
          type="password"
          autoComplete="new-password"
          value={confirm}
          onChange={setConfirm}
        />
        <AuthSubmit
          pending={pending}
          label="Save password"
          pendingLabel="Saving..."
        />
      </form>
    </main>
  );
}
