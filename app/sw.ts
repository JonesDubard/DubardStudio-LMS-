import { CacheFirst, NetworkOnly, RangeRequestsPlugin, Serwist } from "serwist";

type OfflinePrecacheEntry =
  | string
  | { url: string; revision?: string; integrity?: string };

// @ts-expect-error Serwist injects this manifest into the worker at build time.
const buildAssets = self.__SW_MANIFEST as OfflinePrecacheEntry[];
const assetManifest = buildAssets
  .map((entry) =>
    typeof entry === "string"
      ? entry
      : `${entry.url}:${entry.revision ?? ""}`,
  )
  .join("|");
let offlineShellRevision = 0;
for (let index = 0; index < assetManifest.length; index += 1) {
  offlineShellRevision = Math.imul(31, offlineShellRevision) + assetManifest.charCodeAt(index);
}
const shellRevision = (offlineShellRevision >>> 0).toString(36);

const studentOfflineFallback = {
  handlerDidError: async () =>
    Response.redirect(new URL("/offline", self.location.origin).href, 302),
};

const parentOfflineFallback = {
  handlerDidError: async () =>
    Response.redirect(new URL("/parent/offline", self.location.origin).href, 302),
};

function matchesPrefix(pathname: string, prefixes: string[]): boolean {
  return prefixes.some(
    (prefix) => pathname === prefix || pathname.startsWith(`${prefix}/`),
  );
}

const serwist = new Serwist({
  precacheEntries: [
    ...buildAssets,
    // These routes contain no user data and render lesson contents from Dexie.
    { url: "/offline", revision: shellRevision },
    { url: "/parent/offline", revision: `${shellRevision}-p` },
  ],
  skipWaiting: true,
  clientsClaim: true,
  navigationPreload: false,
  runtimeCaching: [
    {
      matcher: ({ request, sameOrigin, url }) =>
        sameOrigin &&
        request.mode === "navigate" &&
        url.pathname !== "/offline" &&
        !url.pathname.startsWith("/api/") &&
        !url.pathname.startsWith("/__offline-pdf/") &&
        !url.pathname.startsWith("/__offline-file/") &&
        matchesPrefix(url.pathname, [
          "/feed",
          "/classes",
          "/library",
          "/grades",
          "/assignments",
          "/lessons",
        ]),
      handler: new NetworkOnly({ plugins: [studentOfflineFallback] }),
    },
    {
      matcher: ({ request, sameOrigin, url }) =>
        sameOrigin &&
        request.mode === "navigate" &&
        url.pathname !== "/parent/offline" &&
        !url.pathname.startsWith("/api/") &&
        !url.pathname.startsWith("/__offline-pdf/") &&
        !url.pathname.startsWith("/__offline-file/") &&
        matchesPrefix(url.pathname, [
          "/parent/home",
          "/parent/assignments",
          "/parent/library",
          "/parent/grades",
          "/parent/lessons",
        ]),
      handler: new NetworkOnly({ plugins: [parentOfflineFallback] }),
    },
    {
      matcher: ({ sameOrigin, url }) =>
        sameOrigin &&
        (url.pathname.startsWith("/__offline-pdf/") ||
          url.pathname.startsWith("/__offline-file/")),
      handler: new CacheFirst({
        cacheName: "pdf-cache",
        plugins: [new RangeRequestsPlugin()],
      }),
    },
  ],
});

serwist.addEventListeners();
