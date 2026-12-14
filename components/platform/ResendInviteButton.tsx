"use client";

import { useState } from "react";
import { resendFirstAdminInvite } from "@/app/(platform)/platform/actions";
import { buttonSecondary } from "@/lib/ui/styles";

/** US-008b.4: resend the first School Admin invite (same invitation, new link). */
export function ResendInviteButton({
  tenantId,
  className,
}: {
  tenantId: string;
  className?: string;
}) {
  const [pending, setPending] = useState(false);
  const [message, setMessage] = useState<{ ok: boolean; text: string } | null>(null);

  async function onClick() {
    if (pending) return;
    setPending(true);
    setMessage(null);
    try {
      const result = await resendFirstAdminInvite(tenantId);
      setMessage(
        result.ok
          ? { ok: true, text: "Invite sent." }
          : { ok: false, text: result.error },
      );
    } catch {
      setMessage({
        ok: false,
        text: "The email did not go out. Try again in a moment.",
      });
    } finally {
      setPending(false);
    }
  }

  return (
    <span className="inline-flex flex-col items-start gap-1">
      <button
        type="button"
        onClick={() => void onClick()}
        disabled={pending}
        className={className ?? buttonSecondary}
      >
        {pending ? "Sending..." : "Resend invite"}
      </button>
      {message ? (
        <span role="status" className={`text-xs ${message.ok ? "text-green-700" : "text-red-700"}`}>
          {message.text}
        </span>
      ) : null}
    </span>
  );
}