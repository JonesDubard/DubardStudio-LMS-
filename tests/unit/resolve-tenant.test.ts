import { afterEach, describe, expect, it } from "vitest";
import { resolveTenantSubdomain } from "../../lib/tenant/resolve";

describe("resolveTenantSubdomain", () => {
  const saved = { ...process.env };

  afterEach(() => {
    process.env = { ...saved };
  });

  it("returns null for the configured root domain", () => {
    process.env.NEXT_PUBLIC_ROOT_DOMAIN = "ourlms.com";
    expect(resolveTenantSubdomain("ourlms.com")).toBeNull();
    expect(resolveTenantSubdomain("ourlms.com:3000")).toBeNull();
  });

  it("treats www as the root site", () => {
    process.env.NEXT_PUBLIC_ROOT_DOMAIN = "ourlms.com";
    expect(resolveTenantSubdomain("www.ourlms.com")).toBeNull();
    expect(resolveTenantSubdomain("www.localhost")).toBeNull();
  });

  it("returns the single label in front of the root domain", () => {
    process.env.NEXT_PUBLIC_ROOT_DOMAIN = "ourlms.com";
    expect(resolveTenantSubdomain("pilotschool.ourlms.com")).toBe("pilotschool");
    expect(resolveTenantSubdomain("PILOTSCHOOL.ourlms.com")).toBe("pilotschool");
  });

  it("on a Vercel preview, strips a staging- prefix before returning the tenant slug", () => {
    process.env.NEXT_PUBLIC_ROOT_DOMAIN = "ourlms.com";
    process.env.VERCEL_ENV = "preview";
    expect(resolveTenantSubdomain("staging-pilot1.ourlms.com")).toBe("pilot1");
    expect(resolveTenantSubdomain("staging-pilot1.localhost")).toBe("pilot1");
    expect(resolveTenantSubdomain("STAGING-PILOT1.ourlms.com")).toBe("pilot1");
    expect(resolveTenantSubdomain("staging-.ourlms.com")).toBeNull();
  });

  it("on the live site, keeps a subdomain that starts with staging-", () => {
    process.env.NEXT_PUBLIC_ROOT_DOMAIN = "ourlms.com";
    process.env.VERCEL_ENV = "production";
    expect(resolveTenantSubdomain("staging-academy.ourlms.com")).toBe("staging-academy");
    delete process.env.VERCEL_ENV;
    delete process.env.NEXT_PUBLIC_VERCEL_ENV;
    expect(resolveTenantSubdomain("staging-academy.ourlms.com")).toBe("staging-academy");
  });

  it("strips staging- on localhost, for local work", () => {
    process.env.NEXT_PUBLIC_ROOT_DOMAIN = "ourlms.com";
    delete process.env.VERCEL_ENV;
    expect(resolveTenantSubdomain("staging-pilot1.localhost")).toBe("pilot1");
  });

  it("resolves a localhost subdomain for local development", () => {
    process.env.NEXT_PUBLIC_ROOT_DOMAIN = "ourlms.com";
    expect(resolveTenantSubdomain("localhost")).toBeNull();
    expect(resolveTenantSubdomain("pilotschool.localhost")).toBe("pilotschool");
    expect(resolveTenantSubdomain("pilotschool.localhost:3000")).toBe(
      "pilotschool",
    );
  });

  it("returns null when the host is not a single-label subdomain", () => {
    process.env.NEXT_PUBLIC_ROOT_DOMAIN = "ourlms.com";
    expect(resolveTenantSubdomain("a.b.ourlms.com")).toBeNull();
    expect(resolveTenantSubdomain("example.com")).toBeNull();
    expect(resolveTenantSubdomain("")).toBeNull();
  });
});
