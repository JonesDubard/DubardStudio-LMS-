import type { Metadata } from "next";
import type { ReactNode } from "react";
import Link from "next/link";
import { CheckCheck, ClipboardList, Inbox } from "lucide-react";
import { ClassCard } from "@/components/teacher/ClassCard";
import { AnnouncementCard } from "@/components/shared/AnnouncementCard";
import { DataTable } from "@/components/shared/DataTable";
import { EmptyState } from "@/components/shared/EmptyState";
import { ProfileSettingsLink } from "@/components/shared/ProfileSettingsLink";
import { StatusBadge } from "@/components/shared/StatusBadge";
import { getAnnouncements } from "@/lib/queries/announcements";
import {
  AssessmentDueDate,
  AssessmentStatusBadge,
  AssessmentTypeBadge,
  AssessmentUrgencyBadge,
  assessmentUrgencyCardClass,
  getAssessmentUrgency,
} from "@/components/teacher/AssessmentIndicators";
import { TeacherStatusBadge } from "@/components/teacher/TeacherStatusBadge";
import {
  getRosterForGradeEntry,
  getTeacherAssessments,
  getTeacherPendingSubmissionCounts,
} from "@/lib/queries/assessments";
import {
  getSignedInTeacherId,
  getTeacherCourses,
  getTeacherLessons,
  teacherHasAnyAssignment,
} from "@/lib/queries/lessons";
import { NO_CLASSES_ASSIGNED_MESSAGE } from "@/lib/teacher/messages";
import { createClient } from "@/lib/supabase/server";
import type { AssessmentStatus, AssessmentType } from "@/lib/types/assessments";
import type { TeacherCourse } from "@/lib/types/lessons";
import { buttonSecondary, surfaceCard } from "@/lib/ui/styles";

export const metadata: Metadata = {
  title: "Teacher Home",
};

const ASSESSMENT_CAP = 8;

function formatUpdated(value: string): string {
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return value;
  return new Intl.DateTimeFormat("en-GB", {
    day: "numeric",
    month: "short",
    year: "numeric",
  }).format(date);
}

function formatDue(value: string | null): string {
  if (!value) return "No due date";
  return formatUpdated(value);
}

function greetingFor(name: string, now: Date): string {
  const hour = now.getHours();
  const hello =
    hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening";
  const first = name.trim().split(/\s+/)[0];
  return first ? `${hello}, ${first}` : hello;
}

function formatToday(now: Date): string {
  return new Intl.DateTimeFormat("en-GB", {
    weekday: "long",
    day: "numeric",
    month: "long",
    year: "numeric",
  }).format(now);
}

async function teacherFullName(
  supabase: Awaited<ReturnType<typeof createClient>>,
): Promise<string> {
  const { data, error } = await supabase.auth.getUser();
  if (error) throw new Error(`auth: ${error.message}`);
  if (!data.user) return "";

  const result = await supabase
    .from("profiles")
    .select("full_name")
    .eq("id", data.user.id)
    .maybeSingle<{ full_name: string | null }>();
  if (result.error) throw new Error(`profiles: ${result.error.message}`);
  return result.data?.full_name?.trim() ?? "";
}

type HomeAssessment = {
  id: string;
  title: string;
  className: string;
  subjectName: string;
  type: AssessmentType;
  status: AssessmentStatus;
  dueDate: string | null;
};

async function recentAssessments(
  supabase: Awaited<ReturnType<typeof createClient>>,
  courses: TeacherCourse[],
): Promise<HomeAssessment[]> {
  const grouped = await Promise.all(
    courses.map(async (course) => {
      const rows = await getTeacherAssessments(supabase, course.id);
      return rows.map((row) => ({
        id: row.id,
        title: row.title,
        className: course.class_name,
        subjectName: course.subject_name,
        type: row.type,
        status: row.status,
        dueDate: row.dueDate,
      }));
    }),
  );

  const assessments: HomeAssessment[] = [];
  const longest = grouped.reduce((max, list) => Math.max(max, list.length), 0);
  for (let index = 0; index < longest && assessments.length < ASSESSMENT_CAP; index += 1) {
    for (const list of grouped) {
      const row = list[index];
      if (!row) continue;
      assessments.push(row);
      if (assessments.length === ASSESSMENT_CAP) break;
    }
  }
  return assessments;
}

