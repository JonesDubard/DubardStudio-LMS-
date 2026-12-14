"use client";

import { useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import {
  createPerson,
  type ClaimSlip,
} from "@/app/(admin)/admin/people/claim-actions";
import { CredentialSlipModal } from "@/components/admin/CredentialSlipModal";
import {
  alertError,
  buttonPrimary,
  fieldControl,
  fieldLabel,
} from "@/lib/ui/styles";

const roleLabels = {
  teacher: "Teacher",
  student: "Student",
  parent: "Parent",
} as const;

export function CreatePersonForm({
  role,
}: {
  role: keyof typeof roleLabels;
}) {
  const router = useRouter();
  const [fullName, setFullName] = useState("");
  const [email, setEmail] = useState("");
  const [pending, setPending] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [slip, setSlip] = useState<ClaimSlip | null>(null);

  async function onSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (pending) return;
    setError(null);
    setNotice(null);
    setPending(true);
    try {
      const result = await createPerson({
        fullName,
        email,
        role,
      });
      if (!result.ok) {
        setError(result.error);
        return;
      }
      if (result.mode === "claim") {
        setSlip(result.slip);
        setFullName("");
        setEmail("");
        router.refresh();
        return;
      }
      setFullName("");
      setEmail("");
      setNotice(result.notice);
      router.refresh();
    } catch {
      setError("Something went wrong. Try again.");
    } finally {
      setPending(false);
    }
  }

  return (
    <>
      <form onSubmit={onSubmit} className="flex flex-wrap items-end gap-3">
        <div className="min-w-[12rem] flex-1">
          <label className={fieldLabel} htmlFor={`create-${role}-name`}>
            Full name
          </label>
          <input
            id={`create-${role}-name`}
            value={fullName}
            onChange={(event) => setFullName(event.target.value)}
            className={fieldControl}
            required
            autoComplete="off"
          />
        </div>
        <div className="min-w-[12rem] flex-1">
          <label className={fieldLabel} htmlFor={`create-${role}-email`}>
            Email (optional)
          </label>
          <input
            id={`create-${role}-email`}
            type="email"
            value={email}
            onChange={(event) => setEmail(event.target.value)}
            className={fieldControl}
            autoComplete="off"
            placeholder="Leave blank for a claim code"
          />
        </div>
        <button type="submit" disabled={pending} className={buttonPrimary}>
          {pending
            ? "Saving..."
            : email.trim()
              ? `Invite ${roleLabels[role]}`
              : `Create ${roleLabels[role]}`}
        </button>
        {error ? (
          <p role="alert" className={`${alertError} basis-full`}>
            {error}
          </p>
        ) : null}
        {notice ? (
          <p role="status" className="basis-full text-sm text-ink-secondary">
            {notice}
          </p>
        ) : null}
      </form>
      {slip ? (
        <CredentialSlipModal slip={slip} onClose={() => setSlip(null)} />
      ) : null}
    </>
  );
}
