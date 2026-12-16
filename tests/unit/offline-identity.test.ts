import { afterEach, describe, expect, it } from "vitest";
import {
  readOfflineIdentity,
  rememberOfflineIdentity,
} from "../../lib/offline/identity";

const store = new Map<string, string>();

Object.defineProperty(globalThis, "window", {
  configurable: true,
  value: {
    localStorage: {
      getItem: (key: string) => store.get(key) ?? null,
      setItem: (key: string, value: string) => {
        store.set(key, value);
      },
    },
  },
});

afterEach(() => {
  store.clear();
});

describe("offline identity", () => {
  it("stores the last student identity under the dedicated local keys", () => {
    rememberOfflineIdentity({
      tenantId: "tenant-1",
      userId: "student-1",
      role: "student",
    });
    expect(store.get("terralearn:lastStudentId")).toBe("student-1");
    expect(store.get("terralearn:lastTenantId")).toBe("tenant-1");
    expect(readOfflineIdentity("student")).toEqual({
      tenantId: "tenant-1",
      userId: "student-1",
      role: "student",
    });
  });

  it("does not return a student identity for the parent library", () => {
    rememberOfflineIdentity({
      tenantId: "tenant-1",
      userId: "student-1",
      role: "student",
    });
    expect(readOfflineIdentity("parent")).toBeNull();
  });

  it("returns null on a fresh device", () => {
    expect(readOfflineIdentity("student")).toBeNull();
  });
});
