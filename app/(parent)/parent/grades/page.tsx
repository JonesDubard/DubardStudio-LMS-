import type { Metadata } from "next";
import Link from "next/link";
import { Award, FileText } from "lucide-react";
import {
  ChildSwitcher,
  NoLinkedChildren,
  childHref,
} from "@/components/parent/ChildSwitcher";
import { GradeCards } from "@/components/parent/ParentCards";
import { EmptyState } from "@/components/shared/EmptyState";
import { PageHeader } from "@/components/shared/PageHeader";
import { getParentView } from "@/lib/queries/parent";
import { createClient } from "@/lib/supabase/server";
import { buttonSecondary } from "@/lib/ui/styles";

export const metadata: Metadata = {
  title: "Parent Grades",
};

export default async function ParentGradesPage({
  searchParams,
}: {
  searchParams: Promise<{ child?: string }>;
}) {
  const { child } = await searchParams;
  const supabase = await createClient();
  const view = await getParentView(supabase, child);

  return (
    <>
      <PageHeader
        variant="section"
        eyebrow="Parent"
        title="Grades"
        action={
          view.selected ? (
            <Link
              href={childHref("/parent/reports", view.selected.id)}
              className={buttonSecondary}
            >
              <FileText size={16} aria-hidden />
              View full report card
            </Link>
          ) : undefined
        }
      />
      <main className="mx-auto w-full max-w-3xl space-y-8 px-4 py-6 md:px-8">
        {!view.selected ? (
          <NoLinkedChildren />
        ) : (
          <>
            <ChildSwitcher
              linked={view.children}
              selectedId={view.selected.id}
              basePath="/parent/grades"
            />
            {view.grades.length === 0 ? (
              <EmptyState icon={Award} title="No released grades yet." />
            ) : (
              <GradeCards items={view.grades} />
            )}
          </>
        )}
      </main>
    </>
  );
}
