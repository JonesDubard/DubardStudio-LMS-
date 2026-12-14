import { describe, expect, it } from "vitest";
import {
  formatClaimCode,
  generateClaimCode,
  hashClaimCode,
  normalizeClaimCode,
} from "../../lib/auth/claim-code";
import {
  assertNotSyntheticEmail,
  isSyntheticEmail,
  looksLikeEmail,
  syntheticEmail,
} from "../../lib/auth/synthetic-email";
import { readAccessTokenClaims } from "../../lib/auth/claims";
import { allowsWhileMustChangePassword } from "../../lib/auth/must-change-password";
import { isPublicPath } from "../../lib/auth/public-paths";

describe("claim codes", () => {
  it("generates XXXX-XXXX-XXXX codes", () => {
    expect(generateClaimCode()).toMatch(/^[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}$/);
  });

  it("hashes the normalized form consistently", () => {
    const a = hashClaimCode("abcd-efgh-ijkl");
    const b = hashClaimCode("ABCD EFGH IJKL");
    expect(a).toBe(b);
    expect(a).toHaveLength(64);
  });

  it("formats normalized codes", () => {
    expect(formatClaimCode(normalizeClaimCode("ab-cd-ef-gh-ij-kl"))).toBe(
      "ABCD-EFGH-IJKL",
    );
  });
});

describe("synthetic email", () => {
  it("builds and detects the reserved domain", () => {
    const email = syntheticEmail("care-t-12");
    expect(email).toBe("care-t-12@no-email.terralearn.internal");
    expect(isSyntheticEmail(email)).toBe(true);
    expect(assertNotSyntheticEmail(email)).toBe("That email domain is reserved.");
    expect(assertNotSyntheticEmail("a@school.org")).toBeNull();
  });

  it("detects email vs login id", () => {
    expect(looksLikeEmail("a@b.co")).toBe(true);
    expect(looksLikeEmail("care-t-12")).toBe(false);
  });
});

describe("must_change_password JWT claim path", () => {
  function tokenWith(claims: Record<string, unknown>): string {
    const header = Buffer.from(JSON.stringify({ alg: "none" })).toString("base64url");
    const body = Buffer.from(JSON.stringify(claims)).toString("base64url");
    return `${header}.${body}.sig`;
  }

  it("reads must_change_password from the access token", () => {
    const claims = readAccessTokenClaims(
      tokenWith({
        app_roles: ["teacher"],
        tenant_id: "11111111-1111-1111-1111-111111111111",
        must_change_password: true,
      }),
    );
    expect(claims.mustChangePassword).toBe(true);
    expect(claims.app_roles).toEqual(["teacher"]);
  });

  it("defaults must_change_password to false", () => {
    const claims = readAccessTokenClaims(
      tokenWith({
        app_roles: ["student"],
        tenant_id: "11111111-1111-1111-1111-111111111111",
      }),
    );
    expect(claims.mustChangePassword).toBe(false);
  });

  it("middleware allowlist sends other routes to /set-password when the claim is set", () => {
    const mustChange = readAccessTokenClaims(
      tokenWith({ must_change_password: true }),
    ).mustChangePassword;
    expect(mustChange).toBe(true);
    expect(allowsWhileMustChangePassword("/set-password")).toBe(true);
    expect(allowsWhileMustChangePassword("/claim")).toBe(true);
    expect(allowsWhileMustChangePassword("/login")).toBe(true);
    expect(allowsWhileMustChangePassword("/reset")).toBe(true);
    expect(allowsWhileMustChangePassword("/feed")).toBe(false);
    expect(allowsWhileMustChangePassword("/teacher/home")).toBe(false);
    expect(allowsWhileMustChangePassword("/admin/dashboard")).toBe(false);
  });
});

describe("public paths for claim flow", () => {
  it("allows /claim, /pending and /set-password without a session", () => {
    expect(isPublicPath("/claim")).toBe(true);
    expect(isPublicPath("/claim/")).toBe(true);
    expect(isPublicPath("/pending")).toBe(true);
    expect(isPublicPath("/set-password")).toBe(true);
  });
});
