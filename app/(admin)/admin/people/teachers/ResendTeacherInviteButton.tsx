"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { alertError, buttonSecondary } from "@/lib/ui/styles";
import { resendTeacherInvite } from "./actions";

/** US-030: resend a pending teacher invite (same invitation, new link, 7 new days). */
export function ResendTeacherInviteButton({ invitationId }: { invitationId: string }) {
  const router = useRouter();
  const [pending, setPending] = useState(false);
  const [message, setMessage] = useState<{ ok: boolean; text: string } | null>(null);

  async function onClick() {
    setPending(true);
    setMessage(null);
    const result = await resendTeacherInvite(invitationId);
    setPending(false);
    setMessage(
      result.ok
        ? { ok: true, text: result.notice ?? "Invite sent again." }
        : { ok: false, text: result.error },
    );
    if (result.ok) router.refresh();
  }

  return (
    <span className="inline-flex max-w-[14rem] flex-col items-start gap-1">
      <button
        type="button"
        onClick={() => void onClick()}
        disabled={pending}
        className={`${buttonSecondary} whitespace-nowrap`}
      >
        {pending ? "Sending..." : "Resend"}
      </button>
      {message ? (
        message.ok ? (
          <span
            role="status"
            className="rounded-xl border border-emerald-200 bg-emerald-50 px-2.5 py-1.5 text-xs leading-snug text-emerald-700"
          >
            {message.text}
          </span>
        ) : (
          <span role="alert" className={`${alertError} text-xs leading-snug`}>
            {message.text}
          </span>
        )
      ) : null}
    </span>
  );
}
