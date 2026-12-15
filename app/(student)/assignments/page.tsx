import type { Metadata } from "next";
import Link from "next/link";
import { Inbox } from "lucide-react";
import { EmptyState } from "@/components/shared/EmptyState";
import { PageHeader } from "@/components/shared/PageHeader";
import {
  getStudentAssignments,
  type StudentAssignmentListItem,
} from "@/lib/queries/student";
import { createClient } from "@/lib/supabase/server";
import { buttonPrimary, surfaceCard } from "@/lib/ui/styles";

export const metadata: Metadata = {
  title: "Assignments",
};

function typeLabel(type: string): string {
  if (type === "assignment") return "Assignment";
  if (type === "quiz") return "Quiz";
  if (type === "test") return "Test";
  if (type === "exam") return "Exam";
  return type;
}

function statusClass(hint: StudentAssignmentListItem["statusHint"]): string {
  if (hint === "overdue") return "border-red-200 bg-red-50 text-red-700";
  if (hint === "graded" || hint === "submitted") {
    return "border-success-border bg-success-subtle text-success";
  }
  if (hint === "teacher_scored") {
    return "border-line bg-surface-muted text-ink-secondary";
  }
  return "border-slate-200 bg-slate-50 text-slate-700";
}

export default async function StudentAssignmentsPage({
  searchParams,
}: {
  searchParams: Promise<{ cursor?: string }>;
}) {
  const { cursor } = await searchParams;
  const supabase = await createClient();
  const list = await getStudentAssignments(supabase, cursor || null);

  return (
    <>
      <PageHeader
        variant="section"
        eyebrow="Student"
        title="Assignments"
        backHref="/feed"
        backLabel="Back to Learning Feed"
      />

      <main className="mx-auto w-full max-w-3xl space-y-6 px-4 py-6 md:px-8">
        {!list.enrolled ? (
          <EmptyState icon={Inbox} title="You are not enrolled in any classes yet." />
        ) : list.items.length === 0 && !cursor ? (
          <EmptyState icon={Inbox} title="No published assignments yet." />
        ) : list.items.length === 0 ? (
          <EmptyState icon={Inbox} title="No more assignments on this page." />
        ) : (
          <ul className="space-y-3">
            {list.items.map((item) => (
              <li key={item.id}>
                <Link
                  href={`/assignments/${item.id}`}
                  className={`${surfaceCard} block rounded-2xl p-5 transition-[border-color,box-shadow] hover:border-line-strong hover:shadow-md`}
                >
                  <div className="flex flex-wrap items-start justify-between gap-3">
                    <div className="min-w-0">
                      <p className="text-xs font-medium uppercase tracking-wide text-ink-muted">
                        {typeLabel(item.type)} · {item.subjectName}
                      </p>
                      <h2 className="mt-1 break-words text-base font-semibold tracking-tight text-ink">
                        {item.title}
                      </h2>
                      <p className="mt-1 text-sm text-ink-secondary">{item.dueLabel}</p>
                    </div>
                    <span
                      className={`inline-flex shrink-0 rounded-full border px-2.5 py-1 text-[11px] font-semibold tracking-wide ${statusClass(item.statusHint)}`}
                    >
                      {item.statusLabel}
                    </span>
                  </div>
                </Link>
              </li>
            ))}
          </ul>
        )}

        {list.nextCursor || cursor ? (
          <nav className="flex flex-wrap gap-3" aria-label="More assignments">
            {list.nextCursor ? (
              <Link
                href={`/assignments?cursor=${encodeURIComponent(list.nextCursor)}`}
                className={`${buttonPrimary} w-full md:w-auto`}
              >
                Older assignments
              </Link>
            ) : null}
            {cursor ? (
              <Link
                href="/assignments"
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
