/**
 * Sentry settings shared by the browser, server and edge configs (NF-17, website side).
 *
 * Privacy rules, the same as the Edge Functions (supabase/functions/_shared/sentry_scrub.ts):
 *   - no user, no request (URL, headers, cookies, form bodies), no breadcrumbs, no extra data
 *   - anything that looks like an email address is blanked out of error text
 *   - Sentry only starts when a DSN is set, so local runs and tests never report
 *
 * The DSN comes from NEXT_PUBLIC_SENTRY_DSN, or SENTRY_DSN (next.config.js copies SENTRY_DSN
 * into NEXT_PUBLIC_SENTRY_DSN at build time, so the browser gets it too). A DSN is not a secret.
 */

const EMAIL = /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g;

export function redact(text: string): string {
  return text.replace(EMAIL, "[email]");
}

// eslint-disable-next-line @typescript-eslint/no-explicit-any
type LooseEvent = Record<string, any>;

/** beforeSend / beforeSendTransaction: strips everything that could identify a person. */
export function scrubEvent<T>(input: T): T {
  const event = input as LooseEvent;
  delete event.user;
  delete event.request;
  delete event.breadcrumbs;
  delete event.extra;
  if (event.contexts) {
    delete event.contexts.response;
    delete event.contexts.state;
  }
  if (typeof event.message === "string") event.message = redact(event.message);
  if (typeof event.logentry?.message === "string") {
    event.logentry.message = redact(event.logentry.message);
  }
  for (const ex of event.exception?.values ?? []) {
    if (typeof ex.value === "string") ex.value = redact(ex.value);
  }
  return input;
}

/** The DSN, or undefined when Sentry should stay off. */
export function sentryDsn(): string | undefined {
  const dsn = process.env.NEXT_PUBLIC_SENTRY_DSN || process.env.SENTRY_DSN;
  return dsn && dsn.trim() !== "" ? dsn.trim() : undefined;
}

/** Options for Sentry.init, the same in all three runtimes. */
export function sentryOptions() {
  const dsn = sentryDsn();
  return {
    dsn,
    enabled: Boolean(dsn),
    environment: process.env.NEXT_PUBLIC_VERCEL_ENV || process.env.VERCEL_ENV || "development",
    // One request in ten is enough to see slow pages; every request would use up the quota.
    tracesSampleRate: 0.1,
    sendDefaultPii: false,
    dataCollection: {
      userInfo: false,
      httpBodies: [],
    },
    beforeSend: scrubEvent,
    beforeSendTransaction: scrubEvent,
  };
}
