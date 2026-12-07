import { afterEach, describe, expect, it } from "vitest";
import { redact, scrubEvent, sentryDsn, sentryOptions } from "../../lib/monitoring/sentry";

describe("Sentry privacy rules (website)", () => {
  it("removes user, request, breadcrumbs and extra data", () => {
    const event = scrubEvent({
      user: { id: "u1", email: "pupil@school.test" },
      request: { url: "https://pilot1.example/invite/secret-token", data: { password: "x" } },
      breadcrumbs: [{ message: "clicked" }],
      extra: { name: "Ama" },
      contexts: { response: { status_code: 500 }, os: { name: "Linux" } },
      exception: { values: [{ value: "No profile for pupil@school.test" }] },
      message: "Failed for teacher@school.test",
    });
    expect(event).not.toHaveProperty("user");
    expect(event).not.toHaveProperty("request");
    expect(event).not.toHaveProperty("breadcrumbs");
    expect(event).not.toHaveProperty("extra");
    expect(event.contexts).not.toHaveProperty("response");
    expect(event.contexts.os).toEqual({ name: "Linux" });
    expect(event.exception.values[0].value).toBe("No profile for [email]");
    expect(event.message).toBe("Failed for [email]");
  });

  it("blanks email addresses in text", () => {
    expect(redact("a.b+c@d.co and x@y.org")).toBe("[email] and [email]");
  });

  describe("DSN", () => {
    const saved = { ...process.env };
    afterEach(() => {
      process.env = { ...saved };
    });

    it("is off without a DSN", () => {
      delete process.env.NEXT_PUBLIC_SENTRY_DSN;
      delete process.env.SENTRY_DSN;
      expect(sentryDsn()).toBeUndefined();
      expect(sentryOptions().enabled).toBe(false);
    });

    it("uses SENTRY_DSN, samples one request in ten, and never sends personal data", () => {
      delete process.env.NEXT_PUBLIC_SENTRY_DSN;
      process.env.SENTRY_DSN = "https://key@o1.ingest.sentry.io/1";
      const o = sentryOptions();
      expect(o.enabled).toBe(true);
      expect(o.dsn).toBe("https://key@o1.ingest.sentry.io/1");
      expect(o.tracesSampleRate).toBe(0.1);
      expect(o.sendDefaultPii).toBe(false);
      expect(o.dataCollection).toEqual({ userInfo: false, httpBodies: [] });
    });
  });
});
