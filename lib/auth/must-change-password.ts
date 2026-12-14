import { isPublicPath } from "./public-paths";

/**
 * Paths a signed-in user may visit while must_change_password is set on the JWT.
 * Everything else redirects to /set-password (enforced in middleware).
 */
export function allowsWhileMustChangePassword(pathname: string): boolean {
  const path =
    pathname.length > 1 && pathname.endsWith("/")
      ? pathname.slice(0, -1)
      : pathname;

  if (path === "/set-password" || path.startsWith("/set-password/")) return true;
  if (path === "/claim" || path.startsWith("/claim/")) return true;
  if (path === "/pending" || path.startsWith("/pending/")) return true;
  if (path === "/login") return true;
  if (path === "/reset" || path.startsWith("/reset/")) return true;
  return isPublicPath(pathname);
}
