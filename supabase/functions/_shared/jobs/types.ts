export interface Db {
    // deno-lint-ignore no-explicit-any
    rpc: (fn: string, args?: Record<string, unknown>) => PromiseLike<{ data: any; error: { message: string } | null }>;
    // deno-lint-ignore no-explicit-any
    from: (table: string) => any;
}

export interface ClaimedItem {
    jobId: string;
    itemNo: number;
    tenantId: string;
    kind: string;
    details: Record<string, unknown>;
    payload: Record<string, unknown>;
    attempts: number;
}

export interface ItemOutcome {
    status: "done" | "skipped" | "failed";
    error?: string | null;
    result?: Record<string, unknown> | null;
}

export type KindHandler = (db: Db, item: ClaimedItem) => Promise<ItemOutcome>;

export class DbError extends Error { }

export async function rpc<T>(db: Db, fn: string, args: Record<string, unknown>): Promise<T> {
    const { data, error } = await db.rpc(fn, args);
    if (error) throw new DbError(`${fn}: ${error.message}`);
    return data as T;
}
