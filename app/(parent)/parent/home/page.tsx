import type { Metadata } from "next";
import Link from "next/link";
import { BookOpen, Download, Inbox } from "lucide-react";
import { ChildSwitcher, NoLinkedChildren } from "@/components/parent/ChildSwitcher";
import { AssignmentCards, GradeCards } from "@/components/parent/ParentCards";
import { AnnouncementCard } from "@/components/shared/AnnouncementCard";
import { EmptyState } from "@/components/shared/EmptyState";
import { PageHeader } from "@/components/shared/PageHeader";
import { LESSON_CHECK_PRACTICE_NOTE } from "@/lib/lessons/check-copy";
import {
  attemptsLabel,
  bestScoreLabel,
  lessonCheckStatusLabel,
  viewedLabel,
} from "@/lib/lessons/progress";
import { getAnnouncements } from "@/lib/queries/announcements";
import { getParentChildProgress, getParentView } from "@/lib/queries/parent";
import { createClient } from "@/lib/supabase/server";
import { surfaceCard } from "@/lib/ui/styles";

export const metadata: Metadata = {
  title: "Parent Home",
};

function childHref(path: string, childId: string | null) {
  return childId ? `${path}?child=${encodeURIComponent(childId)}` : path;
}

function LibraryOfflineCards({ childId }: { childId: string | null }) {
  return (
    <section className="grid grid-cols-2 gap-3">
      <Link
        href={childHref("/parent/library", childId)}
        className={`${surfaceCard} flex items-center gap-3 p-4 transition-[border-color,box-shadow] hover:border-line-strong hover:shadow-md`}
      >
        <span className="flex h-10 w-10 shrink-0 items-center justify-center rounded-lg bg-brand-subtle text-brand-primary">
          <BookOpen size={18} strokeWidth={1.75} aria-hidden />
        </span>
        <div className="min-w-0">
          <p className="text-sm font-semibold text-ink">Library</p>
          <p className="text-xs text-ink-secondary">Lessons and materials</p>
        </div>
      </Link>
      <Link
        href={childHref("/parent/offline", childId)}
        className={`${surfaceCard} flex items-center gap-3 p-4 transition-[border-color,box-shadow] hover:border-line-strong hover:shadow-md`}
      >
        <span className="flex h-10 w-10 shrink-0 items-center justify-center rounded-lg bg-brand-subtle text-brand-primary">
          <Download size={18} strokeWidth={1.75} aria-hidden />
        </span>
        <div className="min-w-0">
          <p className="text-sm font-semibold text-ink">Offline</p>
          <p className="text-xs text-ink-secondary">Saved for later</p>
        </div>
      </Link>
    </section>
  );
}

