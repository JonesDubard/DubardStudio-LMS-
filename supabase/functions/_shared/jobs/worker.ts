import { type ClaimedItem, type Db, type KindHandler, rpc } from "./types.ts";

export const BATCHES_PER_CALL = 5;
export const TIME_BUDGET_MS = 100_000;
export const HIDE_SECONDS = 180;
export const ITEM_LEASE_SECONDS = 120;
export const GIVE_UP_AFTER_READS = 5;

interface Batch {
    msg_id: number;
    read_ct: number;
    message: { job_id: string; from: number; to: number };
}

interface ClaimRow {
    go: boolean;
    busy: boolean;
    tenant_id: string;
    kind: string;
    details: Record<string, unknown>;
    payload: Record<string, unknown>;
    attempts: number;
}

export interface WorkerDeps {
    db: Db;
    handlers: Record<string, KindHandler>;
    authToken: string | undefined;
    log?: (msg: string) => void;
    now?: () => number;
}

export interface RunSummary {
    batches: number;
    items: number;
    gaveUp: number;
}

export function sameToken(a: string, b: string): boolean {
    const x = new TextEncoder().encode(a);
    const y = new TextEncoder().encode(b);
    let diff = x.length ^ y.length;
    for (let i = 0; i < Math.max(x.length, y.length); i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
    return diff === 0;
}

export function isAuthorized(req: Request, expected: string | undefined): boolean {
    if (!expected || expected.length < 16) return false;
    const header = req.headers.get("authorization") ?? "";
    const m = /^Bearer (.+)$/.exec(header);
    return !!m && sameToken(m[1], expected);
}

export async function runBatches(deps: WorkerDeps): Promise<RunSummary> {
    const log = deps.log ?? console.log;
    const now = deps.now ?? Date.now;
    const started = now();
    const timeUp = () => now() - started > TIME_BUDGET_MS;
    const summary: RunSummary = { batches: 0, items: 0, gaveUp: 0 };

    for (let n = 0; n < BATCHES_PER_CALL && !timeUp(); n++) {
        const batches = await rpc<Batch[]>(deps.db, "read_job_batches", { p_count: 1, p_hide_seconds: HIDE_SECONDS });
        if (!batches || batches.length === 0) break;
        const { msg_id, read_ct, message } = batches[0];
        const { job_id, from, to } = message;
        summary.batches++;

        if (read_ct > GIVE_UP_AFTER_READS) {
            const [g] = await rpc<{ failed: number; held: number }[]>(deps.db, "give_up_job_batch", {
                p_job_id: job_id, p_from: from, p_to: to,
                p_reason: `batch came back ${read_ct} times, gave up`,
            });
            summary.gaveUp += g?.failed ?? 0;
            if ((g?.held ?? 0) > 0) {
                log(`Job ${job_id} items ${from}-${to}: gave up ${g.failed}, ${g.held} held by another worker, batch kept`);
                continue;
            }
            await rpc<boolean>(deps.db, "delete_job_batch", { p_msg_id: msg_id });
            log(`Job ${job_id} items ${from}-${to}: gave up after ${read_ct} tries (${g?.failed ?? 0} failed)`);
            continue;
        }

        let busy = false;
        let stoppedEarly = false;
        for (let itemNo = from; itemNo <= to; itemNo++) {
            if (timeUp()) {
                stoppedEarly = true;
                break;
            }
            const rows = await rpc<ClaimRow[]>(deps.db, "claim_job_item", {
                p_job_id: job_id, p_item_no: itemNo, p_lease_seconds: ITEM_LEASE_SECONDS,
            });
            const c = rows[0];
            if (c?.busy) busy = true;
            if (!c?.go) continue;

            const handler = deps.handlers[c.kind];
            const item: ClaimedItem = {
                jobId: job_id, itemNo, tenantId: c.tenant_id, kind: c.kind,
                details: c.details ?? {}, payload: c.payload ?? {}, attempts: c.attempts,
            };

            const outcome = handler
                ? await handler(deps.db, item)
                : { status: "failed" as const, error: `no worker for job kind ${c.kind}`, result: null };

            await rpc<boolean>(deps.db, "finish_job_item", {
                p_job_id: job_id, p_item_no: itemNo, p_status: outcome.status,
                p_error: outcome.error ?? null, p_result: outcome.result ?? null,
            });
            summary.items++;
        }

        if (stoppedEarly) {
            await rpc<null>(deps.db, "release_job_batch", { p_msg_id: msg_id });
            log(`Job ${job_id} items ${from}-${to}: time is up, the rest goes back on the queue`);
            break;
        }
        if (busy) {
            log(`Job ${job_id} items ${from}-${to}: some items were held by another worker, batch kept`);
            continue;
        }
        await rpc<boolean>(deps.db, "delete_job_batch", { p_msg_id: msg_id });
        log(`Job ${job_id} items ${from}-${to} done (try ${read_ct})`);
    }
    return summary;
}

export function jobsWorker(makeDeps: () => WorkerDeps) {
    return async (req: Request): Promise<Response> => {
        if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });
        const deps = makeDeps();
        if (!isAuthorized(req, deps.authToken)) return new Response("Unauthorized", { status: 401 });
        try {
            const summary = await runBatches(deps);
            return Response.json(summary);
        } catch (e) {
            console.error("jobs-worker crashed:", e instanceof Error ? e.message : e);
            return new Response("Worker error, the batch will be retried", { status: 500 });
        }
    };
}
