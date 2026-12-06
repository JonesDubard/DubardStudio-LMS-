// Background-jobs worker (NF-11b, US-032b). Called by pg_cron, never by a browser.
// Deploy with --no-verify-jwt: the caller is pg_cron, which sends our own token
// (Authorization: Bearer ...), not a user's login token. Settings: _shared/jobs/serve.ts.
import { serveJobsWorker } from "../_shared/jobs/serve.ts";

Deno.serve(serveJobsWorker());