export default async function ParentHomePage({
  searchParams,
}: {
  searchParams: Promise<{ child?: string }>;
}) {
  const { child } = await searchParams;
  const supabase = await createClient();
  const [view, announcements] = await Promise.all([
    getParentView(supabase, child),
    getAnnouncements(supabase, { role: "parent", limit: 3 }),
  ]);
  const checkProgress = view.selected
    ? await getParentChildProgress(supabase, view.selected.id)
    : [];

  return (
    <>
      <PageHeader variant="greeting" eyebrow="Parent Home" title={view.greeting} />
      <main className="space-y-8 px-4 py-6 md:px-8">
        {!view.selected ? (
          <>
            <NoLinkedChildren />
            <LibraryOfflineCards childId={null} />
          </>
        ) : (
          <>
            <ChildSwitcher
              linked={view.children}
              selectedId={view.selected.id}
              basePath="/parent/home"
            />

            <section className={`${surfaceCard} p-4`}>
              <p className="font-mono text-[10px] font-semibold uppercase tracking-[0.08em] text-emeraldBrand">
                Attendance
                {view.attendance ? ` · ${view.attendance.termName}` : ""}
              </p>
              {view.attendance && view.attendance.total > 0 ? (
                <p className="mt-2 text-sm font-semibold tracking-tight text-product-navy">
                  Present: {view.attendance.present} | Absent:{" "}
                  {view.attendance.absent} | Late: {view.attendance.late}
                </p>
              ) : (
                <p className="mt-2 text-sm text-ink-secondary">
                  No attendance recorded for this term.
                </p>
              )}
            </section>

            <LibraryOfflineCards childId={view.selected.id} />

            <section className="space-y-3">
              <h2 className="text-sm font-semibold tracking-tight text-ink">
                Lesson activity
              </h2>
              {view.lessonActivity.length === 0 ? (
                <p className="text-sm text-ink-secondary">
                  No lesson activity yet. This list fills in when {view.selected.name} opens a
                  published lesson.
                </p>
              ) : (
                <ul className="space-y-2">
                  {view.lessonActivity.map((item) => (
                    <li key={`${item.lessonId}-${item.viewedAt}`}>
                      <Link
                        href={`/parent/lessons/${item.lessonId}?child=${encodeURIComponent(view.selected!.id)}`}
                        className={`${surfaceCard} block p-4`}
                      >
                        <p className="font-mono text-[10px] font-semibold uppercase tracking-[0.08em] text-emeraldBrand">
                          {item.className} · {item.subjectName}
                        </p>
                        <p className="mt-1 font-semibold tracking-tight text-ink">
                          {item.title}
                        </p>
                        <p className="mt-1 text-xs text-ink-muted">
                          Opened {new Date(item.viewedAt).toLocaleString()}
                        </p>
                      </Link>
                    </li>
                  ))}
                </ul>
              )}
            </section>

            <section className="space-y-3">
              <h2 className="text-sm font-semibold tracking-tight text-ink">
                Lesson Check progress
              </h2>
              <p className="text-sm text-ink-secondary">{LESSON_CHECK_PRACTICE_NOTE}</p>
              {checkProgress.length === 0 ? (
                <p className="text-sm text-ink-secondary">
                  No published lessons for {view.selected.name} yet.
                </p>
              ) : (
                <ul className="space-y-2">
                  {checkProgress.map((item) => (
                    <li key={item.lessonId}>
                      <Link
                        href={`/parent/lessons/${item.lessonId}?child=${encodeURIComponent(view.selected!.id)}`}
                        className={`${surfaceCard} block p-4`}
                      >
                        <p className="font-mono text-[10px] font-semibold uppercase tracking-[0.08em] text-emeraldBrand">
                          {item.className} · {item.subjectName}
                        </p>
                        <p className="mt-1 font-semibold tracking-tight text-ink">
                          {item.title}
                        </p>
                        <p className="mt-1 text-xs text-ink-muted">
                          Viewed {viewedLabel(item.viewed)} · {lessonCheckStatusLabel(item.status)}
                          {item.hasCheck
                            ? ` · Attempts ${attemptsLabel(item.attemptsUsed, item.hasCheck)} · Best score ${
                                item.bestScorePercent === null
                                  ? "—"
                                  : `${bestScoreLabel(item.bestScorePercent)}%`
                              }`
                            : ""}
                        </p>
                      </Link>
                    </li>
                  ))}
                </ul>
              )}
            </section>

            <section className="space-y-3">
              <h2 className="text-sm font-semibold tracking-tight text-ink">
                Notices &amp; Due Dates
              </h2>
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
            </section>
            <section className="space-y-3">
              <h2 className="text-sm font-semibold tracking-tight text-ink">Upcoming</h2>
              {view.upcoming.length === 0 ? (
                <EmptyState icon={Inbox} title="No upcoming assignments." />
              ) : (
                <AssignmentCards items={view.upcoming.slice(0, 3)} />
              )}
            </section>
            <section className="space-y-3">
              <h2 className="text-sm font-semibold tracking-tight text-ink">Overdue</h2>
              {view.overdue.length === 0 ? (
                <EmptyState icon={Inbox} title="No overdue assignments." />
              ) : (
                <AssignmentCards items={view.overdue.slice(0, 3)} />
              )}
            </section>
            <section className="space-y-3">
              <div className="flex items-baseline justify-between gap-3">
                <h2 className="text-sm font-semibold tracking-tight text-ink">Recent grades</h2>
                <Link
                  href={childHref("/parent/reports", view.selected.id)}
                  className="text-sm font-semibold text-brand-primary hover:underline"
                >
                  Full report card →
                </Link>
              </div>
              {view.grades.length === 0 ? (
                <EmptyState icon={Inbox} title="No released grades yet." />
              ) : (
                <GradeCards items={view.grades.slice(0, 3)} />
              )}
            </section>
          </>
        )}
      </main>
    </>
  );
}
