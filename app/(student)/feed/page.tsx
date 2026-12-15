import type { Metadata } from "next";
import type { ReactNode } from "react";
import Link from "next/link";
import { AlertCircle, Calendar, Clock, Inbox } from "lucide-react";
import { AnnouncementCard } from "@/components/shared/AnnouncementCard";
import { FeedCard } from "@/components/student/FeedCard";
import { EmptyState } from "@/components/shared/EmptyState";
import { PageHeader } from "@/components/shared/PageHeader";
import { PrimaryButton } from "@/components/shared/PrimaryButton";
import { getAnnouncements } from "@/lib/queries/announcements";
import { getStudentFeed, type StudentFeedItem } from "@/lib/queries/student";
import { createClient } from "@/lib/supabase/server";
import { buttonPrimary } from "@/lib/ui/styles";

export const metadata: Metadata = {
  title: "Student Feed",
};

function FeedSection({
  title,
  action,
  children,
}: {
  title: string;
  action?: ReactNode;
  children: ReactNode;
}) {
  return (
    <section className="space-y-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h2 className="text-sm font-semibold tracking-tight text-ink md:text-base">
          {title}
        </h2>
        {action}
      </div>
      {children}
    </section>
  );
}

type AssignmentUrgency = "overdue" | "due-soon" | "upcoming";

function assignmentUrgency(dueDate: string | null, now: Date): AssignmentUrgency {
  if (!dueDate) return "upcoming";
  const dueTime = new Date(dueDate).getTime();
  if (!Number.isFinite(dueTime)) return "upcoming";
  const remaining = dueTime - now.getTime();
  if (remaining < 0) return "overdue";
  if (remaining <= 3 * 24 * 60 * 60 * 1000) return "due-soon";
  return "upcoming";
}

const urgencyStyles: Record<
  AssignmentUrgency,
  { card: string; badge: string; label: string; icon: typeof AlertCircle }
> = {
  overdue: {
    card: "border-l-4 border-l-red-500",
    badge: "border-red-200 bg-red-100 text-red-700",
    label: "OVERDUE",
    icon: AlertCircle,
  },
  "due-soon": {
    card: "border-l-4 border-l-amber-500",
    badge: "border-amber-200 bg-amber-100 text-amber-700",
    label: "DUE SOON",
    icon: Clock,
  },
  upcoming: {
    card: "border-l-4 border-l-slate-300",
    badge: "border-slate-200 bg-slate-100 text-slate-700",
    label: "UPCOMING",
    icon: Calendar,
  },
};

function renderItem(item: StudentFeedItem, now: Date) {
  if (item.kind === "lesson") {
    return (
      <FeedCard
        key={`${item.kind}-${item.id}`}
        eyebrow={item.eyebrow}
        title={item.title}
        meta={item.meta}
        description={item.description}
        showMark
      >
        <PrimaryButton href={`/lessons/${item.id}`} variant="feed">
          {item.actionLabel}
        </PrimaryButton>
      </FeedCard>
    );
  }

  const urgency = assignmentUrgency(item.dueDate, now);
  const style = urgencyStyles[urgency];
  const BadgeIcon = style.icon;

  return (
    <FeedCard
      key={`${item.kind}-${item.id}`}
      eyebrow={item.eyebrow}
      title={item.title}
      meta={item.meta}
      className={style.card}
      badge={
        <span
          className={`inline-flex shrink-0 items-center gap-1.5 rounded-full border px-2.5 py-1 text-[11px] font-semibold tracking-wide ${style.badge}`}
        >
          <BadgeIcon size={14} strokeWidth={2} aria-hidden />
          {style.label}
        </span>
      }
    >
      <Link
        href={`/assignments/${item.id}`}
        className={
          urgency === "overdue"
            ? "inline-flex min-h-11 w-full items-center justify-center rounded-lg border border-transparent bg-red-600 px-4 py-2.5 text-sm font-semibold tracking-tight text-white shadow-sm transition-colors hover:bg-red-700 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-red-500 focus-visible:ring-offset-2 md:w-auto"
            : `${buttonPrimary} w-full md:w-auto`
        }
      >
        {item.actionLabel}
      </Link>
    </FeedCard>
  );
}

