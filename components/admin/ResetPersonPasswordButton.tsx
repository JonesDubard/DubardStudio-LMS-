"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import {
  regeneratePersonClaim,
  type ClaimSlip,
} from "@/app/(admin)/admin/people/claim-actions";
import { CredentialSlipModal } from "@/components/admin/CredentialSlipModal";
import { buttonSecondary } from "@/lib/ui/styles";

export function ResetPersonPasswordButton({
  profileId,
}: {
  profileId: string;
}) {
  const router = useRouter();
  const [pending, setPending] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [slip, setSlip] = useState<ClaimSlip | null>(null);

  async function onClick() {
    if (pending) return;
    setPending(true);
    setError(null);
    try {
      const result = await regeneratePersonClaim(profileId);
      if (!result.ok) {
        setError(result.error);
        return;
      }
      if (result.mode === "claim") {
        setSlip(result.slip);
        router.refresh();
      }
    } catch {
      setError("Could not reset the password.");
    } finally {
      setPending(false);
    }
  }

  return (
    <span className="inline-flex flex-col items-start gap-1">
      <button
        type="button"
        className={buttonSecondary}
        disabled={pending}
        onClick={() => void onClick()}
      >
        {pending ? "Resetting..." : "Reset password"}
      </button>
      {error ? (
        <span role="alert" className="text-xs text-red-700">
          {error}
        </span>
      ) : null}
      {slip ? (
        <CredentialSlipModal slip={slip} onClose={() => setSlip(null)} />
      ) : null}
    </span>
  );
}
