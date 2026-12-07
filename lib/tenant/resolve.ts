const LOCAL_ROOT = "localhost";

function normalizeHostname(hostname: string): string {
  return hostname.trim().toLowerCase().replace(/:\d+$/, "").replace(/\.$/, "");
}

function labelBeforeRoot(host: string, root: string): string | null | undefined {
  if (!root) return undefined;
  if (host === root || host === `www.${root}`) return null;

  const suffix = `.${root}`;
  if (!host.endsWith(suffix)) return undefined;

  const prefix = host.slice(0, -suffix.length);
  if (!prefix || prefix.includes(".")) return null;
  if (prefix === "www") return null;

  return prefix;
}

/**
 * Vercel preview hosts such as staging-pilot1 point at the real school pilot1.
 * Only on a preview deployment (VERCEL_ENV=preview) or a local *.localhost host: on the live
 * site a school whose subdomain really starts with "staging-" must keep it.
 */
function isPreviewDeployment(): boolean {
  return (process.env.VERCEL_ENV ?? process.env.NEXT_PUBLIC_VERCEL_ENV) === "preview";
}

function stripStagingPrefix(label: string, root: string): string | null {
  if (!label.startsWith("staging-")) return label;
  if (root !== LOCAL_ROOT && !isPreviewDeployment()) return label;
  const stripped = label.slice("staging-".length);
  return stripped.length > 0 ? stripped : null;
}

/**
 * Returns the tenant subdomain for a hostname, or null for the root site.
 * A tenant host is exactly one label in front of NEXT_PUBLIC_ROOT_DOMAIN.
 * `www` is treated as the root site. `localhost` is also a root so local
 * hosts such as pilotschool.localhost resolve during development.
 * On previews and localhost, hosts like `staging-pilot1` map to `pilot1` for DB lookup.
 */
export function resolveTenantSubdomain(hostname: string): string | null {
  const host = normalizeHostname(hostname);
  if (!host) return null;

  const configured = normalizeHostname(process.env.NEXT_PUBLIC_ROOT_DOMAIN ?? "");
  const roots =
    configured && configured !== LOCAL_ROOT
      ? [configured, LOCAL_ROOT]
      : [LOCAL_ROOT];

  for (const root of roots) {
    const label = labelBeforeRoot(host, root);
    if (label !== undefined) {
      return label === null ? null : stripStagingPrefix(label, root);
    }
  }

  return null;
}