export default async function StudentFeedPage({
  searchParams,
}: {
  searchParams: Promise<{ cursor?: string }>;
}) {
  const { cursor } = await searchParams;
  const supabase = await createClient();
  const [feed, announcements] = await Promise.all([
    getStudentFeed(supabase, cursor || null),
    getAnnouncements(supabase, { role: "student", limit: 5 }),
  ]);
  const now = new Date();
  const assignments = feed.items.filter((item) => item.kind === "assignment");
  const lessons = feed.items.filter((item) => item.kind === "lesson");

  return (
    <>
      <PageHeader
        variant="greeting"
        eyebrow={feed.eyebrow}
        title={feed.greeting}
        subtitle={feed.className ?? undefined}
      />

      <main className="mx-auto grid w-full max-w-[1440px] grid-cols-1 items-start gap-5 px-4 py-4 md:px-8 md:py-6 lg:grid-cols-[minmax(0,1fr)_minmax(18rem,0.42fr)] lg:gap-6">
        <p className="col-span-full text-xs text-ink-muted">{feed.todayDate}</p>

        <div className="space-y-6 lg:col-start-1 lg:row-start-2">
          {!feed.enrolled ? (
            <EmptyState icon={Inbox} title="You are not enrolled in any classes yet." />
          ) : (
            <div className="space-y-6">
              <FeedSection
                title="To hand in"
                action={
                  <Link
                    href="/assignments"
                    className="text-sm font-semibold text-ink-secondary underline-offset-4 hover:underline"
                  >
                    View all assignments
                  </Link>
                }
              >
                {assignments.length === 0 ? (
                  <p className="text-sm text-ink-secondary">
                    Nothing due in the next two weeks.{" "}
                    <Link href="/assignments" className="font-semibold underline-offset-4 hover:underline">
                      View all assignments
                    </Link>
                  </p>
                ) : (
                  <div className="grid grid-cols-1 gap-3">
                    {assignments.map((item) => renderItem(item, now))}
                  </div>
                )}
              </FeedSection>
              {feed.items.length === 0 ? (
                <EmptyState
                  icon={Inbox}
                  title="No published lessons or upcoming assignments yet."
                />
              ) : null}
              {lessons.length > 0 ? (
                <FeedSection title="Lessons">
                  <div className="grid grid-cols-1 gap-3 md:grid-cols-2">
                    {lessons.map((item) => renderItem(item, now))}
                  </div>
                </FeedSection>
              ) : null}
            </div>
          )}

          {feed.nextCursor || cursor ? (
            <nav className="flex flex-wrap gap-3" aria-label="More lessons">
              {feed.nextCursor ? (
                <Link
                  href={`/feed?cursor=${encodeURIComponent(feed.nextCursor)}`}
                  className={`${buttonPrimary} w-full md:w-auto`}
                >
                  Older lessons
                </Link>
              ) : null}
              {cursor ? (
                <Link
                  href="/feed"
                  className="inline-flex min-h-11 items-center text-sm font-semibold text-ink-secondary underline-offset-4 hover:underline"
                >
                  Back to latest
                </Link>
              ) : null}
            </nav>
          ) : null}
        </div>

        <div className="lg:col-start-2 lg:row-start-2">
          <FeedSection title="Notices & Due Dates">
            {announcements.length === 0 ? (
              <p className="text-sm text-ink-secondary">No notices yet.</p>
            ) : (
              <div className="grid grid-cols-1 gap-3">
                {announcements.map((announcement) => (
                  <AnnouncementCard
                    key={announcement.id}
                    category={announcement.category}
                    title={announcement.title}
                    description={announcement.description}
                  />
                ))}
              </div>
            )}
          </FeedSection>
        </div>
      </main>
    </>
  );
}
