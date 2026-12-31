import type { Metadata } from "next";
import Link from "next/link";
import { LessonCheckEditor } from "@/components/teacher/LessonCheckEditor";
import { LessonEditorForm } from "@/components/teacher/LessonEditorForm";
import { TeacherStatusBadge } from "@/components/teacher/TeacherStatusBadge";
import { buttonPrimary, buttonSecondary } from "@/lib/ui/styles";
import { LESSON_CHECK_PRACTICE_NOTE } from "@/lib/lessons/check-copy";
import {
  attemptsLabel,
  bestScoreLabel,
  lessonCheckStatusLabel,
  viewedLabel,
} from "@/lib/lessons/progress";
import {
  getTeacherLessonCheck,
  getTeacherLessonCheckProgress,
} from "@/lib/queries/lesson-checks";
import {
  getLessonById,
  getLessonMaterials,
  getSignedInTeacherId,
  getTeacherCourses,
} from "@/lib/queries/lessons";
import { NO_CLASSES_ASSIGNED_MESSAGE } from "@/lib/teacher/messages";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = {
  title: "Lesson",
};

type LessonPageProps = {
  params: Promise<{ lessonId: string }>;
};

export default async function LessonPage({ params }: LessonPageProps) {
  const { lessonId } = await params;
  const supabase = await createClient();
  const [courses, lesson, materials, teacherId] = await Promise.all([
    getTeacherCourses(supabase),
    getLessonById(supabase, lessonId),
    getLessonMaterials(supabase, lessonId),
    getSignedInTeacherId(supabase),
  ]);
  const course = lesson
    ? courses.find((row) => row.id === lesson.course_id)
    : undefined;
  const lessonCheck =
    course && lesson ? await getTeacherLessonCheck(supabase, lesson.id) : null;
  const studentProgress =
    course && lesson
      ? await getTeacherLessonCheckProgress(supabase, lesson.id)
      : [];

  return (
    <main className="min-w-0 flex-1">
      <header className="border-b border-line bg-surface px-4 py-5 lg:px-8 lg:py-6">
        <p className="text-xs font-medium text-ink-muted">Lessons / Lesson</p>
        <div className="mt-1 flex flex-wrap items-start justify-between gap-4">
          <div className="min-w-0">
            <h1 className="break-words text-xl font-semibold tracking-tight md:text-2xl">
              {course && lesson ? lesson.title : "Lesson"}
            </h1>
            <p className="text-sm text-ink-secondary">
              {course
                ? `${course.class_name} · ${course.subject_name}`
                : "This lesson is not on a course assigned to you."}
            </p>
          </div>
          <div className="flex flex-wrap items-center gap-3">
            <Link href="/teacher/lessons" className={buttonSecondary}>
              All Lessons
            </Link>
            {course && lesson ? (
              <Link
                href={`/teacher/lessons/${lesson.id}/reuse`}
                className={buttonSecondary}
              >
                Duplicate
              </Link>
            ) : null}
            {course && lesson ? (
              <Link
                href={`/teacher/lessons/${lesson.id}/assessments/new`}
                className={buttonPrimary}
              >
                Create Assessment
              </Link>
            ) : null}
            {course && lesson ? (
              <TeacherStatusBadge status={lesson.status} />
            ) : null}
          </div>
        </div>
      </header>

      <div className="max-w-5xl p-4 lg:p-8">
        {courses.length === 0 ? (
          <p className="border border-line bg-surface px-4 py-6 text-sm">
            {NO_CLASSES_ASSIGNED_MESSAGE}
          </p>
        ) : !lesson || !course ? (
          <p className="border border-line bg-surface px-4 py-6 text-sm">
            This lesson is not available.
          </p>
        ) : (
          <>
            <LessonEditorForm
              key={`${lesson.updated_at}-${materials.map((item) => item.id).join()}`}
              mode="edit"
              lesson={lesson}
              course={course}
              materials={materials}
            />
            {lessonCheck ? (
              <LessonCheckEditor
                key={`${lesson.id}-${lessonCheck.checkId ?? "none"}-${lessonCheck.questions.length}-${lessonCheck.locked}`}
                lessonId={lesson.id}
                initial={lessonCheck}
                canManage={lesson.created_by === teacherId}
              />
            ) : null}

            <section className="mt-8 space-y-3">
              <h2 className="text-base font-semibold tracking-tight">
                Student progress
              </h2>
              <p className="text-sm text-ink-secondary">{LESSON_CHECK_PRACTICE_NOTE}</p>
              {studentProgress.length === 0 ? (
                <p className="border border-line bg-surface px-4 py-6 text-sm">
                  No enrolled students for this lesson yet.
                </p>
              ) : (
                <div className="overflow-x-auto border border-line bg-surface">
                  <table className="w-full min-w-[40rem] text-sm">
                    <thead>
                      <tr className="border-b border-line text-left text-xs uppercase tracking-wider text-ink-muted">
                        <th className="px-4 py-3 font-semibold">Student</th>
                        <th className="px-4 py-3 font-semibold">Viewed</th>
                        <th className="px-4 py-3 font-semibold">Viewed at</th>
                        <th className="px-4 py-3 font-semibold">Attempts</th>
                        <th className="px-4 py-3 font-semibold">Best score %</th>
                        <th className="px-4 py-3 font-semibold">Status</th>
                      </tr>
                    </thead>
                    <tbody>
                      {studentProgress.map((row) => (
                        <tr key={row.studentId} className="border-b border-line">
                          <td className="px-4 py-3">{row.studentName}</td>
                          <td className="px-4 py-3">{viewedLabel(row.viewed)}</td>
                          <td className="px-4 py-3">
                            {row.viewedAt
                              ? new Date(row.viewedAt).toLocaleString()
                              : ""}
                          </td>
                          <td className="px-4 py-3">
                            {attemptsLabel(row.attemptsUsed, row.hasCheck)}
                          </td>
                          <td className="px-4 py-3">
                            {bestScoreLabel(row.bestScorePercent)}
                          </td>
                          <td className="px-4 py-3">
                            {lessonCheckStatusLabel(row.status)}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
            </section>
          </>
        )}
      </div>
    </main>
  );
}
