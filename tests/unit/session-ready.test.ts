import { describe, expect, it } from "vitest";
import { sessionIsActivated } from "../../lib/auth/session-ready";
import type { AccessTokenClaims } from "../../lib/auth/claims";

function claims(partial: Partial<AccessTokenClaims>): AccessTokenClaims {
  return {
    app_roles: [],
    app_role: null,
    tenantId: null,
    mustChangePassword: false,
    ...partial,
  };
}

describe("sessionIsActivated", () => {
  it("lets a platform admin in without a tenant", () => {
    expect(
      sessionIsActivated(
        claims({ app_roles: ["platform_admin"], app_role: "platform_admin" }),
      ),
    ).toBe(true);
  });

  it("lets a school user in when tenant and roles are present", () => {
    expect(
      sessionIsActivated(
        claims({
          app_roles: ["teacher"],
          app_role: "teacher",
          tenantId: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1",
        }),
      ),
    ).toBe(true);
  });

  it("keeps unclaimed school accounts on the pending path", () => {
    expect(sessionIsActivated(claims({}))).toBe(false);
    expect(
      sessionIsActivated(
        claims({ tenantId: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1" }),
      ),
    ).toBe(false);
    expect(
      sessionIsActivated(claims({ app_roles: ["student"], app_role: "student" })),
    ).toBe(false);
  });
});
