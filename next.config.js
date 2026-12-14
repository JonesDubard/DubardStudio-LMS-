const path = require("path");

/** @type {import('next').NextConfig} */
const nextConfig = {
  // A package-lock.json exists in the parent folder. Pin tracing to this app.
  outputFileTracingRoot: path.join(__dirname),
  // Server actions carry uploads: profile photos (2 MB) and lesson files (10 MB).
  // The default limit is 1 MB. Each action still checks its own size limit.
  experimental: {
    serverActions: { bodySizeLimit: "11mb" },
  },
  // Lets http://pilotschool.localhost:3000 reach the dev server.
  allowedDevOrigins: ["*.localhost"],
  // Sentry in the browser reads NEXT_PUBLIC_SENTRY_DSN. Vercel has SENTRY_DSN, so copy it over.
  env: {
    NEXT_PUBLIC_SENTRY_DSN: process.env.NEXT_PUBLIC_SENTRY_DSN || process.env.SENTRY_DSN || "",
  },
  images: {
    remotePatterns: [
      {
        protocol: "https",
        hostname: "*.supabase.co",
        pathname: "/storage/v1/object/**",
      },
    ],
  },
};

module.exports = async () => {
  const imported = await import("@serwist/next");
  const withSerwistInit = imported.default;
  const withSerwist = withSerwistInit({
    swSrc: "app/sw.ts",
    swDest: "public/sw.js",
    // The dev server should not register a worker while the page is still a stub.
    disable: process.env.NODE_ENV === "development",
  });

  return withSerwist(nextConfig);
};

// Injected content via Sentry wizard below

const { withSentryConfig } = require("@sentry/nextjs/config");

module.exports = withSentryConfig(module.exports, {
  // For all available options, see:
  // https://docs.sentry.io/platforms/javascript/guides/nextjs/sourcemaps/uploading/bundler-plugin-options/

  org: "terranlearn",
  project: "javascript-nextjs",

  // Only print logs for uploading source maps in CI
  silent: !process.env.CI,

  // For all available options, see:
  // https://docs.sentry.io/platforms/javascript/guides/nextjs/manual-setup/

  // Upload a larger set of source maps for prettier stack traces (increases build time)
  widenClientFileUpload: true,

  // Uncomment to route browser requests to Sentry through a Next.js rewrite to circumvent ad-blockers.
  // This can increase your server load as well as your hosting bill.
  // Note: Check that the configured route will not match with your Next.js middleware, otherwise reporting of client-
  // side errors will fail.
  // tunnelRoute: "/monitoring",

  webpack: {
    // Enables automatic instrumentation of Vercel Cron Monitors. (Does not yet work with App Router route handlers.)
    // See the following for more information:
    // https://docs.sentry.io/product/crons/
    // https://vercel.com/docs/cron-jobs
    automaticVercelMonitors: true,

    // Tree-shaking options for reducing bundle size
    treeshake: {
      // Automatically tree-shake Sentry logger statements to reduce bundle size
      removeDebugLogging: true,
    },
  },
});
