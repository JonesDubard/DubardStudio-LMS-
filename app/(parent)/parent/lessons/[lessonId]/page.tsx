import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { LessonDownloadButton } from "@/components/student/LessonDownloadButton";
import { MaterialRow } from "@/components/student/MaterialRow";
import { SaveOfflineButton } from "@/components/student/SaveOfflineButton";
import { PageHeader } from "@/components/shared/PageHeader";
import { readAccessTokenClaims } from "@/lib/auth/claims";
import { LESSON_CHECK_PRACTICE_NOTE } from "@/lib/lessons/check-copy";
import {
  attemptsLabel,
  bestScoreLabel,
  lessonCheckStatusLabel,
  viewedLabel,
} from "@/lib/lessons/progress";
import { getParentChildProgress, getParentChildren } from "@/lib/queries/parent";
import { getLessonDetails } from "@/lib/queries/student";
import { createClient } from "@/lib/supabase/server";
import { buttonSecondary } from "@/lib/ui/styles";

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

export default async function ParentLessonPage({
  params,
  searchParams,
}: {
  params: Promise<{ lessonId: string }>;
  searchParams: Promise<{ child?: string }>;
}) {
  const { lessonId } = await params;
  const { child } = await searchParams;
  const supabase = await createClient();
  const lesson = await getLessonDetails(supabase, lessonId);
  if (!lesson) notFound();
  const { selected } = await getParentChildren(supabase, child);
  const progressRows = selected
    ? await getParentChildProgress(supabase, selected.id)
    : [];
  const progress = progressRows.find((row) => row.lessonId === lessonId) ?? null;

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
    claims.app_roles.includes("parent")
      ? { userId, tenantId: claims.tenantId }
      : null;

  const libraryHref = selected
    ? `/parent/library?child=${encodeURIComponent(selected.id)}`
    : "/parent/library";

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
        backHref={libraryHref}
        backLabel="Back to Library"
        action={
          offlineIdentity ? (
            <SaveOfflineButton
              tenantId={offlineIdentity.tenantId}
              userId={offlineIdentity.userId}
              allowedRole="parent"
              lesson={lesson}
            />
          ) : null
        }
      />

      <main className="mx-auto w-full max-w-2xl space-y-8 px-4 py-6 md:px-8 md:py-8">
        <p className="text-sm leading-6 text-ink-secondary">
          {formatPublished(lesson.publishedAt)}
        </p>

        {progress?.learningObjective || lesson.learningObjective ? (
          <section className="space-y-3">
            <h2 className="text-base font-semibold tracking-tight text-ink">
              Learning Objective
            </h2>
            <p className="whitespace-pre-wrap break-words text-base leading-8 text-ink">
              {progress?.learningObjective || lesson.learningObjective}
            </p>
          </section>
        ) : null}

        {progress?.keySummary || lesson.keySummary ? (
          <section className="space-y-3">
            <h2 className="text-base font-semibold tracking-tight text-ink">
              Key Summary
            </h2>
            <p className="whitespace-pre-wrap break-words text-base leading-8 text-ink">
              {progress?.keySummary || lesson.keySummary}
            </p>
          </section>
        ) : null}

        {progress ? (
          <section className="space-y-2">
            <h2 className="text-base font-semibold tracking-tight text-ink">
              Lesson Check progress
            </h2>
            <p className="text-sm text-ink-secondary">{LESSON_CHECK_PRACTICE_NOTE}</p>
            <p className="text-sm text-ink">
              Viewed {viewedLabel(progress.viewed)}
              {progress.viewedAt
                ? ` · ${new Date(progress.viewedAt).toLocaleString()}`
                : ""}
            </p>
            <p className="text-sm text-ink">
              Status {lessonCheckStatusLabel(progress.status)}
            </p>
            <p className="text-sm text-ink">
              Attempts {progress.hasCheck ? attemptsLabel(progress.attemptsUsed, true) : "—"}
            </p>
            <p className="text-sm text-ink">
              Best score{" "}
              {progress.hasCheck && progress.bestScorePercent !== null
                ? `${bestScoreLabel(progress.bestScorePercent)}%`
                : "—"}
            </p>
          </section>
        ) : null}

        <article>
          {paragraphs.length === 0 ? (
            <p className="text-base leading-8 text-ink-secondary">No description yet.</p>
          ) : (
            paragraphs.map((paragraph) => (
              <p
                key={paragraph}
                className="mt-5 break-words text-base leading-8 text-ink first:mt-0"
              >
                {paragraph}
              </p>
            ))
          )}
        </article>

        <section className="space-y-3">
          <h2 className="text-base font-semibold tracking-tight text-product-navy">
            Materials
          </h2>
          {lesson.materials.length === 0 ? (
            <p className="text-sm leading-6 text-ink-secondary">
              No materials on this lesson.
            </p>
          ) : (
            <div className="space-y-2">
              {lesson.materials.map((material) => {
                const size =
                  material.sizeBytes === null ? null : formatBytes(material.sizeBytes);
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

        <Link href={libraryHref} className={`${buttonSecondary} w-full sm:w-auto`}>
          Back to Library
        </Link>
      </main>
    </>
  );
}