function compareDueDate(left: HomeAssessment, right: HomeAssessment): number {
  if (!left.dueDate) return right.dueDate ? 1 : 0;
  if (!right.dueDate) return -1;
  return new Date(left.dueDate).getTime() - new Date(right.dueDate).getTime();
}

function DashboardAssessmentCard({
  assessment,
  queueCount,
  now,
}: {
  assessment: HomeAssessment;
  queueCount?: number;
  now: Date;
}) {
  const urgency = getAssessmentUrgency(assessment.dueDate, now);

  return (
    <li
      className={`rounded-xl border border-line bg-surface p-4 text-ink shadow-sm transition-shadow duration-200 hover:shadow-md ${assessmentUrgencyCardClass(urgency)}`}
    >
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex flex-wrap items-center gap-2">
          <AssessmentTypeBadge type={assessment.type} />
          <AssessmentStatusBadge status={assessment.status} />
        </div>
        {queueCount !== undefined ? (
          <StatusBadge label={`${queueCount} TO GRADE`} tone="ready" />
        ) : null}
      </div>
      <Link
        href={`/teacher/assessments/${assessment.id}/submissions`}
        className="mt-3 block break-words font-semibold tracking-tight text-ink underline-offset-2 hover:underline"
      >
        {assessment.title}
      </Link>
      <p className="mt-1 text-sm text-ink-secondary">
        {assessment.className} · {assessment.subjectName}
      </p>
      <div className="mt-3 flex flex-wrap items-center justify-between gap-2">
        <span className="text-sm text-ink-muted">
          <AssessmentDueDate dueDate={assessment.dueDate} />
        </span>
        <AssessmentUrgencyBadge urgency={urgency} />
      </div>
    </li>
  );
}

function SectionHeading({
  title,
  description,
  action,
}: {
  title: string;
  description: string;
  action?: ReactNode;
}) {
  return (
    <div className="mb-4 flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 className="text-lg font-semibold tracking-tight text-ink">{title}</h2>
        <p className="text-sm text-ink-secondary">{description}</p>
      </div>
      {action}
    </div>
  );
}

