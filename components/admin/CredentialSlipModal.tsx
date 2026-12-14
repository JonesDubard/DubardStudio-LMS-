"use client";

import { useEffect, useState } from "react";
import { X } from "lucide-react";
import type { ClaimSlip } from "@/app/(admin)/admin/people/claim-actions";
import { buttonPrimary, buttonSecondary } from "@/lib/ui/styles";

function roleLabel(role: string): string {
  return String(role ?? "").replaceAll("_", " ") || "person";
}

function claimUrl(subdomain: string): string {
  const root = process.env.NEXT_PUBLIC_ROOT_DOMAIN?.trim() || "localhost:3000";
  const protocol = root.includes("localhost") ? "http" : "https";
  return `${protocol}://${subdomain}.${root}/claim`;
}

export function CredentialSlipModal({
  slip,
  onClose,
}: {
  slip: ClaimSlip;
  onClose: () => void;
}) {
  const [copied, setCopied] = useState(false);
  const url = claimUrl(slip.schoolSubdomain);
  const expires = new Date(slip.expiresAt).toLocaleString();

  useEffect(() => {
    function onKey(event: KeyboardEvent) {
      if (event.key === "Escape") onClose();
    }
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [onClose]);

  async function copyAll() {
    const text = [
      `School: ${slip.schoolName}`,
      `Name: ${slip.fullName}`,
      `Role: ${roleLabel(slip.role)}`,
      `Login ID: ${slip.loginHandle}`,
      `Claim code: ${slip.claimCode}`,
      `Claim at: ${url}`,
      `Expires: ${expires}`,
    ].join("\n");
    await navigator.clipboard.writeText(text);
    setCopied(true);
  }

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-overlay p-4 print:static print:bg-transparent"
      onClick={(event) => {
        if (event.target === event.currentTarget) onClose();
      }}
    >
      <section
        role="dialog"
        aria-modal="true"
        aria-labelledby="credential-slip-title"
        className="max-h-[90vh] w-full max-w-lg overflow-y-auto rounded-lg border border-line bg-surface p-6 text-ink shadow-lift print:max-w-none print:border-0 print:shadow-none"
      >
        <div className="flex items-start justify-between gap-4 print:hidden">
          <div>
            <p className="text-xs font-medium uppercase tracking-wide text-ink-muted">
              Credential slip
            </p>
            <h2 id="credential-slip-title" className="mt-1 text-lg font-semibold">
              Share this once
            </h2>
          </div>
          <button
            type="button"
            className={`${buttonSecondary} min-h-10 px-2.5`}
            onClick={onClose}
            aria-label="Close"
          >
            <X size={18} aria-hidden />
          </button>
        </div>

        <p className="mt-3 text-sm text-ink-secondary print:hidden">
          This claim code will not be shown again. Copy or print it for the person.
        </p>

        <dl className="mt-5 space-y-3 text-sm">
          <div>
            <dt className="text-ink-muted">School</dt>
            <dd className="font-medium">{slip.schoolName}</dd>
          </div>
          <div>
            <dt className="text-ink-muted">Name</dt>
            <dd className="font-medium">{slip.fullName}</dd>
          </div>
          <div>
            <dt className="text-ink-muted">Role</dt>
            <dd className="font-medium capitalize">{roleLabel(slip.role)}</dd>
          </div>
          <div>
            <dt className="text-ink-muted">Login ID</dt>
            <dd className="font-mono font-semibold tracking-wide">{slip.loginHandle}</dd>
          </div>
          <div>
            <dt className="text-ink-muted">Claim code</dt>
            <dd className="font-mono text-lg font-semibold tracking-wider">
              {slip.claimCode}
            </dd>
          </div>
          <div>
            <dt className="text-ink-muted">Claim at</dt>
            <dd className="break-all font-medium">{url}</dd>
          </div>
          <div>
            <dt className="text-ink-muted">Expires</dt>
            <dd className="font-medium">{expires}</dd>
          </div>
        </dl>

        <div className="mt-6 flex flex-wrap justify-end gap-2 print:hidden">
          <button type="button" className={buttonSecondary} onClick={() => void copyAll()}>
            {copied ? "Copied" : "Copy"}
          </button>
          <button type="button" className={buttonSecondary} onClick={() => window.print()}>
            Print
          </button>
          <button type="button" className={buttonPrimary} onClick={onClose}>
            Done
          </button>
        </div>
      </section>
    </div>
  );
}
