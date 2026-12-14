"use client";

import Link from "next/link";
import { useState, type FormEvent } from "react";
import {
  completeClaim,
  previewClaim,
  type ClaimPreview,
} from "@/app/(auth)/claim/actions";
import { AuthError, AuthField, AuthSubmit } from "@/components/auth/AuthField";
import { buttonSecondary } from "@/lib/ui/styles";

export default function ClaimPage() {
  const [code, setCode] = useState("");
  const [password, setPassword] = useState("");
  const [confirm, setConfirm] = useState("");
  const [contactEmail, setContactEmail] = useState("");
  const [contactPhone, setContactPhone] = useState("");
  const [preview, setPreview] = useState<Extract<ClaimPreview, { ok: true }> | null>(
    null,
  );
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState<string | null>(null);
  const [pending, setPending] = useState(false);

  async function onPreview(event: FormEvent) {
    event.preventDefault();
    if (pending) return;
    setPending(true);
    setError(null);
    try {
      const result = await previewClaim(code);
      if (!result.ok) {
        setError(result.error);
        setPreview(null);
        return;
      }
      setPreview(result);
    } catch {
      setError("Could not check that code. Try again.");
    } finally {
      setPending(false);
    }
  }

  async function onComplete(event: FormEvent) {
    event.preventDefault();
    if (pending || !preview) return;
    if (password !== confirm) {
      setError("Passwords do not match.");
      return;
    }
    setPending(true);
    setError(null);
    try {
      const result = await completeClaim({
        code,
        password,
        contactEmail,
        contactPhone,
      });
      if (!result.ok) {
        setError(result.error);
        return;
      }
      setDone(result.loginHandle);
    } catch {
      setError("Could not finish claiming. Try again.");
    } finally {
      setPending(false);
    }
  }

  if (done) {
    return (
      <main className="mx-auto flex min-h-screen max-w-md flex-col justify-center gap-4 p-6">
        <h1 className="text-xl font-semibold">Account ready</h1>
        <p className="text-sm text-ink-secondary">
          Sign in with Login ID <span className="font-mono font-medium text-ink">{done}</span>{" "}
          and the password you just set.
        </p>
        <Link href="/login" className="text-sm underline">
          Go to sign in
        </Link>
      </main>
    );
  }

  return (
    <main className="mx-auto flex min-h-screen max-w-md flex-col justify-center p-6">
      {!preview ? (
        <form className="space-y-4" onSubmit={onPreview}>
          <h1 className="text-xl font-bold">Claim your account</h1>
          <p className="text-sm text-ink-secondary">
            Enter the claim code from the paper slip your school gave you.
          </p>
          {error ? <AuthError>{error}</AuthError> : null}
          <AuthField
            id="claim-code"
            label="Claim code"
            value={code}
            onChange={setCode}
            autoComplete="one-time-code"
            className="auth-field"
          />
          <AuthSubmit
            pending={pending}
            label="Continue"
            pendingLabel="Checking..."
          />
          <p className="text-sm">
            <Link href="/login" className="underline">
              Back to sign in
            </Link>
          </p>
        </form>
      ) : (
        <form className="space-y-4" onSubmit={onComplete}>
          <h1 className="text-xl font-bold">Confirm and set password</h1>
          <div className="rounded-lg border border-line bg-surface-muted p-4 text-sm">
            <p>
              <span className="text-ink-muted">Name:</span> {preview.fullName}
            </p>
            <p className="mt-1 capitalize">
              <span className="text-ink-muted">Role:</span>{" "}
              {String(preview.role ?? "").replaceAll("_", " ") || "—"}
            </p>
            <p className="mt-1">
              <span className="text-ink-muted">School:</span> {preview.schoolName}
            </p>
            <p className="mt-1">
              <span className="text-ink-muted">Login ID:</span>{" "}
              <span className="font-mono">{preview.loginHandle}</span>
            </p>
          </div>
          {error ? <AuthError>{error}</AuthError> : null}
          <AuthField
            id="password"
            label="New password"
            type="password"
            autoComplete="new-password"
            value={password}
            onChange={setPassword}
            className="auth-field"
          />
          <AuthField
            id="confirm"
            label="Confirm password"
            type="password"
            autoComplete="new-password"
            value={confirm}
            onChange={setConfirm}
            className="auth-field"
          />
          <AuthField
            id="contact-email"
            label="Contact email (optional)"
            type="email"
            value={contactEmail}
            onChange={setContactEmail}
            className="auth-field"
            required={false}
          />
          <AuthField
            id="contact-phone"
            label="Phone (optional)"
            value={contactPhone}
            onChange={setContactPhone}
            className="auth-field"
            required={false}
          />
          <AuthSubmit
            pending={pending}
            label="Claim account"
            pendingLabel="Saving..."
          />
          <button
            type="button"
            className={`${buttonSecondary} w-full`}
            onClick={() => {
              setPreview(null);
              setPassword("");
              setConfirm("");
            }}
          >
            Use a different code
          </button>
        </form>
      )}
    </main>
  );
}
