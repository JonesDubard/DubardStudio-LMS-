// Sends a job's invite emails with the app's own email code (NF-10: _shared/mail.ts),
// so they look exactly like every other invite: same "invite" template, school name and
// logo, same Resend retries and Sentry alerts.
import { sendEmail as appSendEmail } from "../mail.ts";
import type { SendInviteEmail } from "./csv-import.ts";

export function mailSender(send: typeof appSendEmail = appSendEmail): SendInviteEmail {
    return async (mail) => {
        try {
            await send(mail.to, "invite", {
                school: {
                    id: mail.school.id,
                    name: mail.school.name,
                    logoUrl: mail.school.logoUrl,
                    primaryColor: mail.school.primaryColor,
                },
                acceptUrl: mail.acceptUrl,
                roleLabel: mail.role,
                inviteeName: mail.inviteeName,
            }, { idempotencyKey: mail.idempotencyKey });
            return { ok: true };
        } catch (e) {
            // EmailError carries a code such as not_configured or provider_unavailable.
            const code = (e as { code?: string }).code;
            return { ok: false, error: code ?? (e instanceof Error ? e.message : "send_failed") };
        }
    };
}
