import type { AccessTokenClaims } from "./claims";

/**
 * A signed-in session can enter the app when:
 * - the user is a Platform Admin (no tenant_id on the JWT), or
 * - the user has a school tenant and at least one school role.
 */
export function sessionIsActivated(claims: AccessTokenClaims): boolean {
  if (claims.app_roles.includes("platform_admin")) return true;
  return Boolean(claims.tenantId) && claims.app_roles.length > 0;
}
