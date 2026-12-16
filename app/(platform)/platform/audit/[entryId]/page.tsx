import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { BackLink } from "@/components/shared/BackLink";
import {
  actorLabel,
  getAuditEntry,
  schoolLabel,
} from "@/lib/platform/audit";
import { surfaceCard } from "@/lib/ui/styles";

export const metadata: Metadata = {
  title: "Platform Admin — Audit Entry",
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
    second: "2-digit",
  }).format(date);
}

function Field({ label, value }: { label: string; value: string }) {
  return (
    <div>
      <p className="text-xs font-medium uppercase tracking-wide text-ink-muted">{label}</p>
      <p className="mt-1 break-words text-sm text-ink">{value}</p>
    </div>
  );
}

export default async function AuditEntryPage({
  params,
}: {
  params: Promise<{ entryId: string }>;
}) {
  const { entryId } = await params;
  const entry = await getAuditEntry(entryId);
  if (!entry) notFound();

  return (
    <main className="min-w-0 flex-1">
      <div className="mx-auto max-w-[960px] p-4 lg:p-8">
        <BackLink href="/platform/audit">Back to Audit Log</BackLink>
        <header className="mb-6 mt-4">
          <p className="text-xs font-medium text-ink-muted">Platform Admin</p>
          <h1 className="mt-1 break-words text-xl font-semibold tracking-tight md:text-2xl">
            {entry.action}
          </h1>
          <p className="mt-2 text-sm text-ink-secondary">{formatWhen(entry.created_at)}</p>
        </header>

        <section className={`${surfaceCard} grid gap-5 p-6 sm:grid-cols-2`}>
          <Field label="Actor" value={actorLabel(entry)} />
          <Field label="Actor kind" value={entry.actor_kind} />
          <Field label="School" value={schoolLabel(entry)} />
          <Field label="Result" value={entry.result} />
          <Field label="Resource" value={`${entry.resource_type}${entry.resource_id ? ` · ${entry.resource_id}` : ""}`} />
          <Field label="Reason" value={entry.reason?.trim() || "—"} />
          <Field label="IP address" value={entry.ip_address?.trim() || "—"} />
          <Field label="Entry id" value={entry.id} />
        </section>

        <section className={`${surfaceCard} mt-5 p-6`}>
          <h2 className="font-semibold tracking-tight text-ink">Details</h2>
          <pre className="mt-3 overflow-x-auto whitespace-pre-wrap break-words text-sm text-ink-secondary">
            {JSON.stringify(entry.details ?? {}, null, 2)}
          </pre>
        </section>
      </div>
    </main>
  );
}
