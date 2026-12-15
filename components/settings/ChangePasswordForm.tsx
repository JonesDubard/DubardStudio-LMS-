"use client";

import { useEffect, useState, type FormEvent } from "react";
import { FormField } from "@/components/shared/FormField";
import { changeOwnPassword } from "@/app/settings/actions";
import {
  alertError,
  buttonPrimary,
  fieldControl,
  surfaceCard,
} from "@/lib/ui/styles";

export function ChangePasswordForm() {
  const [password, setPassword] = useState("");
  const [confirm, setConfirm] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [pending, setPending] = useState(false);
  const [ready, setReady] = useState(false);

  useEffect(() => {
    setReady(true);
  }, []);

  async function onSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError(null);
    setNotice(null);
    setPending(true);
    const result = await changeOwnPassword({
      newPassword: password,
      confirmPassword: confirm,
    });
    setPending(false);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    setPassword("");
    setConfirm("");
    setNotice(result.notice);
  }

  return (
    <form
      onSubmit={onSubmit}
      className={`${surfaceCard} space-y-5 p-5`}
      aria-labelledby="change-password-heading"
    >
      <div>
        <h2 id="change-password-heading" className="text-sm font-medium text-ink">
          Change password
        </h2>
        <p className="mt-1 text-xs text-ink-muted">
          Choose a password you haven&apos;t used before. At least 8 characters.
        </p>
      </div>
      <FormField id="new-password" label="New password">
        <input
          id="new-password"
          name="newPassword"
          type="password"
          autoComplete="new-password"
          value={password}
          onChange={(event) => setPassword(event.target.value)}
          className={fieldControl}
          required
          minLength={8}
        />
      </FormField>
      <FormField id="confirm-password" label="Confirm password">
        <input
          id="confirm-password"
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
      <button type="submit" disabled={pending || !ready} className={buttonPrimary}>
        {pending ? "Saving..." : "Update password"}
      </button>
    </form>
  );
}
