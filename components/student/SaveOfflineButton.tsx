"use client";

import { Download } from "lucide-react";
import { useEffect, useState } from "react";
import { openLessonMaterial } from "@/lib/queries/assessments";
import { readAccessTokenClaims } from "@/lib/auth/claims";
import {
  ensureOfflineDb,
  OFFLINE_CACHE_RESET_MESSAGE,
  peekOfflineCacheResetNotice,
  type SavedOfflineFile,
} from "@/lib/offline/db";
import {
  rememberOfflineIdentity,
  type OfflineAllowedRole,
} from "@/lib/offline/identity";
import { createClient } from "@/lib/supabase/client";
import { alertError, buttonPrimary } from "@/lib/ui/styles";

type OfflineMaterial = {
  id: string;
  kind: string;
  name?: string;
  externalUrl: string | null;
  downloadable: boolean;
};

export type { OfflineAllowedRole };

type SaveOfflineButtonProps = {
  tenantId: string;
  userId: string;
  allowedRole: OfflineAllowedRole;
  lesson: {
    id: string;
    title: string;
    description: string | null;
    materials: OfflineMaterial[];
  };
};

export function SaveOfflineButton({
  tenantId,
  userId,
  allowedRole,
  lesson,
}: SaveOfflineButtonProps) {
  const [status, setStatus] = useState<"ready" | "saving" | "saved">("ready");
  const [error, setError] = useState<string | null>(null);
  const [pdfWarning, setPdfWarning] = useState<string | null>(null);
  const fileCount = lesson.materials.filter(
    (material) => material.downloadable,
  ).length;

  useEffect(() => {
    let active = true;

    void ensureOfflineDb()
      .then(({ db, reset }) => {
        if (!active) return null;
        if (reset || peekOfflineCacheResetNotice()) {
          setPdfWarning(OFFLINE_CACHE_RESET_MESSAGE);
        }
        return db.saved_lessons.get([tenantId, userId, lesson.id]);
      })
      .then((savedLesson) => {
        if (active && savedLesson) {
          setStatus("saved");
          const savedFiles = savedLesson.files?.length ?? savedLesson.pdfUrls.length;
          if (fileCount > savedFiles) {
            setPdfWarning(
              "Lesson text is saved, but some files are not available offline.",
            );
          }
        }
      })
      .catch((cause: unknown) => {
        if (active) {
          setError(
            cause instanceof Error && cause.name === "UpgradeError"
              ? OFFLINE_CACHE_RESET_MESSAGE
              : "Could not check offline storage.",
          );
        }
      });

    return () => {
      active = false;
    };
  }, [lesson.id, fileCount, tenantId, userId]);

  async function saveOffline() {
    setError(null);
    setPdfWarning(null);
    setStatus("saving");
    let lessonSaved = false;

    try {
      const supabase = createClient();
      const { data: sessionData, error: sessionError } =
        await supabase.auth.getSession();
      if (sessionError) throw new Error(sessionError.message);

      const session = sessionData.session;
      const claims = session
        ? readAccessTokenClaims(session.access_token)
        : null;
      if (
        !session ||
        session.user.id !== userId ||
        claims?.tenantId !== tenantId ||
        !claims.app_roles.includes(allowedRole)
      ) {
        throw new Error(
          `Your ${allowedRole} session changed. Refresh and try again.`,
        );
      }
      const currentUserId = session.user.id;
      const currentTenantId = claims.tenantId;

      rememberOfflineIdentity({
        tenantId: currentTenantId,
        userId: currentUserId,
        role: allowedRole,
      });

      const fileMaterials = lesson.materials.filter(
        (material) => material.downloadable,
      );
      const description = lesson.description ?? "";
      const { db, reset } = await ensureOfflineDb();
      const cacheReset = reset || peekOfflineCacheResetNotice();
      if (cacheReset) setPdfWarning(OFFLINE_CACHE_RESET_MESSAGE);
      await db.saved_lessons.put({
        id: lesson.id,
        tenantId: currentTenantId,
        userId: currentUserId,
        title: lesson.title,
        description: lesson.description,
        htmlContent: description,
        pdfUrls: [],
        files: [],
        savedAt: new Date().toISOString(),
      });
      lessonSaved = true;
      setStatus("saved");

      if (fileMaterials.length === 0) return;

      let cache: Cache | null = null;
      try {
        if (typeof caches === "undefined") {
          throw new Error("Cache storage is not available in this browser.");
        }
        cache = await caches.open("pdf-cache");
      } catch (cause) {
        console.error("Could not open the offline file cache.", {
          lessonId: lesson.id,
          error: cause instanceof Error ? cause.message : "Unknown cache error",
        });
      }

      const cachedFiles: SavedOfflineFile[] = cache
        ? (
            await Promise.all(
              fileMaterials.map(async (material) => {
                try {
                  const result = await openLessonMaterial(material.id);
                  if (!result.ok) throw new Error(result.error);

                  const response = await fetch(result.url, {
                    cache: "no-store",
                    credentials: "omit",
                  });
                  if (!response.ok) {
                    throw new Error(`File request failed (${response.status}).`);
                  }

                  const cacheKey = `/__offline-pdf/${crypto.randomUUID()}`;
                  await cache.put(cacheKey, response.clone());
                  return {
                    url: cacheKey,
                    name: material.name?.trim() || result.name || "Saved file",
                    kind: material.kind,
                  };
                } catch (cause) {
                  console.error("Could not cache an offline lesson file.", {
                    lessonId: lesson.id,
                    materialId: material.id,
                    error:
                      cause instanceof Error
                        ? cause.message
                        : "Unknown file caching error",
                  });
                  return null;
                }
              }),
            )
          ).filter((file): file is SavedOfflineFile => file !== null)
        : [];

      const failedFileCount = fileMaterials.length - cachedFiles.length;
      try {
        await db.saved_lessons.update(
          [currentTenantId, currentUserId, lesson.id],
          {
            pdfUrls: cachedFiles
              .filter((file) => file.kind === "pdf")
              .map((file) => file.url),
            files: cachedFiles,
          },
        );
      } catch (cause) {
        console.error("Could not save cached file references.", {
          lessonId: lesson.id,
          error:
            cause instanceof Error
              ? cause.message
              : "Unknown IndexedDB error",
        });
        setPdfWarning(
          "Lesson text is saved, but offline file links could not be recorded.",
        );
        return;
      }
      if (failedFileCount > 0) {
        setPdfWarning(
          `Lesson text is saved, but ${failedFileCount} file${failedFileCount === 1 ? "" : "s"} could not be saved for offline use.`,
        );
      }
    } catch (cause) {
      if (lessonSaved) {
        setStatus("saved");
        setPdfWarning(
          "Lesson text is saved, but file caching could not be completed.",
        );
      } else {
        setStatus("ready");
        setError(
          cause instanceof Error &&
            (cause.name === "UpgradeError" ||
              cause.message.toLowerCase().includes("changing primary key"))
            ? OFFLINE_CACHE_RESET_MESSAGE
            : cause instanceof Error
              ? cause.message
              : "The lesson could not be saved offline.",
        );
      }
    }
  }

  return (
    <div className="flex flex-col items-start gap-2">
      <button
        type="button"
        disabled={status === "saving" || (status === "saved" && !pdfWarning)}
        onClick={() => void saveOffline()}
        className={`${buttonPrimary} w-full sm:w-auto`}
      >
        <Download size={16} aria-hidden />
        {status === "saving"
          ? "Saving..."
          : status === "saved"
            ? "Saved Offline"
            : "Save Offline"}
      </button>
      {error ? (
        <p role="alert" className={`${alertError} max-w-sm`}>
          {error}
        </p>
      ) : null}
      {pdfWarning ? (
        <p role="status" className="max-w-sm text-xs leading-5 text-amber-800">
          {pdfWarning}
        </p>
      ) : null}
    </div>
  );
}
