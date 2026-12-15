"use client";

import { useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import { updatePlatformAdminProfile } from "@/app/(platform)/platform/settings/actions";
import { FormField } from "@/components/shared/FormField";
import {
  alertError,
  buttonPrimary,
  fieldControl,
  surfaceCard,
} from "@/lib/ui/styles";

export function PlatformProfileForm({
  fullName,
  email,
}: {
  fullName: string;
  email: string | null;
}) {
  const router = useRouter();
  const [name, setName] = useState(fullName);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [pending, setPending] = useState(false);

  async function onSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError(null);
    setNotice(null);
    setPending(true);
    const result = await updatePlatformAdminProfile({ fullName: name });
    setPending(false);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    setNotice(result.notice ?? "Name updated.");
    router.refresh();
  }

  return (
    <form
      onSubmit={(event) => void onSubmit(event)}
      className={`${surfaceCard} space-y-5 p-5`}
      aria-labelledby="platform-profile-heading"
    >
      <div>
        <h2 id="platform-profile-heading" className="text-sm font-medium text-ink">
          Profile
        </h2>
        <p className="mt-1 text-xs text-ink-muted">
          Your name appears in audit logs when you change schools.
        </p>
      </div>
      <FormField id="platform-full-name" label="Full name">
        <input
          id="platform-full-name"
          name="fullName"
          type="text"
          autoComplete="name"
          maxLength={200}
          required
          value={name}
          disabled={pending}
          onChange={(event) => {
            setName(event.target.value);
            setNotice(null);
          }}
          className={fieldControl}
        />
      </FormField>
      <FormField id="platform-email" label="Email">
        <input
          id="platform-email"
          type="email"
          value={email ?? ""}
          readOnly
          className={`${fieldControl} bg-surface-muted text-ink-secondary`}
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
        {pending ? "Saving..." : "Save name"}
      </button>
    </form>
  );
}
