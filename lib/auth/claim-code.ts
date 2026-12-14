import { createHash, randomBytes } from "node:crypto";

const ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"; // no I/O/0/1

/** Human-readable claim code: XXXX-XXXX-XXXX (60 bits). */
export function generateClaimCode(): string {
  const bytes = randomBytes(12);
  let raw = "";
  for (let i = 0; i < 12; i += 1) {
    raw += ALPHABET[bytes[i]! % ALPHABET.length];
  }
  return `${raw.slice(0, 4)}-${raw.slice(4, 8)}-${raw.slice(8, 12)}`;
}

/** Normalize before hashing (must match SQL check_claim / complete_claim). */
export function normalizeClaimCode(code: string): string {
  return code.toUpperCase().replace(/[^A-Z0-9]/g, "");
}

export function hashClaimCode(code: string): string {
  return createHash("sha256").update(normalizeClaimCode(code)).digest("hex");
}

export function formatClaimCode(normalized: string): string {
  const raw = normalizeClaimCode(normalized);
  if (raw.length !== 12) return raw;
  return `${raw.slice(0, 4)}-${raw.slice(4, 8)}-${raw.slice(8, 12)}`;
}
