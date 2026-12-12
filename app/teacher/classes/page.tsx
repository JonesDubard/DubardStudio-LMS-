
import type { Metadata } from "next";
import { Inbox } from "lucide-react";
import { ClassCard } from "@/components/teacher/ClassCard";
import { EmptyState } from "@/components/shared/EmptyState";
import { NO_CLASSES_ASSIGNED_MESSAGE } from "@/lib/teacher/messages";
import { createClient } from "@/lib/supabase/server";

type TeacherClassSummary = {
  id: string;
  name: string;
  subject_count: number;
  course_count: number;
  student_count: number;
};

export const metadata: Metadata = {
  title: "Classes",
};

export default async function TeacherClassesPage() {
  const supabase = await createClient();

  const { data, error } = await supabase.rpc("my_classes", {
    p_year_id: null,
    p_page_size: 20,
    p_cursor: null,
  });

  if (error) throw error;

  const classes = (data?.classes ?? []) as TeacherClassSummary[];

  return (
    <main className="min-w-0 flex-1">
      <header className="border-b border-line bg-surface px-4 py-5 lg:px-8 lg:py-6">
        <p className="text-xs font-medium text-ink-muted">Teacher</p>
        <h1 className="mt-1 break-words text-xl font-semibold tracking-tight md:text-2xl">
          Classes
        </h1>
        <p className="mt-1 text-sm text-ink-secondary">
          Classes and subjects assigned to you.
        </p>
      </header>

      <div className="p-4 lg:p-8">
        {classes.length === 0 ? (
          <EmptyState icon={Inbox} title={NO_CLASSES_ASSIGNED_MESSAGE} />
        ) : (
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-3">
            {classes.map((classItem) => (
              <ClassCard
                key={classItem.id}
                name={classItem.name}
                subject={`${classItem.subject_count} subjects · ${classItem.course_count} courses`}
                studentCountLabel={`${classItem.student_count} students`}
                href={`/teacher/lessons?class=${classItem.id}`}
              />
            ))}
          </div>
        )}
      </div>
    </main>
  );
}
