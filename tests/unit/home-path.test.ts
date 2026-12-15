import { describe, expect, it } from "vitest";
import {
  homePathForRoles,
  homePathFromAccessToken,
  settingsPathForRoles,
  settingsPathFromAccessToken,
  tenantRootRedirectPath,
} from "../../lib/auth/home-path";

function token(payload: Record<string, unknown>): string {
  const segment = Buffer.from(JSON.stringify(payload)).toString("base64url");
  return `header.${segment}.signature`;
}

describe("homePathForRoles", () => {
  it("sends a school admin to the admin dashboard", () => {
    expect(homePathForRoles(["school_admin"])).toBe("/admin/dashboard");
  });

  it("sends a teacher to teacher home, a student to the feed, and a parent to parent home", () => {
    expect(homePathForRoles(["teacher"])).toBe("/teacher/home");
    expect(homePathForRoles(["student"])).toBe("/feed");
    expect(homePathForRoles(["parent"])).toBe("/parent/home");
  });

  it("prefers the platform console when that role is present", () => {
    expect(homePathForRoles(["school_admin", "platform_admin"])).toBe("/platform/dashboard");
  });

  it("reads the destination from an access token", () => {
    expect(homePathFromAccessToken(token({ app_roles: ["school_admin"] }))).toBe(
      "/admin/dashboard",
    );
    expect(homePathFromAccessToken(undefined)).toBe("/feed");
  });
});

describe("settingsPathForRoles", () => {
  it("routes each school role to settings under its layout", () => {
    expect(settingsPathForRoles(["school_admin"])).toBe("/admin/settings");
    expect(settingsPathForRoles(["teacher"])).toBe("/teacher/settings");
    expect(settingsPathForRoles(["student"])).toBe("/settings");
    expect(settingsPathForRoles(["parent"])).toBe("/parent/settings");
  });

  it("prefers the platform console when that role is present", () => {
    expect(settingsPathForRoles(["school_admin", "platform_admin"])).toBe(
      "/platform/dashboard",
    );
  });

  it("reads the destination from an access token", () => {
    expect(settingsPathFromAccessToken(token({ app_roles: ["teacher"] }))).toBe(
      "/teacher/settings",
    );
    expect(settingsPathFromAccessToken(undefined)).toBe("/settings");
  });
});

describe("tenantRootRedirectPath", () => {
  it("sends unauthenticated tenant visitors to login", () => {
    expect(tenantRootRedirectPath("pilot1", false, [])).toBe("/login");
  });

  it("sends authenticated tenant visitors to their role home", () => {
    expect(tenantRootRedirectPath("pilot1", true, ["teacher"])).toBe(
      "/teacher/home",
    );
  });

  it("does not redirect the root domain", () => {
    expect(tenantRootRedirectPath(null, false, [])).toBeNull();
  });
});
