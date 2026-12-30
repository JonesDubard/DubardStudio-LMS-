import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { BackLink } from "@/components/shared/BackLink";
import { GradeRosterForm } from "@/components/teacher/GradeRosterForm";
import { PublishAssessmentButton } from "@/components/teacher/PublishAssessmentButton";
import { SubmissionGrader } from "@/components/teacher/SubmissionGrader";
import {
  getAssessmentDetails,
  getRosterForGradeEntry,
  getSubmissionsForAssessment,
} from "@/lib/queries/assessments";
import { createClient } from "@/lib/supabase/server";
import { buttonSecondary } from "@/lib/ui/styles";

export const metadata: Metadata = {
  title: "Grade Assessment",
};

export default async function AssessmentSubmissionsPage({
  params,
  searchParams,
}: {
  params: Promise<{ assessmentId: string }>;
  searchParams: Promise<{ submission?: string }>;
}) {
  const { assessmentId } = await params;
  const { submission: selectedId } = await searchParams;
  const supabase = await createClient();
  const assessment = await getAssessmentDetails(supabase, assessmentId);
  if (!assessment) notFound();

  const submissions =
    assessment.type === "assignment"
      ? await getSubmissionsForAssessment(supabase, assessment.id)
      : [];
  const roster =
    assessment.type === "assignment"
      ? []
      : await getRosterForGradeEntry(supabase, assessment.id);
  return (
    <main className="min-w-0 flex-1">
      <header className="border-b border-line bg-surface px-4 py-5 lg:px-8 lg:py-6">
        <BackLink href="/teacher/grading">Back to Grading</BackLink>
        <p className="text-xs font-medium capitalize text-ink-muted">
          {assessment.type} · {assessment.status}
        </p>
        <h1 className="mt-1 break-words text-xl font-semibold tracking-tight md:text-2xl">
          {assessment.title}
        </h1>
        {assessment.assessedOn ? (
          <p className="mt-1 text-sm text-ink-secondary">
            Done in class on{" "}
            {new Date(`${assessment.assessedOn}T00:00:00Z`).toLocaleDateString("en-GB", {
              timeZone: "UTC",
            })}
          </p>
        ) : null}
        {assessment.dueDate ? (
          <p className="mt-1 text-sm text-ink-secondary">
            Due {new Date(assessment.dueDate).toLocaleString("en-GB")}
          </p>
        ) : null}
        <div className="mt-4 flex flex-wrap items-center gap-3">
          <Link
            href={`/teacher/assessments/${assessment.id}/edit`}
            className={buttonSecondary}
          >
            Edit
          </Link>
          {assessment.status === "draft" ? (
            <PublishAssessmentButton assessmentId={assessment.id} />
          ) : null}
        </div>
      </header>

      <div className="p-4 lg:p-8">
        {assessment.type === "assignment" ? (
          <SubmissionGrader
            submissions={submissions}
            maxScore={assessment.maxScore}
            initialSelectedId={selectedId}
          />
        ) : (
          <GradeRosterForm
            key={roster.map((row) => row.releasedAt ?? "").join("|")}
            assessmentId={assessment.id}
            maxScore={assessment.maxScore}
            rows={roster}
          />
        )}
      </div>
    </main>
  );
}
