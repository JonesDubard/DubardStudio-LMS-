import type { Metadata } from "next";
import Link from "next/link";
import { Download } from "lucide-react";
import { ChildSwitcher, NoLinkedChildren } from "@/components/parent/ChildSwitcher";
import { PageHeader } from "@/components/shared/PageHeader";
import { ResourceGrid } from "@/components/student/ResourceGrid";
import { previewResources } from "@/lib/library/resources";
import { LESSON_CHECK_PRACTICE_NOTE } from "@/lib/lessons/check-copy";
import { lessonCheckStatusLabel } from "@/lib/lessons/progress";
import { listChildLessonActivity } from "@/lib/lessons/views";
import {
  getParentChildProgress,
  getParentView,
  listParentPublishedLessons,
} from "@/lib/queries/parent";
import { createClient } from "@/lib/supabase/server";
import { buttonPrimary, buttonSecondary, surfaceCard } from "@/lib/ui/styles";

export const metadata: Metadata = {
  title: "Parent Library",
};

export default async function ParentLibraryPage({
  searchParams,
}: {
  searchParams: Promise<{ child?: string; cursor?: string }>;
}) {
  const { child, cursor } = await searchParams;
  const supabase = await createClient();
  const view = await getParentView(supabase, child);
  const [{ lessons, nextCursor }, activity, progress] = view.selected
    ? await Promise.all([
      listParentPublishedLessons(supabase, view.selected.id, cursor || null),
      listChildLessonActivity(supabase, view.selected.id, 50),
      getParentChildProgress(supabase, view.selected.id),
    ])
    : [{ lessons: [], nextCursor: null }, [], []];
  const childQuery = view.selected ? `child=${encodeURIComponent(view.selected.id)}` : "";
  const viewedAtByLesson = new Map(
    activity.map((item) => [item.lessonId, item.viewedAt]),
  );
  const statusByLesson = new Map(
    progress.map((item) => [item.lessonId, item.status]),
  );

  const offlineHref = view.selected
    ? `/parent/offline?child=${encodeURIComponent(view.selected.id)}`
    : "/parent/offline";

  return (
    <>
      <PageHeader variant="section" eyebrow="Parent" title="Digital Library" />
      <main className="mx-auto w-full max-w-5xl space-y-8 px-4 py-6 md:px-8">
        {!view.selected ? (
          <NoLinkedChildren />
        ) : (
          <>
            <div className="flex flex-col gap-3 sm:flex-row sm:items-end sm:justify-between">
              <ChildSwitcher
                linked={view.children}
                selectedId={view.selected.id}
                basePath="/parent/library"
              />
              <Link href={offlineHref} className={`${buttonSecondary} w-full sm:w-auto`}>
                <Download size={16} aria-hidden />
                Offline Library
              </Link>
            </div>

            <section className="space-y-3">
              <div>
                <h2 className="text-base font-bold tracking-tight text-product-navy">
                  Child lessons
                </h2>
                <p className="mt-1 text-sm text-ink-secondary">
                  Open a published lesson for {view.selected.name} and save it
                  offline on this device.
                </p>
                <p className="mt-1 text-sm text-ink-secondary">
                  {LESSON_CHECK_PRACTICE_NOTE}
                </p>
              </div>
              {lessons.length === 0 ? (
                <p className={`${surfaceCard} px-4 py-5 text-sm text-ink-secondary`}>
                  No published lessons are available for this child yet.
                </p>
              ) : (
                <ul className="space-y-2">
                  {lessons.map((lesson) => {
                    const href = `/parent/lessons/${lesson.id}?child=${encodeURIComponent(view.selected!.id)}`;
                    return (
                      <li key={lesson.id}>
                        <Link
                          href={href}
                          className={`${surfaceCard} block p-4 transition-colors hover:border-emeraldBrand/40`}
                        >
                          <p className="font-mono text-[10px] font-semibold uppercase tracking-[0.08em] text-emeraldBrand">
                            {lesson.className} · {lesson.subjectName}
                          </p>
                          <p className="mt-1 font-semibold tracking-tight text-product-navy">
                            {lesson.title}
                          </p>
                          <p className="mt-1 text-xs text-ink-muted">
                            {viewedAtByLesson.get(lesson.id)
                              ? `Opened ${new Date(viewedAtByLesson.get(lesson.id)!).toLocaleString()}`
                              : "Not opened yet"}
                            {statusByLesson.get(lesson.id)
                              ? ` · ${lessonCheckStatusLabel(statusByLesson.get(lesson.id)!)}`
                              : ""}
                          </p>
                        </Link>
                      </li>
                    );
                  })}
                </ul>
              )}
              {nextCursor || cursor ? (
                <nav className="flex flex-wrap gap-3" aria-label="More lessons">
                  {nextCursor ? (
                    <Link
                      href={`/parent/library?${childQuery}&cursor=${encodeURIComponent(nextCursor)}`}
                      className={`${buttonPrimary} w-full sm:w-auto`}
                    >
                      Older lessons
                    </Link>
                  ) : null}
                  {cursor ? (
                    <Link
                      href={`/parent/library?${childQuery}`}
                      className="inline-flex min-h-11 items-center text-sm font-semibold text-ink-secondary underline-offset-4 hover:underline"
                    >
                      Back to latest
                    </Link>
                  ) : null}
                </nav>
              ) : null}
            </section>

            <section className="space-y-1">
              <h2 className="text-base font-semibold tracking-tight text-ink">
                Daily Study Guides
              </h2>
              <p className="text-sm text-ink-secondary">
                These are the same resources shown in your child&apos;s library.
                Sample resources are shown until the school library is connected.
              </p>
            </section>
            <ResourceGrid resources={previewResources} />
          </>
        )}
      </main>
    </>
  );
}
