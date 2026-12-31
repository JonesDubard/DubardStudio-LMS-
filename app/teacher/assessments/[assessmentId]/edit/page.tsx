import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { BackLink } from "@/components/shared/BackLink";
import { CreateAssessmentForm } from "@/components/teacher/CreateAssessmentForm";
import { getAssessmentDetails } from "@/lib/queries/assessments";
import { createClient } from "@/lib/supabase/server";
import { buttonSecondary } from "@/lib/ui/styles";

export const metadata: Metadata = {
  title: "Edit Assessment",
};

export default async function EditAssessmentPage({
  params,
}: {
  params: Promise<{ assessmentId: string }>;
}) {
  const { assessmentId } = await params;
  const supabase = await createClient();
  const assessment = await getAssessmentDetails(supabase, assessmentId);
  if (!assessment) notFound();

  return (
    <main className="min-w-0 flex-1">
      <header className="border-b border-line bg-surface px-4 py-5 lg:px-8 lg:py-6">
        <BackLink href={`/teacher/assessments/${assessment.id}/submissions`}>
          Back to submissions
        </BackLink>
        <p className="text-xs font-medium capitalize text-ink-muted">
          {assessment.type} · {assessment.status}
        </p>
        <h1 className="mt-1 break-words text-xl font-semibold tracking-tight md:text-2xl">
          Edit assessment
        </h1>
        <p className="mt-1 text-sm text-ink-secondary">
          Update the title, due date, max score, or instructions. Type cannot be
          changed.
        </p>
      </header>
      <div className="max-w-3xl space-y-6 p-4 lg:p-8">
        <CreateAssessmentForm
          mode="edit"
          assessmentId={assessment.id}
          initial={{
            title: assessment.title,
            type: assessment.type,
            dueDate: assessment.dueDate,
            assessedOn: assessment.assessedOn,
            maxScore: assessment.maxScore,
            instructions: assessment.instructions,
          }}
        />
        <Link
          href={`/teacher/assessments/${assessment.id}/submissions`}
          className={buttonSecondary}
        >
          Cancel
        </Link>
      </div>
    </main>
  );
}
