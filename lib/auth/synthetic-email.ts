/** Reserved Auth domain for handle-only accounts. Never accept as a user-entered email. */
export const SYNTHETIC_EMAIL_DOMAIN = "no-email.terralearn.internal";

export function syntheticEmail(loginHandle: string): string {
  return `${loginHandle.trim().toLowerCase()}@${SYNTHETIC_EMAIL_DOMAIN}`;
}

export function isSyntheticEmail(email: string | null | undefined): boolean {
  if (!email) return false;
  return email.trim().toLowerCase().endsWith(`@${SYNTHETIC_EMAIL_DOMAIN}`);
}

/** Reject reserved synthetic domain in any user-entered email field. */
export function assertNotSyntheticEmail(email: string): string | null {
  if (isSyntheticEmail(email)) {
    return "That email domain is reserved.";
  }
  return null;
}

export function looksLikeEmail(value: string): boolean {
  return value.includes("@");
}
