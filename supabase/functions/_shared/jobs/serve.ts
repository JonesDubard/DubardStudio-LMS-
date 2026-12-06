import { serviceClient } from "../client.ts";
import { csvImportHandler } from "./csv-import.ts";
import { mailSender } from "./invite-mail.ts";
import { jobsWorker } from "./worker.ts";

export function acceptUrl(token: string, subdomain: string): string {
    const template = Deno.env.get("INVITE_URL_TEMPLATE") ??
        `${(Deno.env.get("APP_URL") ?? "").replace(/\/$/, "")}/invite/{token}`;
    return template.replace("{subdomain}", encodeURIComponent(subdomain)).replace("{token}", encodeURIComponent(token));
}

export function serveJobsWorker() {
    return jobsWorker(() => ({
        db: serviceClient(),
        authToken: Deno.env.get("BACKGROUND_WORKER_AUTH_TOKEN"),
        handlers: {
            csv_import: csvImportHandler({ sendEmail: mailSender(), acceptUrl }),
        },
    }));
}
