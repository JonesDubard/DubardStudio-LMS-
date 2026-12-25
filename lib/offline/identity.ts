export type OfflineAllowedRole = "student" | "parent";

const LAST_STUDENT_ID = "terralearn:lastStudentId";
const LAST_TENANT_ID = "terralearn:lastTenantId";
const LAST_PARENT_ID = "terralearn:lastParentId";
const LAST_PARENT_TENANT_ID = "terralearn:lastParentTenantId";
const LEGACY_STORAGE_KEY = "terralearn.offline.identity";

export type OfflineIdentity = {
  tenantId: string;
  userId: string;
  role: OfflineAllowedRole;
};

function storage(): Storage | null {
  if (typeof window === "undefined") return null;
  return window.localStorage;
}

export function rememberOfflineIdentity(identity: OfflineIdentity): void {
  const local = storage();
  if (!local) return;
  if (identity.role === "student") {
    local.setItem(LAST_STUDENT_ID, identity.userId);
    local.setItem(LAST_TENANT_ID, identity.tenantId);
  } else {
    local.setItem(LAST_PARENT_ID, identity.userId);
    local.setItem(LAST_PARENT_TENANT_ID, identity.tenantId);
  }
  local.setItem(LEGACY_STORAGE_KEY, JSON.stringify(identity));
}

function readLegacyIdentity(
  allowedRole: OfflineAllowedRole,
): OfflineIdentity | null {
  const local = storage();
  if (!local) return null;
  try {
    const raw = local.getItem(LEGACY_STORAGE_KEY);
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

export function readOfflineIdentity(
  allowedRole: OfflineAllowedRole,
): OfflineIdentity | null {
  const local = storage();
  if (!local) return null;
  const userId =
    allowedRole === "student"
      ? local.getItem(LAST_STUDENT_ID)
      : local.getItem(LAST_PARENT_ID);
  const tenantId =
    allowedRole === "student"
      ? local.getItem(LAST_TENANT_ID)
      : local.getItem(LAST_PARENT_TENANT_ID);
  if (userId && tenantId) {
    return { tenantId, userId, role: allowedRole };
  }
  return readLegacyIdentity(allowedRole);
}
