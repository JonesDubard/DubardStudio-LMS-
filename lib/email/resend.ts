// Sends one email through Resend. Server only (needs RESEND_API_KEY).
// A failure is logged as one JSON line ("email_send_failed", NF-10.6) and returned,
// never thrown: the caller decides what a failed email means.
import { renderTemplate, type TemplateData, type TemplateName } from "./templates";

export type SendResult = { ok: true; id?: string } | { ok: false; error: string };

export type EmailSender = <T extends TemplateName>(
  to: string,
  template: T,
  data: TemplateData[T],
  idempotencyKey?: string,
) => Promise<SendResult>;

function sanitizeResendErrorBody(body: unknown): string | undefined {
  if (!body || typeof body !== "object") return undefined;
  const record = body as Record<string, unknown>;
  const name = typeof record.name === "string" ? record.name.trim() : "";
  const message = typeof record.message === "string" ? record.message.trim() : "";
  const parts = [name, message].filter(Boolean).map((part) => part.slice(0, 120));
  return parts.length > 0 ? parts.join(": ") : undefined;
}

export const sendEmail: EmailSender = async (to, template, data, idempotencyKey) => {
  const tenantId = (data as { school: { id: string } }).school.id;
  const fail = (
    error: string,
    extras?: { status?: number },
  ): SendResult => {
    // No email body, no link, no API key. Recipient is needed to act on it (NF-10.6).
    console.error(
      JSON.stringify({
        event: "email_send_failed",
        provider: "resend",
        tenant_id: tenantId,
        recipient: to,
        template,
        ...(extras?.status !== undefined ? { status: extras.status } : {}),
        error,
      }),
    );
    return { ok: false, error };
  };
  try {
    const key = process.env.RESEND_API_KEY;
    const from = process.env.EMAIL_FROM_ADDRESS;
    if (!key || !from) return fail("email_not_configured");
    const mail = renderTemplate(template, data);
    const res = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${key}`,
        "Content-Type": "application/json",
        ...(idempotencyKey ? { "Idempotency-Key": idempotencyKey } : {}),
      },
      body: JSON.stringify({ from, to: [to], subject: mail.subject, html: mail.html, text: mail.text }),
      signal: AbortSignal.timeout(10_000),
    });
    if (!res.ok) {
      const body = await res.json().catch(() => null);
      const detail = sanitizeResendErrorBody(body);
      return fail(
        detail ? `resend_${res.status}: ${detail}` : `resend_${res.status}`,
        { status: res.status },
      );
    }
    const body = (await res.json().catch(() => ({}))) as { id?: string };
    return { ok: true, id: body.id };
  } catch (e) {
    return fail(e instanceof Error ? e.message.slice(0, 200) : "send_failed");
  }
};
