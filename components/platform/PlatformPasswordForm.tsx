"use client";

import { useState, type FormEvent } from "react";
import { updatePlatformAdminPassword } from "@/app/(platform)/platform/settings/actions";
import { FormField } from "@/components/shared/FormField";
import {
  alertError,
  buttonPrimary,
  fieldControl,
  surfaceCard,
} from "@/lib/ui/styles";

export function PlatformPasswordForm() {
  const [password, setPassword] = useState("");
  const [confirm, setConfirm] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [pending, setPending] = useState(false);

  async function onSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError(null);
    setNotice(null);
    setPending(true);
    const result = await updatePlatformAdminPassword({
      password,
      confirmPassword: confirm,
    });
    setPending(false);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    setPassword("");
    setConfirm("");
    setNotice(result.notice ?? "Password updated.");
  }

  return (
    <form
      onSubmit={(event) => void onSubmit(event)}
      className={`${surfaceCard} space-y-5 p-5`}
      aria-labelledby="platform-password-heading"
    >
      <div>
        <h2 id="platform-password-heading" className="text-sm font-medium text-ink">
          Change password
        </h2>
        <p className="mt-1 text-xs text-ink-muted">
          Choose a password you haven&apos;t used before. At least 8 characters.
        </p>
      </div>
      <FormField id="platform-new-password" label="New password">
        <input
          id="platform-new-password"
          name="password"
          type="password"
          autoComplete="new-password"
          value={password}
          onChange={(event) => setPassword(event.target.value)}
          className={fieldControl}
          required
          minLength={8}
        />
      </FormField>
      <FormField id="platform-confirm-password" label="Confirm password">
        <input
          id="platform-confirm-password"
          name="confirmPassword"
          type="password"
          autoComplete="new-password"
          value={confirm}
          onChange={(event) => setConfirm(event.target.value)}
          className={fieldControl}
          required
          minLength={8}
        />
      </FormField>
      {error ? (
        <p role="alert" className={alertError}>
          {error}
        </p>
      ) : null}
      {notice ? (
        <p role="status" className="text-sm text-ink-secondary">
          {notice}
        </p>
      ) : null}
      <button type="submit" disabled={pending} className={buttonPrimary}>
        {pending ? "Saving..." : "Update password"}
      </button>
    </form>
  );
}
