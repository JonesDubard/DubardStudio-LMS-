import type { Metadata } from "next";
import Link from "next/link";
import { Inbox } from "lucide-react";
import { ChildSwitcher, NoLinkedChildren } from "@/components/parent/ChildSwitcher";
import { AssignmentCards } from "@/components/parent/ParentCards";
import { EmptyState } from "@/components/shared/EmptyState";
import { PageHeader } from "@/components/shared/PageHeader";
import { getParentView } from "@/lib/queries/parent";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = {
  title: "Parent Assignments",
};

export default async function ParentAssignmentsPage({
  searchParams,
}: {
  searchParams: Promise<{ child?: string; upcoming?: string; overdue?: string }>;
}) {
  const { child, upcoming, overdue } = await searchParams;
  const supabase = await createClient();
  const view = await getParentView(supabase, child, new Date(), {
    upcoming: upcoming || null,
    overdue: overdue || null,
  });
  const base = view.selected
    ? `/parent/assignments?child=${encodeURIComponent(view.selected.id)}`
    : "/parent/assignments";
  const pageLink = (list: "upcoming" | "overdue", next: string) => {
    const keep = list === "upcoming" ? overdue : upcoming;
    const other = list === "upcoming" ? "overdue" : "upcoming";
    return `${base}&${list}=${encodeURIComponent(next)}${keep ? `&${other}=${encodeURIComponent(keep)}` : ""}`;
  };
  const moreLink =
    "inline-flex min-h-11 items-center text-sm font-semibold text-brand-primary underline-offset-4 hover:underline";

  return (
    <>
      <PageHeader variant="section" eyebrow="Parent" title="Assignments" />
      <main className="mx-auto w-full max-w-3xl space-y-8 px-4 py-6 md:px-8">
        {!view.selected ? (
          <NoLinkedChildren />
        ) : (
          <>
            <ChildSwitcher
              linked={view.children}
              selectedId={view.selected.id}
              basePath="/parent/assignments"
            />
            <section className="space-y-3">
              <h2 className="text-sm font-semibold tracking-tight text-ink">Upcoming</h2>
              {view.upcoming.length === 0 ? (
                <EmptyState icon={Inbox} title="No upcoming assignments." />
              ) : (
                <AssignmentCards items={view.upcoming} />
              )}
              {view.upcomingNext ? (
                <Link href={pageLink("upcoming", view.upcomingNext)} className={moreLink}>
                  Later assignments
                </Link>
              ) : upcoming ? (
                <Link href={base} className={moreLink}>
                  Back to the soonest
                </Link>
              ) : null}
            </section>
            <section className="space-y-3">
              <h2 className="text-sm font-semibold tracking-tight text-ink">Overdue</h2>
              {view.overdue.length === 0 ? (
                <EmptyState icon={Inbox} title="No overdue assignments." />
              ) : (
                <AssignmentCards items={view.overdue} />
              )}
              {view.overdueNext ? (
                <Link href={pageLink("overdue", view.overdueNext)} className={moreLink}>
                  Older overdue assignments
                </Link>
              ) : overdue ? (
                <Link href={base} className={moreLink}>
                  Back to the most recent
                </Link>
              ) : null}
            </section>
          </>
        )}
      </main>
    </>
  );
}
