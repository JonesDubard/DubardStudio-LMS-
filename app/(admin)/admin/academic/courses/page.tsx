import type { Metadata } from "next";
import { AcademicSubNav } from "@/components/admin/AcademicSubNav";
import { getAcademicYears, getClasses, getSubjects, getTerms } from "@/lib/queries/academic";
import { createClient } from "@/lib/supabase/server";
import { AddCourseButton } from "./_components/AddCourseButton";
import type {
  CourseClassSubjectOption,
  CourseTermOption,
} from "./_components/CourseForm";

export const metadata: Metadata = {
  title: "Courses",
};

type ClassSubjectRow = {
  id: string;
  class_id: string;
  subject_id: string;
};

type CourseRow = {
  id: string;
  name: string | null;
  class_subject_id: string;
  term_id: string;
};

export default async function AcademicCoursesPage() {
  const supabase = await createClient();
  const [years, classes, subjects, linksResult, coursesResult] =
    await Promise.all([
      getAcademicYears(supabase),
      getClasses(supabase),
      getSubjects(supabase),
      supabase
        .from("class_subjects")
        .select("id, class_id, subject_id")
        .order("created_at", { ascending: true })
        .returns<ClassSubjectRow[]>(),
      supabase
        .from("courses")
        .select("id, name, class_subject_id, term_id")
        .order("created_at", { ascending: true })
        .returns<CourseRow[]>(),
    ]);

  if (linksResult.error) {
    throw new Error(`class_subjects: ${linksResult.error.message}`);
  }
  if (coursesResult.error) {
    throw new Error(`courses: ${coursesResult.error.message}`);
  }

  const termsByYear = await Promise.all(
    years.map(async (year) => ({
      year,
      terms: await getTerms(supabase, year.id),
    })),
  );
  const terms = termsByYear.flatMap(({ year, terms: yearTerms }) =>
    yearTerms.map((term) => ({ ...term, yearName: year.name })),
  );
  const classById = new Map(classes.map((row) => [row.id, row]));
  const subjectById = new Map(subjects.map((row) => [row.id, row]));
  const linkById = new Map((linksResult.data ?? []).map((row) => [row.id, row]));
  const termById = new Map(terms.map((row) => [row.id, row]));
  const classSubjectOptions: CourseClassSubjectOption[] = (
    linksResult.data ?? []
  ).map((link) => {
    const schoolClass = classById.get(link.class_id);
    const subject = subjectById.get(link.subject_id);
    if (!schoolClass || !subject) {
      throw new Error(
        `class_subjects: linked class or subject missing for ${link.id}`,
      );
    }
    return {
      id: link.id,
      label: `${schoolClass.name} · ${subject.name}`,
      className: schoolClass.name,
      subjectName: subject.name,
    };
  });
  const termOptions: CourseTermOption[] = terms.map((term) => ({
    id: term.id,
    label: `${term.name} · ${term.yearName}${term.is_current ? " (Current)" : ""}`,
    name: term.name,
    isCurrent: term.is_current,
  }));

  const groups = new Map<
    string,
    { title: string; courseNames: string[] }
  >();
  for (const course of coursesResult.data ?? []) {
    const link = linkById.get(course.class_subject_id);
    const schoolClass = link ? classById.get(link.class_id) : undefined;
    const subject = link ? subjectById.get(link.subject_id) : undefined;
    const term = termById.get(course.term_id);
    if (!link || !schoolClass || !subject || !term) {
      throw new Error(`courses: academic details missing for course ${course.id}`);
    }
    const title = `${schoolClass.name} · ${subject.name} · ${term.name} (${term.yearName})`;
    const group = groups.get(title) ?? { title, courseNames: [] };
    group.courseNames.push(course.name?.trim() || "Untitled course");
    groups.set(title, group);
  }

  return (
    <main className="min-w-0 flex-1">
      <header className="border-b border-line bg-surface px-4 py-5 lg:px-8 lg:py-6">
        <p className="text-sm text-ink-secondary">Academic / Setup</p>
        <h1 className="mt-1 break-words text-xl font-semibold tracking-tight md:text-2xl">
          Courses
        </h1>
        <p className="mt-1 max-w-4xl text-sm text-ink-secondary">
          Courses are where teachers publish lessons. Most schools have these
          created automatically when a subject is linked to a class. A
          class-subject can have one course per term; add one manually for
          another term if needed.
        </p>
      </header>

      <div className="space-y-6 p-4 lg:p-8">
        <AcademicSubNav />
        <div className="flex justify-end">
          <AddCourseButton
            classSubjects={classSubjectOptions}
            terms={termOptions}
          />
        </div>
        {groups.size === 0 ? (
          <p className="rounded-xl border border-line bg-surface p-6 text-sm text-ink-secondary">
            No courses yet. Link a subject to a class or add a course manually.
          </p>
        ) : (
          <div className="space-y-4">
            {[...groups.values()]
              .sort((left, right) => left.title.localeCompare(right.title))
              .map((group) => (
              <section
                key={group.title}
                className="rounded-xl border border-line bg-surface p-5 shadow-sm"
              >
                <h2 className="font-semibold text-ink">{group.title}</h2>
                <ul className="mt-3 space-y-2 text-sm text-ink-secondary">
                  {group.courseNames.map((name, index) => (
                    <li key={`${name}-${index}`}>{name}</li>
                  ))}
                </ul>
              </section>
              ))}
          </div>
        )}
      </div>
    </main>
  );
}
