import { describe, expect, it } from "vitest";
import { loginErrorMessage } from "../../lib/auth/login-errors";

describe("loginErrorMessage", () => {
  it("maps school_suspended to a friendly message", () => {
    expect(loginErrorMessage({ message: "school_suspended" })).toContain(
      "suspended",
    );
    expect(loginErrorMessage({ message: "school_suspended" })).not.toBe(
      "school_suspended",
    );
  });

  it("maps school_cancelled to a friendly message", () => {
    expect(loginErrorMessage({ message: "school_cancelled" })).toContain(
      "no longer active",
    );
  });

  it("matches when Auth prefixes the hook message", () => {
    expect(
      loginErrorMessage({
        message: "Error running hook URI: school_suspended",
      }),
    ).toContain("suspended");
  });

  it("leaves unrelated credential errors unchanged", () => {
    expect(loginErrorMessage({ message: "Invalid login credentials" })).toBe(
      "Invalid login credentials",
    );
  });
});
