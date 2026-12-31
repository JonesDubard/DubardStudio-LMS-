import type { Metadata } from "next";
import Link from "next/link";
import { Award, FileText } from "lucide-react";
import { EmptyState } from "@/components/shared/EmptyState";
import { PageHeader } from "@/components/shared/PageHeader";
import { getStudentGradeGroups } from "@/lib/queries/student";
import { createClient } from "@/lib/supabase/server";
import { buttonPrimary, buttonSecondary } from "@/lib/ui/styles";

function gradeTone(percentage: number) {
  if (percentage >= 80) {
    return {
      badge: "border-success-border bg-success-subtle text-success",
      bar: "bg-success",
    };
  }
  if (percentage >= 60) {
    return {
      badge: "border-warning-border bg-warning-subtle text-warning",
      bar: "bg-warning",
    };
  }
  return {
    badge: "border-danger-border bg-danger-subtle text-danger",
    bar: "bg-danger",
  };
}

export const metadata: Metadata = {
  title: "Grades",
};

export default async function StudentGradesPage({
  searchParams,
}: {
  searchParams: Promise<{ cursor?: string }>;
}) {
  const { cursor } = await searchParams;
  const supabase = await createClient();
  const { groups, nextCursor } = await getStudentGradeGroups(supabase, cursor || null);

  return (
    <>
      <PageHeader
        variant="section"
        eyebrow="Student"
        title="Grades"
        action={
          <Link href="/reports" className={buttonSecondary}>
            <FileText size={16} aria-hidden />
            View full report card
          </Link>
        }
      />
      <main className="mx-auto w-full max-w-3xl space-y-8 px-4 py-6 md:px-8">
        {groups.length === 0 ? (
          <EmptyState icon={Award} title="No released grades yet." />
        ) : (
          groups.map((group) => (
            <section key={group.heading} className="space-y-3">
              <h2 className="text-sm font-semibold tracking-tight text-ink">{group.heading}</h2>
              <div className="grid grid-cols-1 gap-3">
                {group.grades.map((grade) => {
                  const percentage =
                    grade.score !== null && grade.maxScore !== null && grade.maxScore > 0
                      ? Math.min(
                          100,
                          Math.max(0, Math.round((grade.score / grade.maxScore) * 100)),
                        )
                      : null;
                  const tone = percentage === null ? null : gradeTone(percentage);

                  return (
                    <article
                      key={grade.id}
                      className="rounded-xl border border-line bg-surface p-5 text-ink shadow-sm"
                    >
                      <div className="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
                        <div className="min-w-0">
                          <h3 className="break-words text-base font-semibold tracking-tight text-ink">
                            {grade.title}
                          </h3>
                          <p className="mt-3 text-4xl font-bold tracking-tight text-ink">
                            {grade.scoreLabel}
                          </p>
                        </div>
                        {percentage !== null && tone ? (
                          <span
                            className={`inline-flex w-fit items-center rounded-full border px-3 py-1 text-sm font-semibold ${tone.badge}`}
                          >
                            {percentage}%
                          </span>
                        ) : null}
                      </div>
                      {percentage !== null && tone ? (
                        <div
                          className="mt-4 h-3 overflow-hidden rounded-full bg-surface-muted"
                          role="progressbar"
                          aria-label={`${grade.title} score`}
                          aria-valuemin={0}
                          aria-valuemax={100}
                          aria-valuenow={percentage}
                        >
                          <div
                            className={`h-full rounded-full transition-[width] duration-300 ${tone.bar}`}
                            style={{ width: `${percentage}%` }}
                          />
                        </div>
                      ) : null}
                      {grade.feedback ? (
                        <div className="mt-4 rounded-r-lg border-l-4 border-brand-primary bg-surface-muted p-4">
                          <p className="text-xs font-semibold uppercase tracking-wide text-ink-muted">
                            Teacher feedback
                          </p>
                          <p className="mt-1 text-sm leading-6 text-ink-secondary">
                            {grade.feedback}
                          </p>
                        </div>
                      ) : null}
                    </article>
                  );
                })}
              </div>
            </section>
          ))
        )}
        {nextCursor || cursor ? (
          <nav className="flex flex-wrap gap-3" aria-label="More grades">
            {nextCursor ? (
              <Link
                href={`/grades?cursor=${encodeURIComponent(nextCursor)}`}
                className={`${buttonPrimary} w-full sm:w-auto`}
              >
                Older grades
              </Link>
            ) : null}
            {cursor ? (
              <Link
                href="/grades"
                className="inline-flex min-h-11 items-center text-sm font-semibold text-ink-secondary underline-offset-4 hover:underline"
              >
                Back to latest
              </Link>
            ) : null}
          </nav>
        ) : null}
      </main>
    </>
  );
}
