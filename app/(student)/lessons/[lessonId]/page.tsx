import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { LessonCheckPanel } from "@/components/student/LessonCheckPanel";
import { LessonDownloadButton } from "@/components/student/LessonDownloadButton";
import { MaterialRow } from "@/components/student/MaterialRow";
import { SaveOfflineButton } from "@/components/student/SaveOfflineButton";
import { PageHeader } from "@/components/shared/PageHeader";
import { readAccessTokenClaims } from "@/lib/auth/claims";
import {
  getLessonDetails,
  getStudentLessonAssessments,
} from "@/lib/queries/student";
import { recordStudentLessonView } from "@/lib/lessons/views";
import { getStudentLessonCheck } from "@/lib/queries/student-check";
import { createClient } from "@/lib/supabase/server";
import { buttonPrimary, buttonSecondary } from "@/lib/ui/styles";

export const metadata: Metadata = {
  title: "Lesson Viewer",
};

const outlineButtonClass = `${buttonSecondary} min-h-11 px-3 text-xs`;

function formatPublished(value: string | null): string {
  if (!value) return "Published";
  const formatted = new Intl.DateTimeFormat("en-US", {
    month: "short",
    day: "numeric",
  }).format(new Date(value));
  return `Published ${formatted}`;
}

function formatBytes(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${Math.round(bytes / 1024)} KB`;
  const megabytes = bytes / (1024 * 1024);
  return `${megabytes >= 10 ? Math.round(megabytes) : megabytes.toFixed(1)} MB`;
}

function kindLabel(kind: string): string {
  if (kind === "pdf") return "PDF";
  if (kind === "doc") return "Document";
  if (kind === "image") return "Image";
  if (kind === "external_video") return "External video";
  return "File";
}

export default async function LessonPage({
  params,
}: {
  params: Promise<{ lessonId: string }>;
}) {
  const { lessonId } = await params;
  const supabase = await createClient();
  const lesson = await getLessonDetails(supabase, lessonId);
  if (!lesson) notFound();
  await recordStudentLessonView(supabase, lessonId);
  const assessments = await getStudentLessonAssessments(supabase, lessonId);
  const lessonCheck = await getStudentLessonCheck(supabase, lessonId);

  const [{ data: userData, error: userError }, { data: sessionData, error: sessionError }] =
    await Promise.all([supabase.auth.getUser(), supabase.auth.getSession()]);
  if (userError) throw new Error(`auth: ${userError.message}`);
  if (sessionError) throw new Error(`session: ${sessionError.message}`);
  const accessToken = sessionData.session?.access_token;
  const claims = accessToken ? readAccessTokenClaims(accessToken) : null;
  const userId = userData.user?.id;
  const offlineIdentity =
    userId &&
    sessionData.session?.user.id === userId &&
    claims?.tenantId &&
    claims.app_roles.includes("student")
      ? { userId, tenantId: claims.tenantId }
      : null;

  const paragraphs = (lesson.description ?? "")
    .split(/\n\s*\n/)
    .map((paragraph) => paragraph.trim())
    .filter(Boolean);

  return (
    <>
      <PageHeader
        variant="section"
        eyebrow={`${lesson.className} · ${lesson.subjectName}`}
        title={lesson.title}
        backHref="/feed"
        backLabel="Back to Learning Feed"
        action={
          offlineIdentity ? (
            <SaveOfflineButton
              tenantId={offlineIdentity.tenantId}
              userId={offlineIdentity.userId}
              allowedRole="student"
              lesson={lesson}
            />
          ) : null
        }
      />

      <main className="mx-auto w-full max-w-2xl space-y-8 px-4 py-6 md:px-8 md:py-8">
        <p className="text-sm leading-6 text-ink-secondary">
          {formatPublished(lesson.publishedAt)}
        </p>

        <article>
          {paragraphs.length === 0 ? (
            <p className="text-base leading-8 text-ink-secondary">No description yet.</p>
          ) : (
            paragraphs.map((paragraph) => (
              <p key={paragraph} className="mt-5 break-words text-base leading-8 text-ink first:mt-0">
                {paragraph}
              </p>
            ))
          )}
        </article>

        <section className="space-y-3">
          <h2 className="text-base font-semibold tracking-tight text-ink">Materials</h2>
          {lesson.materials.length === 0 ? (
            <p className="text-sm leading-6 text-ink-secondary">No materials on this lesson.</p>
          ) : (
            <div className="space-y-2">
              {lesson.materials.map((material) => {
                const size = material.sizeBytes === null ? null : formatBytes(material.sizeBytes);
                const meta = [kindLabel(material.kind), size].filter(Boolean).join(" · ");
                return (
                  <MaterialRow
                    key={material.id}
                    title={material.name}
                    meta={meta}
                    action={
                      material.externalUrl ? (
                        <a
                          className={`inline-flex ${outlineButtonClass}`}
                          href={material.externalUrl}
                          rel="noreferrer"
                          target="_blank"
                        >
                          Watch
                        </a>
                      ) : material.downloadable ? (
                        <LessonDownloadButton materialId={material.id} />
                      ) : null
                    }
                  />
                );
              })}
            </div>
          )}
        </section>

        <section className="space-y-3">
          <h2 className="text-base font-semibold tracking-tight text-ink">Assessments</h2>
          {assessments.length === 0 ? (
            <p className="text-sm leading-6 text-ink-secondary">
              No published assessments for this lesson.
            </p>
          ) : (
            <div className="space-y-2">
              {assessments.map((assessment) => (
                <MaterialRow
                  key={assessment.id}
                  title={assessment.title}
                  meta={`${assessment.type} · ${assessment.dueLabel}`}
                  action={
                    <Link
                      href={`/assignments/${assessment.id}`}
                      className={`inline-flex ${buttonPrimary} min-h-11 px-3 text-xs`}
                    >
                      Open
                    </Link>
                  }
                />
              ))}
            </div>
          )}
        </section>

        {lesson.learningObjective ? (
          <section className="space-y-3">
            <h2 className="text-base font-semibold tracking-tight text-ink">
              Learning Objective
            </h2>
            <p className="whitespace-pre-wrap break-words text-base leading-8 text-ink">
              {lesson.learningObjective}
            </p>
          </section>
        ) : null}

        {lesson.keySummary ? (
          <section className="space-y-3">
            <h2 className="text-base font-semibold tracking-tight text-ink">
              Key Summary
            </h2>
            <p className="whitespace-pre-wrap break-words text-base leading-8 text-ink">
              {lesson.keySummary}
            </p>
          </section>
        ) : null}

        {lessonCheck.ok && lessonCheck.check.has_check ? (
          <LessonCheckPanel
            lessonId={lessonId}
            initial={lessonCheck.check}
            loadError={null}
          />
        ) : !lessonCheck.ok ? (
          <LessonCheckPanel
            lessonId={lessonId}
            initial={null}
            loadError={lessonCheck.error}
          />
        ) : null}

        <Link href="/feed" className={`${buttonSecondary} w-full sm:w-auto`}>
          Back to Learning Feed
        </Link>
      </main>
    </>
  );
}
