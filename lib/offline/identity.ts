export type OfflineAllowedRole = "student" | "parent";

const STORAGE_KEY = "terralearn.offline.identity";

export type OfflineIdentity = {
  tenantId: string;
  userId: string;
  role: OfflineAllowedRole;
};

export function rememberOfflineIdentity(identity: OfflineIdentity): void {
  if (typeof window === "undefined") return;
  window.localStorage.setItem(STORAGE_KEY, JSON.stringify(identity));
}

export function readOfflineIdentity(
  allowedRole: OfflineAllowedRole,
): OfflineIdentity | null {
  if (typeof window === "undefined") return null;
  try {
    const raw = window.localStorage.getItem(STORAGE_KEY);
    if (!raw) return null;
    const parsed = JSON.parse(raw) as Partial<OfflineIdentity>;
    if (
      typeof parsed.tenantId !== "string" ||
      typeof parsed.userId !== "string" ||
      parsed.role !== allowedRole
    ) {
      return null;
    }
    return {
      tenantId: parsed.tenantId,
      userId: parsed.userId,
      role: parsed.role,
    };
  } catch {
    return null;
  }
}
