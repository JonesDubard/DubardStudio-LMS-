import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { BookOpen } from "lucide-react";
import { EmptyState } from "@/components/shared/EmptyState";
import { PageHeader } from "@/components/shared/PageHeader";
import { getStudentCourseLessons } from "@/lib/queries/student";
import { createClient } from "@/lib/supabase/server";
import { buttonPrimary, surfaceCard } from "@/lib/ui/styles";

export const metadata: Metadata = {
  title: "Course lessons",
};

export default async function StudentCoursePage({
  params,
  searchParams,
}: {
  params: Promise<{ courseId: string }>;
  searchParams: Promise<{ cursor?: string }>;
}) {
  const { courseId } = await params;
  const { cursor } = await searchParams;
  const supabase = await createClient();
  const page = await getStudentCourseLessons(supabase, courseId, cursor || null);
  if (!page) notFound();

  return (
    <>
      <PageHeader
        variant="section"
        eyebrow={`${page.course.className} · ${page.course.subjectName}`}
        title={page.course.name}
        backHref="/classes"
        backLabel="Back to Classes"
      />
      <main className="mx-auto w-full max-w-3xl space-y-4 px-4 py-6 md:px-8">
        {page.lessons.length === 0 ? (
          <EmptyState icon={BookOpen} title="No published lessons in this course yet." />
        ) : (
          <ol className="grid grid-cols-1 gap-3">
            {page.lessons.map((lesson) => (
              <li key={lesson.id}>
                <Link
                  href={`/lessons/${lesson.id}`}
                  className={`${surfaceCard} block p-4 hover:shadow-lift focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-offset-2`}
                >
                  <span className="block break-words font-semibold text-ink">{lesson.title}</span>
                  {lesson.description ? (
                    <span className="mt-1 line-clamp-2 block text-sm text-ink-secondary">
                      {lesson.description}
                    </span>
                  ) : null}
                </Link>
              </li>
            ))}
          </ol>
        )}

        {page.nextCursor || cursor ? (
          <nav className="flex flex-wrap gap-3" aria-label="More lessons">
            {page.nextCursor ? (
              <Link
                href={`/classes/courses/${page.course.id}?cursor=${encodeURIComponent(page.nextCursor)}`}
                className={`${buttonPrimary} w-full md:w-auto`}
              >
                More lessons
              </Link>
            ) : null}
            {cursor ? (
              <Link
                href={`/classes/courses/${page.course.id}`}
                className="inline-flex min-h-11 items-center text-sm font-semibold text-ink-secondary underline-offset-4 hover:underline"
              >
                Back to the first lessons
              </Link>
            ) : null}
          </nav>
        ) : null}
      </main>
    </>
  );
}
