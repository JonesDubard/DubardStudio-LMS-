import type { Metadata } from "next";
import Link from "next/link";
import { School } from "lucide-react";
import { EmptyState } from "@/components/shared/EmptyState";
import { PageHeader } from "@/components/shared/PageHeader";
import { getStudentClasses } from "@/lib/queries/student";
import { createClient } from "@/lib/supabase/server";
import { surfaceCard } from "@/lib/ui/styles";

export const metadata: Metadata = {
  title: "Classes",
};

function lessonCountLabel(count: number): string {
  return count === 1 ? "1 lesson" : `${count} lessons`;
}

export default async function StudentClassesPage() {
  const supabase = await createClient();
  const { enrolled, classes } = await getStudentClasses(supabase);

  return (
    <>
      <PageHeader variant="section" eyebrow="Student" title="Classes" />
      <main className="mx-auto w-full max-w-3xl space-y-4 px-4 py-6 md:px-8">
        {!enrolled ? (
          <EmptyState icon={School} title="You are not enrolled in any classes yet." />
        ) : classes.length === 0 ? (
          <EmptyState
            icon={School}
            title="Your classes have no courses yet."
            description="Your teachers have not set up courses for this term. Check back soon."
          />
        ) : (
          <div className="grid grid-cols-1 gap-4">
            {classes.map((item) => (
              <article key={item.classId} className={`${surfaceCard} p-5`}>
                <p className="text-xs font-medium uppercase tracking-wide text-ink-muted">
                  Class · {item.yearName}
                </p>
                <h2 className="mt-1 break-words text-lg font-semibold tracking-tight text-ink">
                  {item.className}
                </h2>
                <div className="mt-4 space-y-4">
                  {item.subjects.map((subject) => (
                    <section key={subject.subjectId}>
                      <h3 className="text-sm font-semibold text-ink">{subject.subjectName}</h3>
                      <ul className="mt-2 grid grid-cols-1 gap-2 sm:grid-cols-2">
                        {subject.courses.map((course) => (
                          <li key={course.id}>
                            <Link
                              href={`/classes/courses/${course.id}`}
                              className="flex min-h-11 flex-col justify-center rounded-lg border border-line px-3 py-2 text-sm hover:bg-surface-muted focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-offset-2"
                            >
                              <span className="font-medium text-ink">{course.name}</span>
                              <span className="text-xs text-ink-secondary">
                                {course.termName} · {lessonCountLabel(course.lessonCount)}
                              </span>
                            </Link>
                          </li>
                        ))}
                      </ul>
                    </section>
                  ))}
                </div>
              </article>
            ))}
          </div>
        )}
      </main>
    </>
  );
}