export default async function TeacherHomePage() {
  const now = new Date();
  const supabase = await createClient();
  const teacherId = await getSignedInTeacherId(supabase);
  const [teacherName, courses, hasAnyAssignment] = await Promise.all([
    teacherFullName(supabase),
    getTeacherCourses(supabase),
    teacherHasAnyAssignment(supabase, teacherId),
  ]);
  const noCoursesMessage = hasAnyAssignment
    ? "You are assigned to a class, but no course exists yet for that class and subject. Ask your School Admin to create a Course, or use Academic → Courses as an admin."
    : NO_CLASSES_ASSIGNED_MESSAGE;
  const assignedClassNames = [
    ...new Set(courses.map((course) => course.class_name)),
  ];
  const [recentLessons, assessments, announcements] = await Promise.all([
    getTeacherLessons(supabase, { teacherId, limit: 5 }),
    recentAssessments(supabase, courses),
    getAnnouncements(supabase, { role: "teacher", limit: 3 }),
  ]);
  const publishedAssessments = assessments.filter(
    (assessment) => assessment.status === "published",
  );
  const assignmentAssessments = publishedAssessments.filter(
    (assessment) => assessment.type === "assignment",
  );
  const pendingSubmissionCounts = await getTeacherPendingSubmissionCounts(
    supabase,
    assignmentAssessments.map((assessment) => assessment.id),
  );
  const gradingQueue = (
    await Promise.all(
      publishedAssessments.map(async (assessment) => {
        const queueCount =
          assessment.type === "assignment"
            ? (pendingSubmissionCounts[assessment.id] ?? 0)
            : (await getRosterForGradeEntry(supabase, assessment.id)).filter(
                (student) => !student.releasedAt,
              ).length;
        return { assessment, queueCount };
      }),
    )
  )
    .filter(({ queueCount }) => queueCount > 0)
    .sort((left, right) => compareDueDate(left.assessment, right.assessment));
  const urgencyOrder = { overdue: 0, "due-soon": 1, upcoming: 2 } as const;
  const upcomingAssignments = [...assignmentAssessments].sort((left, right) => {
    const urgencyDifference =
      urgencyOrder[getAssessmentUrgency(left.dueDate, now)] -
      urgencyOrder[getAssessmentUrgency(right.dueDate, now)];
    return urgencyDifference || compareDueDate(left, right);
  });

  return (
    <main className="min-w-0 flex-1">
      <header className="border-b border-line bg-surface px-4 py-4 lg:px-8">
        <div className="flex items-center justify-between gap-3">
          <div className="flex min-w-0 items-center gap-3">
            <span className="h-8 w-1 shrink-0 rounded-full bg-brand-primary" aria-hidden />
            <div className="min-w-0">
              <p className="text-xs font-medium uppercase tracking-wide text-ink-muted">Teacher Home</p>
              <h1 className="mt-1 break-words text-xl font-semibold tracking-tight text-ink md:text-2xl">
                {greetingFor(teacherName, now)}
              </h1>
              {assignedClassNames.length > 0 ? (
                <p className="mt-1 text-sm font-medium text-ink-secondary">
                  {assignedClassNames.join(", ")}
                </p>
              ) : null}
              <p className="mt-1 text-sm text-ink-secondary">{formatToday(now)}</p>
            </div>
          </div>
          <ProfileSettingsLink />
        </div>
      </header>

      <div className="space-y-8 p-4 lg:p-8">
        <section>
          <SectionHeading
            title="Notices"
            description="Announcements for teachers and the whole school."
          />
          {announcements.length === 0 ? (
            <p className="text-sm text-ink-secondary">No notices yet.</p>
          ) : (
            <div className="grid grid-cols-1 gap-3 md:grid-cols-3">
              {announcements.map((announcement) => (
                <AnnouncementCard
                  key={announcement.id}
                  category={announcement.category}
                  title={announcement.title}
                  description={announcement.description}
                />
              ))}
            </div>
          )}
        </section>

        <section>
          <SectionHeading
            title="My Classes"
            description="Classes and subjects assigned to you."
            action={
              <Link href="/teacher/lessons" className={buttonSecondary}>
                View lessons
              </Link>
            }
          />

          {courses.length === 0 ? (
            <EmptyState icon={Inbox} title={noCoursesMessage} />
          ) : (
            <div className="grid grid-cols-1 gap-4 md:grid-cols-3">
              {courses.map((course) => (
                <ClassCard
                  key={course.id}
                  name={course.class_name}
                  subject={course.subject_name}
                  studentCountLabel={course.term_name}
                  href={`/teacher/lessons?class=${course.class_id}`}
                />
              ))}
            </div>
          )}
        </section>

        <section>
          <SectionHeading
            title="Grading Queue"
            description="Published assessments with work still waiting for a grade."
          />
          {courses.length === 0 ? (
            <EmptyState icon={Inbox} title={noCoursesMessage} />
          ) : gradingQueue.length === 0 ? (
            <EmptyState icon={CheckCheck} title="No work is waiting to be graded." />
          ) : (
            <ul className="grid gap-3 md:grid-cols-2">
              {gradingQueue.map(({ assessment, queueCount }) => (
                <DashboardAssessmentCard
                  key={assessment.id}
                  assessment={assessment}
                  queueCount={queueCount}
                  now={now}
                />
              ))}
            </ul>
          )}
        </section>

        <section>
          <SectionHeading
            title="Upcoming Assignments"
            description="Published assignments, with overdue and approaching due dates highlighted."
          />
          {courses.length === 0 ? (
            <EmptyState icon={Inbox} title={noCoursesMessage} />
          ) : upcomingAssignments.length === 0 ? (
            <EmptyState icon={ClipboardList} title="No upcoming assignments." />
          ) : (
            <ul className="grid gap-3 md:grid-cols-2">
              {upcomingAssignments.map((assessment) => (
                <DashboardAssessmentCard
                  key={assessment.id}
                  assessment={assessment}
                  now={now}
                />
              ))}
            </ul>
          )}
        </section>

        <section>
          <SectionHeading
            title="Recent Lessons"
            description="The latest lessons on your courses."
            action={
              <Link href="/teacher/lessons/new" className={buttonSecondary}>
                Create Lesson
              </Link>
            }
          />

          {courses.length === 0 ? (
            <EmptyState icon={Inbox} title={noCoursesMessage} />
          ) : recentLessons.length === 0 ? (
            <EmptyState icon={Inbox} title="No lessons yet." />
          ) : (
            <>
              <ul className="grid gap-3 md:hidden">
                {recentLessons.map((lesson) => (
                  <li key={lesson.id} className={`${surfaceCard} p-4`}>
                    <div className="flex items-start justify-between gap-3">
                      <Link
                        href={`/teacher/lessons/${lesson.id}`}
                        className="font-semibold tracking-tight text-ink underline-offset-2 hover:underline"
                      >
                        {lesson.title}
                      </Link>
                      <TeacherStatusBadge status={lesson.status} />
                    </div>
                    <p className="mt-2 text-sm text-ink-secondary">
                      {lesson.class_name} · {lesson.subject_name}
                    </p>
                    <p className="mt-1 text-xs text-ink-muted">{formatUpdated(lesson.updated_at)}</p>
                  </li>
                ))}
              </ul>
              <div className="hidden md:block">
                <DataTable
                  columns={[
                    { key: "lesson", header: "Lesson" },
                    { key: "class", header: "Class" },
                    { key: "subject", header: "Subject" },
                    { key: "updated", header: "Updated" },
                    { key: "status", header: "Status" },
                  ]}
                  rows={recentLessons.map((lesson) => ({
                    id: lesson.id,
                    cells: [
                      <Link
                        key="title"
                        href={`/teacher/lessons/${lesson.id}`}
                        className="font-medium text-ink underline-offset-2 hover:underline"
                      >
                        {lesson.title}
                      </Link>,
                      lesson.class_name,
                      lesson.subject_name,
                      formatUpdated(lesson.updated_at),
                      <TeacherStatusBadge key="status" status={lesson.status} />,
                    ],
                  }))}
                />
              </div>
            </>
          )}
        </section>

        <section>
          <SectionHeading
            title="Assessments"
            description="Assessments on your courses. Open one to grade it."
          />

          {courses.length === 0 ? (
            <EmptyState icon={Inbox} title={noCoursesMessage} />
          ) : assessments.length === 0 ? (
            <EmptyState icon={ClipboardList} title="No assessments yet." />
          ) : (
            <>
              <ul className="grid gap-3 md:hidden">
                {assessments.map((assessment) => (
                  <li key={assessment.id} className={`${surfaceCard} p-4`}>
                    <div className="flex items-start justify-between gap-3">
                      <Link
                        href={`/teacher/assessments/${assessment.id}/submissions`}
                        className="font-semibold tracking-tight text-ink underline-offset-2 hover:underline"
                      >
                        {assessment.title}
                      </Link>
                      <TeacherStatusBadge status={assessment.status} />
                    </div>
                    <p className="mt-2 text-sm text-ink-secondary">
                      {assessment.className} · {assessment.subjectName}
                    </p>
                    <p className="mt-1 text-xs text-ink-muted">{formatDue(assessment.dueDate)}</p>
                  </li>
                ))}
              </ul>
              <div className="hidden md:block">
                <DataTable
                  columns={[
                    { key: "title", header: "Assessment" },
                    { key: "class", header: "Class" },
                    { key: "subject", header: "Subject" },
                    { key: "due", header: "Due" },
                    { key: "status", header: "Status" },
                  ]}
                  rows={assessments.map((assessment) => ({
                    id: assessment.id,
                    cells: [
                      <Link
                        key="title"
                        href={`/teacher/assessments/${assessment.id}/submissions`}
                        className="font-medium text-ink underline-offset-2 hover:underline"
                      >
                        {assessment.title}
                      </Link>,
                      assessment.className,
                      assessment.subjectName,
                      formatDue(assessment.dueDate),
                      <TeacherStatusBadge key="status" status={assessment.status} />,
                    ],
                  }))}
                />
              </div>
            </>
          )}
        </section>
      </div>
    </main>
  );
}
