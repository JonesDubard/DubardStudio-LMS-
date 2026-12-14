"use client";

import Link from "next/link";
import { useEffect, useState, type SubmitEvent } from "react";
import { checkResetIdentifier } from "@/app/(auth)/reset/check-actions";
import { createClient } from "@/lib/supabase/client";
import { AuthError, AuthField, AuthSubmit } from "@/components/auth/AuthField";
import {
  RESET_COOLDOWN_SECONDS,
  formatCountdown,
  resetWaitSeconds,
} from "@/lib/auth/reset-cooldown";
import { buttonSecondary } from "@/lib/ui/styles";

export function ResetRequestForm() {
  const [identifier, setIdentifier] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [info, setInfo] = useState<string | null>(null);
  const [sent, setSent] = useState(false);
  const [pending, setPending] = useState(false);
  const [cooldown, setCooldown] = useState(0);

  useEffect(() => {
    if (cooldown <= 0) return;
    const timer = setTimeout(() => setCooldown((left) => left - 1), 1000);
    return () => clearTimeout(timer);
  }, [cooldown]);

  async function sendLink() {
    setError(null);
    setInfo(null);
    setPending(true);

    const checked = await checkResetIdentifier(identifier);
    if (!checked.ok) {
      setError(checked.error);
      setPending(false);
      return;
    }
    if (checked.kind === "handle_only") {
      setInfo(checked.message);
      setPending(false);
      return;
    }

    const supabase = createClient();
    const redirectTo = `${window.location.origin}/reset/confirm`;
    const { error: resetError } = await supabase.auth.resetPasswordForEmail(
      checked.email,
      { redirectTo },
    );
    setPending(false);

    const wait = resetWaitSeconds(resetError);
    if (wait !== null) {
      setCooldown(wait);
      return;
    }
    if (resetError) {
      setError(resetError.message);
      return;
    }

    setSent(true);
    setCooldown(RESET_COOLDOWN_SECONDS);
  }

  function onSubmit(event: SubmitEvent<HTMLFormElement>) {
    event.preventDefault();
    void sendLink();
  }

  const waiting = cooldown > 0;

  return (
    <form className="space-y-4" method="post" onSubmit={onSubmit}>
      <h1 className="text-xl font-bold">Reset password</h1>
      {error ? <AuthError>{error}</AuthError> : null}
      {info ? (
        <p role="status" className="text-sm text-ink-secondary">
          {info}
        </p>
      ) : null}
      {sent ? (
        <p className="text-sm">Check your email for a reset link.</p>
      ) : (
        <AuthField
          id="identifier"
          label="Email or Login ID"
          type="text"
          autoComplete="username"
          value={identifier}
          onChange={setIdentifier}
        />
      )}

      {waiting ? (
        <p className="text-sm text-ink-secondary" role="status" aria-live="polite">
          You can ask for another link in{" "}
          <span className="font-medium tabular-nums text-ink">
            {formatCountdown(cooldown)}
          </span>
          .
        </p>
      ) : null}

      {sent ? (
        <button
          type="button"
          className={`${buttonSecondary} min-h-12 w-full`}
          disabled={pending || waiting}
          onClick={() => void sendLink()}
        >
          {pending ? "Sending..." : "Didn't get it? Send again"}
        </button>
      ) : (
        <AuthSubmit
          pending={pending || waiting}
          label="Send reset link"
          pendingLabel={waiting ? "Please wait..." : "Sending..."}
        />
      )}
      <p className="text-sm">
        <Link href="/login" className="underline">
          Back to sign in
        </Link>
      </p>
    </form>
  );
}
