/** US-020a.3: the addresses of a school's stored logo and its header and favicon versions.
 *
 * The logo is stored once, in the public "branding" bucket. The three versions are
 * Supabase image transformations of that one file, so nothing else is stored.
 * Every address contains {school id}/logos/ after the bucket name, which is exactly what
 * the database checks in migration 0022 (a school can only save addresses in its own folder).
 *
 * This is the only place that builds a public address, on purpose: logos are shown on the
 * login page before sign-in, so they are the one public thing. Everything else uses
 * short-lived signed links (see storage.ts).
 */

export const BRANDING_BUCKET = "branding";

export interface Transform {
  width?: number;
  height?: number;
  resize: "contain" | "cover";
}

/**
 * The transform settings (saved on the school's record as logo_transforms).
 *   header     at most 128 px high, the width follows the logo's shape (contain)
 *   favicons   exactly 32x32 and 180x180; a logo that is not square is cropped to the middle (cover)
 */
export const LOGO_TRANSFORMS = {
  header: { height: 128, resize: "contain" },
  favicon_32: { width: 32, height: 32, resize: "cover" },
  favicon_180: { width: 180, height: 180, resize: "cover" },
} as const satisfies Record<string, Transform>;

export interface LogoAddresses {
  logo_url: string;
  header_logo_url: string;
  favicon_url: string;
  favicon_180_url: string;
}

function encodePath(path: string): string {
  return path.split("/").map(encodeURIComponent).join("/");
}

function query(t: Transform): string {
  const parts: string[] = [];
  if (t.width) parts.push(`width=${t.width}`);
  if (t.height) parts.push(`height=${t.height}`);
  parts.push(`resize=${t.resize}`);
  return parts.join("&");
}

/**
 * @param baseUrl      the address browsers use for this Supabase project, e.g.
 *                     http://127.0.0.1:54321 locally. Not the address the function itself sees
 *                     (locally that is http://kong:8000, which a browser cannot open).
 * @param storagePath  {school id}/logos/{file id}/{file name}, as saved by uploadFile()
 */
export function logoAddresses(baseUrl: string, storagePath: string): LogoAddresses {
  const base = baseUrl.trim().replace(/\/+$/, "");
  if (!/^https?:\/\/[^/\s]+/.test(base)) {
    throw new Error("PUBLIC_SUPABASE_URL (or SUPABASE_URL) must be an http(s) address.");
  }
  const path = encodePath(storagePath);
  const stored = `${base}/storage/v1/object/public/${BRANDING_BUCKET}/${path}`;
  const render = (t: Transform) =>
    `${base}/storage/v1/render/image/public/${BRANDING_BUCKET}/${path}?${query(t)}`;
  return {
    logo_url: stored,
    header_logo_url: render(LOGO_TRANSFORMS.header),
    favicon_url: render(LOGO_TRANSFORMS.favicon_32),
    favicon_180_url: render(LOGO_TRANSFORMS.favicon_180),
  };
}