// Sentry for the server side of the website. The settings, and the privacy rules,
// live in lib/monitoring/sentry.ts. Off unless SENTRY_DSN (or NEXT_PUBLIC_SENTRY_DSN) is set.

import * as Sentry from "@sentry/nextjs";
import { sentryOptions } from "./lib/monitoring/sentry";

Sentry.init(sentryOptions());
