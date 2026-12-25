import type { Metadata } from "next";
import Link from "next/link";
import { DataTable } from "@/components/shared/DataTable";
import {
  actorLabel,
  listAuditEntries,
  parseAuditFilters,
  schoolLabel,
} from "@/lib/platform/audit";
import { listSchools } from "@/lib/platform/schools";
import {
  buttonSecondary,
  fieldControl,
  fieldLabel,
  surfaceCard,
} from "@/lib/ui/styles";

export const metadata: Metadata = {
  title: "Platform Admin — Audit Log",
};

function formatWhen(value: string): string {
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return value;
  return new Intl.DateTimeFormat("en-GB", {
    day: "numeric",
    month: "short",
    year: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  }).format(date);
}

function queryHref(params: Record<string, string | undefined>): string {
  const search = new URLSearchParams();
  for (const [key, value] of Object.entries(params)) {
    if (value) search.set(key, value);
  }
  const text = search.toString();
  return text ? `/platform/audit?${text}` : "/platform/audit";
}

export default async function AuditLogPage({
  searchParams,
}: {
  searchParams: Promise<{
    from?: string;
    to?: string;
    tenant?: string;
    action?: string;
    cursor?: string;
  }>;
}) {
  const params = await searchParams;
  const filters = parseAuditFilters(params);
  const [{ entries, nextCursor }, schools] = await Promise.all([
    listAuditEntries(filters),
    listSchools(),
  ]);

  const filterParams = {
    from: params.from,
    to: params.to,
    tenant: params.tenant,
    action: params.action,
  };

  return (
    <main className="min-w-0 flex-1">
      <div className="mx-auto max-w-[1440px] p-4 lg:p-8">
        <header className="mb-8">
          <p className="text-xs font-medium text-ink-muted">Platform Admin</p>
          <h1 className="mt-1 break-words text-xl font-semibold tracking-tight md:text-2xl">
            Audit Log
          </h1>
          <p className="mt-2 text-sm text-ink-secondary">
            Cross-tenant administrative actions, newest first.
          </p>
        </header>

        <form
          className={`mb-5 grid grid-cols-1 items-end gap-4 p-4 md:grid-cols-2 xl:grid-cols-5 ${surfaceCard}`}
          action="/platform/audit"
        >
          <div>
            <label htmlFor="from" className={fieldLabel}>
              From
            </label>
            <input
              id="from"
              name="from"
              type="date"
              defaultValue={params.from ?? ""}
              className={fieldControl}
            />
          </div>
          <div>
            <label htmlFor="to" className={fieldLabel}>
              To
            </label>
            <input
              id="to"
              name="to"
              type="date"
              defaultValue={params.to ?? ""}
              className={fieldControl}
            />
          </div>
          <div>
            <label htmlFor="tenant" className={fieldLabel}>
              School
            </label>
            <select
              id="tenant"
              name="tenant"
              defaultValue={params.tenant ?? ""}
              className={fieldControl}
            >
              <option value="">All schools</option>
              {schools.map((school) => (
                <option key={school.id} value={school.id}>
                  {school.name}
                </option>
              ))}
            </select>
          </div>
          <div>
            <label htmlFor="action" className={fieldLabel}>
              Action
            </label>
            <input
              id="action"
              name="action"
              type="text"
              placeholder="tenant.create"
              defaultValue={params.action ?? ""}
              className={fieldControl}
            />
          </div>
          <button type="submit" className={buttonSecondary}>
            Apply
          </button>
        </form>

        {entries.length === 0 ? (
          <p className={`${surfaceCard} px-4 py-6 text-sm text-ink-secondary`}>
            No audit entries match these filters.
          </p>
        ) : (
          <>
            <ul className="grid gap-3 md:hidden">
              {entries.map((entry) => (
                <li key={entry.id} className={`${surfaceCard} space-y-2 p-4`}>
                  <p className="text-xs text-ink-muted">{formatWhen(entry.created_at)}</p>
                  <p className="font-semibold tracking-tight text-ink">{entry.action}</p>
                  <p className="text-sm text-ink-secondary">{actorLabel(entry)}</p>
                  <p className="text-sm text-ink-secondary">{schoolLabel(entry)}</p>
                  <Link href={`/platform/audit/${entry.id}`} className={buttonSecondary}>
                    Details
                  </Link>
                </li>
              ))}
            </ul>
            <div className="hidden md:block">
              <DataTable
                columns={[
                  { key: "when", header: "When" },
                  { key: "action", header: "Action" },
                  { key: "actor", header: "Actor" },
                  { key: "school", header: "School" },
                  { key: "result", header: "Result" },
                  { key: "details", header: "Details" },
                ]}
                rows={entries.map((entry) => ({
                  id: entry.id,
                  cells: [
                    formatWhen(entry.created_at),
                    <span key="action" className="font-medium">
                      {entry.action}
                    </span>,
                    actorLabel(entry),
                    schoolLabel(entry),
                    entry.result,
                    <Link
                      key="details"
                      href={`/platform/audit/${entry.id}`}
                      className={buttonSecondary}
                    >
                      Open
                    </Link>,
                  ],
                }))}
              />
            </div>
          </>
        )}

        {nextCursor ? (
          <div className="mt-5">
            <Link
              href={queryHref({ ...filterParams, cursor: nextCursor })}
              className={buttonSecondary}
            >
              Next page
            </Link>
          </div>
        ) : null}
      </div>
    </main>
  );
}
