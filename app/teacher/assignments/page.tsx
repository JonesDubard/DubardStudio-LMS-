import type { Metadata } from "next";
import Link from "next/link";
import { ClipboardList, Inbox } from "lucide-react";
import { EmptyState } from "@/components/shared/EmptyState";
import {
  AssessmentDueDate,
  AssessmentStatusBadge,
  AssessmentTypeBadge,
} from "@/components/teacher/AssessmentIndicators";
import { PublishAssessmentButton } from "@/components/teacher/PublishAssessmentButton";
import { getTeacherAssessments } from "@/lib/queries/assessments";
import { getTeacherCourses } from "@/lib/queries/lessons";
import { NO_CLASSES_ASSIGNED_MESSAGE } from "@/lib/teacher/messages";
import { createClient } from "@/lib/supabase/server";
import { ASSESSMENT_TYPES, type AssessmentType } from "@/lib/types/assessments";

export const metadata: Metadata = {
  title: "Assignments",
};

const filters: { id: "all" | AssessmentType; label: string }[] = [
  { id: "all", label: "All" },
  { id: "assignment", label: "Assignment" },
  { id: "quiz", label: "Quiz" },
  { id: "test", label: "Test" },
  { id: "exam", label: "Exam" },
];

function isFilter(value: string | undefined): value is "all" | AssessmentType {
  return value === "all" || ASSESSMENT_TYPES.some((type) => type === value);
}

export default async function TeacherAssignmentsPage({
  searchParams,
}: {
  searchParams: Promise<{ type?: string }>;
}) {
  const { type } = await searchParams;
  const selected = isFilter(type) ? type : "all";
  const supabase = await createClient();
  const courses = await getTeacherCourses(supabase);
  const grouped = await Promise.all(
    courses.map(async (course) => {
      const rows = await getTeacherAssessments(supabase, course.id);
      return rows.map((row) => ({
        id: row.id,
        title: row.title,
        type: row.type,
        className: course.class_name,
        subjectName: course.subject_name,
        status: row.status,
        dueDate: row.dueDate,
      }));
    }),
  );
  const assessments = grouped
    .flat()
    .filter((row) => selected === "all" || row.type === selected)
    .sort((left, right) => left.title.localeCompare(right.title));

  return (
    <main className="min-w-0 flex-1">
      <header className="border-b border-line bg-surface px-4 py-5 lg:px-8 lg:py-6">
        <p className="text-xs font-medium text-ink-muted">Teacher</p>
        <h1 className="mt-1 break-words text-xl font-semibold tracking-tight md:text-2xl">
          Assignments
        </h1>
        <p className="mt-1 text-sm text-ink-secondary">
          Assessments in the classes and subjects you teach.
        </p>
      </header>
      <div className="space-y-6 p-4 lg:p-8">
        <div className="flex flex-wrap gap-2">
          {filters.map((filter) => {
            const href =
              filter.id === "all" ? "/teacher/assignments" : `/teacher/assignments?type=${filter.id}`;
            const active = filter.id === selected;
            return (
              <Link
                key={filter.id}
                href={href}
                className={
                  active
                    ? "rounded-lg bg-brand-subtle px-3 py-2 text-sm font-semibold text-brand-primary"
                    : "rounded-lg border border-line px-3 py-2 text-sm text-ink-secondary hover:bg-surface-muted"
                }
              >
                {filter.label}
              </Link>
            );
          })}
        </div>
        {courses.length === 0 ? (
          <EmptyState icon={Inbox} title={NO_CLASSES_ASSIGNED_MESSAGE} />
        ) : assessments.length === 0 ? (
          <EmptyState icon={ClipboardList} title="No assessments in this filter." />
        ) : (
          <div className="grid grid-cols-1 gap-4 md:grid-cols-2 xl:grid-cols-3">
            {assessments.map((assessment) => (
              <article
                key={assessment.id}
                className="rounded-xl border border-line bg-surface p-5 text-ink shadow-sm transition-shadow duration-200 hover:shadow-md"
              >
                <div className="flex items-start justify-between gap-3">
                  <AssessmentTypeBadge type={assessment.type} />
                  <AssessmentStatusBadge status={assessment.status} />
                </div>
                <Link
                  href={`/teacher/assessments/${assessment.id}/submissions`}
                  className="mt-4 block break-words text-base font-semibold tracking-tight text-ink underline-offset-2 hover:underline"
                >
                  {assessment.title}
                </Link>
                <p className="mt-2 text-sm text-ink-secondary">
                  {assessment.className} · {assessment.subjectName}
                </p>
                <p className="mt-3 text-sm text-ink-muted">
                  <AssessmentDueDate dueDate={assessment.dueDate} />
                </p>
                <div className="mt-4 flex flex-wrap items-center gap-3">
                  <Link
                    href={`/teacher/assessments/${assessment.id}/edit`}
                    className="text-sm font-medium text-brand-primary underline-offset-2 hover:underline"
                  >
                    Edit
                  </Link>
                  {assessment.status === "draft" ? (
                    <PublishAssessmentButton assessmentId={assessment.id} />
                  ) : null}
                </div>
              </article>
            ))}
          </div>
        )}
      </div>
    </main>
  );
}
