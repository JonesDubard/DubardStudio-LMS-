// Sentry in the browser. The settings, and the privacy rules, live in lib/monitoring/sentry.ts.
// Off unless NEXT_PUBLIC_SENTRY_DSN is set at build time (next.config.js copies SENTRY_DSN into it).

import * as Sentry from "@sentry/nextjs";
import { sentryOptions } from "./lib/monitoring/sentry";

Sentry.init(sentryOptions());

export const onRouterTransitionStart = Sentry.captureRouterTransitionStart;
