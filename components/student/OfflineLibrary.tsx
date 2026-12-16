"use client";

import { useEffect, useState } from "react";
import type { Session } from "@supabase/supabase-js";
import { Card } from "@/components/shared/Card";
import { readAccessTokenClaims } from "@/lib/auth/claims";
import {
  ensureOfflineDb,
  OFFLINE_CACHE_RESET_MESSAGE,
  peekOfflineCacheResetNotice,
  type SavedLesson,
  type SavedOfflineFile,
} from "@/lib/offline/db";
import {
  readOfflineIdentity,
  rememberOfflineIdentity,
  type OfflineAllowedRole,
} from "@/lib/offline/identity";
import { createClient } from "@/lib/supabase/client";
import { buttonSecondary } from "@/lib/ui/styles";

type OfflineLibraryProps = {
  allowedRole: OfflineAllowedRole;
};

export function OfflineLibrary({ allowedRole }: OfflineLibraryProps) {
  const [lessons, setLessons] = useState<SavedLesson[]>([]);
  const [expandedLessonId, setExpandedLessonId] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let active = true;
    let requestId = 0;
    let sessionResolved = false;
    const supabase = createClient();

    async function readForSession(session: Session | null) {
      const currentRequestId = ++requestId;
      setLessons([]);
      setExpandedLessonId(null);
      setError(null);
      setLoading(true);

      try {
        const claims = session
          ? readAccessTokenClaims(session.access_token)
          : null;
        const remembered = session ? null : readOfflineIdentity(allowedRole);
        const tenantId = session
          ? (claims?.tenantId ?? null)
          : (remembered?.tenantId ?? null);
        const userId = session?.user.id ?? remembered?.userId ?? null;
        const roleOk = session
          ? Boolean(claims?.app_roles.includes(allowedRole))
          : Boolean(remembered);

        if (!tenantId || !userId || !roleOk) {
          if (active && currentRequestId === requestId) {
            if (session) {
              setError(
                `Sign in with a ${allowedRole} account to view offline lessons.`,
              );
            } else {
              setLessons([]);
            }
          }
          return;
        }

        if (session && claims?.tenantId && claims.app_roles.includes(allowedRole)) {
          rememberOfflineIdentity({
            tenantId: claims.tenantId,
            userId: session.user.id,
            role: allowedRole,
          });
        }

        const { db, reset } = await ensureOfflineDb();
        const savedLessons = await Promise.race([
          db.saved_lessons
            .where("[tenantId+userId]")
            .equals([tenantId, userId])
            .toArray(),
          new Promise<never>((_, reject) => {
            window.setTimeout(() => {
              reject(new Error("Saved lessons could not be read from this device."));
            }, 4000);
          }),
        ]);
        if (active && currentRequestId === requestId) {
          setLessons(savedLessons.sort((a, b) => b.savedAt.localeCompare(a.savedAt)));
          if (reset || peekOfflineCacheResetNotice()) {
            setError(OFFLINE_CACHE_RESET_MESSAGE);
          }
        }
      } catch (cause) {
        if (active && currentRequestId === requestId) {
          setError(
            cause instanceof Error &&
              (cause.name === "UpgradeError" ||
                cause.message.toLowerCase().includes("changing primary key"))
              ? OFFLINE_CACHE_RESET_MESSAGE
              : cause instanceof Error
                ? cause.message
                : "Saved lessons could not be read from this device.",
          );
        }
      } finally {
        if (active && currentRequestId === requestId) setLoading(false);
      }
    }

    const {
      data: { subscription },
    } = supabase.auth.onAuthStateChange((_event, session) => {
      void readForSession(session);
    });

    // Last-known identity is only a fallback after we know there is no session.
    // A signed-in user must never briefly see another account's cached lessons.
    const sessionTimeout = window.setTimeout(() => {
      if (active && !sessionResolved) void readForSession(null);
    }, 2500);

    void supabase.auth.getSession().then(({ data, error: sessionError }) => {
      sessionResolved = true;
      window.clearTimeout(sessionTimeout);
      if (!active) return;
      if (sessionError) {
        void readForSession(null);
        return;
      }
      void readForSession(data.session);
    });

    return () => {
      active = false;
      window.clearTimeout(sessionTimeout);
      subscription.unsubscribe();
    };
  }, [allowedRole]);

  return (
    <section className="mx-auto w-full max-w-3xl space-y-4 px-4 py-6 md:px-8 md:py-8">
      {loading ? (
        <p role="status" className="text-sm text-ink-secondary">
          Loading saved lessons from this device...
        </p>
      ) : null}
      {error ? (
        <p role="alert" className="rounded-lg border border-danger-border bg-danger-subtle px-4 py-3 text-sm text-danger">
          {error}
        </p>
      ) : null}
      {!loading && !error && lessons.length === 0 ? (
        <Card className="p-5">
          <h2 className="font-semibold text-ink">No saved lessons on this device.</h2>
          <p className="mt-1 text-sm leading-6 text-ink-secondary">
            Save a lesson while online and it will be available here on this device.
          </p>
        </Card>
      ) : null}
      {lessons.map((lesson) => {
        const expanded = expandedLessonId === lesson.id;
        const cachedFiles: SavedOfflineFile[] = (
          lesson.files?.length
            ? lesson.files
            : lesson.pdfUrls.map((url, index) => ({
                url,
                name: `PDF ${index + 1}`,
                kind: "pdf",
              }))
        ).filter((file) => file.url.startsWith("/__offline-pdf/"));
        return (
          <Card key={`${lesson.tenantId}:${lesson.userId}:${lesson.id}`} className="p-5">
            <p className="text-xs font-medium text-ink-muted">
              Saved {new Date(lesson.savedAt).toLocaleString()}
            </p>
            <h2 className="mt-1 break-words text-lg font-semibold tracking-tight text-ink">
              {lesson.title}
            </h2>
            {lesson.description ? (
              <p className="mt-2 line-clamp-3 whitespace-pre-wrap text-sm leading-6 text-ink-secondary">
                {lesson.description}
              </p>
            ) : null}
            <button
              type="button"
              aria-expanded={expanded}
              className={`${buttonSecondary} mt-4 w-full sm:w-auto`}
              onClick={() =>
                setExpandedLessonId(expanded ? null : lesson.id)
              }
            >
              {expanded ? "Close Lesson" : "Read Offline"}
            </button>
            {expanded ? (
              <div className="mt-4 border-t border-line pt-4">
                <p className="whitespace-pre-wrap text-sm leading-7 text-ink">
                  {lesson.htmlContent || "No text content was saved for this lesson."}
                </p>
                {cachedFiles.length > 0 ? (
                  <div className="mt-4">
                    <h3 className="text-sm font-semibold text-ink">Saved files</h3>
                    <ul className="mt-2 space-y-2">
                      {cachedFiles.map((file) => (
                        <li key={file.url}>
                          <a
                            href={file.url}
                            target="_blank"
                            rel="noopener noreferrer"
                            className="text-sm font-medium text-brand-primary underline underline-offset-2"
                          >
                            Open {file.name}
                          </a>
                        </li>
                      ))}
                    </ul>
                  </div>
                ) : null}
              </div>
            ) : null}
          </Card>
        );
      })}
    </section>
  );
}
