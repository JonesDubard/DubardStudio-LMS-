import type { Metadata } from "next";
import Link from "next/link";
import { DataTable } from "@/components/shared/DataTable";
import { LESSON_CHECK_ADMIN_NOTE } from "@/lib/lessons/check-copy";
import {
  attemptsLabel,
  bestScoreLabel,
  lessonCheckStatusLabel,
  viewedLabel,
} from "@/lib/lessons/progress";
import {
  getAcademicYears,
  getClasses,
  getSubjects,
  getTerms,
} from "@/lib/queries/academic";
import {
  getSchoolAdminLessonCheckProgress,
  parseProgressFilters,
} from "@/lib/queries/progress";
import { createClient } from "@/lib/supabase/server";
import { buttonPrimary, buttonSecondary, fieldControl, fieldLabel } from "@/lib/ui/styles";

export const metadata: Metadata = {
  title: "Lesson Check Progress",
};

function progressQuery(filters: {
  classId: string | null;
  subjectId: string | null;
  termId: string | null;
}): string {
  const params = new URLSearchParams();
  if (filters.classId) params.set("classId", filters.classId);
  if (filters.subjectId) params.set("subjectId", filters.subjectId);
  if (filters.termId) params.set("termId", filters.termId);
  const query = params.toString();
  return query ? `?${query}` : "";
}

export default async function AdminProgressPage({
  searchParams,
}: {
  searchParams: Promise<{ classId?: string; subjectId?: string; termId?: string }>;
}) {
  const params = await searchParams;
  const filters = parseProgressFilters(params);
  const supabase = await createClient();
  const [classes, subjects, years, rows] = await Promise.all([
    getClasses(supabase),
    getSubjects(supabase),
    getAcademicYears(supabase),
    getSchoolAdminLessonCheckProgress(supabase, filters),
  ]);
  const terms = (
    await Promise.all(years.map((year) => getTerms(supabase, year.id)))
  ).flat();
  const exportHref = `/admin/progress/export${progressQuery(filters)}`;

  return (
    <main className="min-w-0 flex-1">
      <header className="border-b border-slate-200 bg-white px-4 py-5 md:px-8 md:py-6">
        <p className="font-mono text-[10px] font-semibold uppercase tracking-[0.08em] text-emeraldBrand">
          Progress
        </p>
        <h1 className="mt-1 break-words text-xl font-bold tracking-tight text-product-navy md:text-2xl">
          Lesson Check progress
        </h1>
        <p className="mt-1 text-sm text-ink-secondary">
          {LESSON_CHECK_ADMIN_NOTE}
        </p>
      </header>

      <div className="space-y-6 p-4 md:p-8">
        <form method="get" className="grid gap-4 md:grid-cols-4">
          <label>
            <span className={fieldLabel}>Class</span>
            <select
              name="classId"
              defaultValue={filters.classId ?? ""}
              className={fieldControl}
            >
              <option value="">All classes</option>
              {classes.map((row) => (
                <option key={row.id} value={row.id}>
                  {row.name}
                </option>
              ))}
            </select>
          </label>
          <label>
            <span className={fieldLabel}>Subject</span>
            <select
              name="subjectId"
              defaultValue={filters.subjectId ?? ""}
              className={fieldControl}
            >
              <option value="">All subjects</option>
              {subjects.map((row) => (
                <option key={row.id} value={row.id}>
                  {row.name}
                </option>
              ))}
            </select>
          </label>
          <label>
            <span className={fieldLabel}>Term</span>
            <select
              name="termId"
              defaultValue={filters.termId ?? ""}
              className={fieldControl}
            >
              <option value="">All terms</option>
              {terms.map((row) => (
                <option key={row.id} value={row.id}>
                  {row.name}
                </option>
              ))}
            </select>
          </label>
          <div className="flex items-end gap-3">
            <button type="submit" className={buttonPrimary}>
              Filter
            </button>
            <Link href={exportHref} className={buttonSecondary}>
              Download CSV
            </Link>
          </div>
        </form>

        {rows.length === 0 ? (
          <p className="text-sm text-ink-secondary">
            No published lesson progress matches these filters.
          </p>
        ) : (
          <DataTable
            columns={[
              { key: "class", header: "Class" },
              { key: "subject", header: "Subject" },
              { key: "lesson", header: "Lesson" },
              { key: "student", header: "Student" },
              { key: "viewed", header: "Viewed" },
              { key: "attempts", header: "Attempts" },
              { key: "score", header: "Best score %" },
              { key: "status", header: "Status" },
            ]}
            rows={rows.map((row) => ({
              id: `${row.lessonId}-${row.studentId}`,
              cells: [
                row.className,
                row.subjectName,
                row.lessonTitle,
                row.studentName,
                viewedLabel(row.viewed),
                attemptsLabel(row.attemptsUsed, row.hasCheck),
                bestScoreLabel(row.bestScorePercent),
                lessonCheckStatusLabel(row.status),
              ],
            }))}
          />
        )}
      </div>
    </main>
  );
}
