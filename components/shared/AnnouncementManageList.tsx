"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { Pencil, Trash2 } from "lucide-react";
import { deleteAnnouncement } from "@/app/(admin)/admin/announcements/actions";
import { AnnouncementCard } from "@/components/shared/AnnouncementCard";
import {
  CreateAnnouncementModal,
  type AnnouncementEditValues,
} from "@/components/shared/CreateAnnouncementModal";
import type { AnnouncementAudience } from "@/lib/queries/announcements";
import {
  alertError,
  buttonPrimary,
  buttonSecondary,
} from "@/lib/ui/styles";

export type ManageableAnnouncement = {
  id: string;
  category: string;
  title: string;
  description: string;
  audience: AnnouncementAudience;
  canManage: boolean;
};

export function AnnouncementManageList({
  announcements,
}: {
  announcements: ManageableAnnouncement[];
}) {
  const router = useRouter();
  const [editing, setEditing] = useState<AnnouncementEditValues | null>(null);
  const [removing, setRemoving] = useState<ManageableAnnouncement | null>(null);
  const [deleteError, setDeleteError] = useState<string | null>(null);
  const [deletePending, setDeletePending] = useState(false);

  async function onDelete() {
    if (!removing) return;
    setDeletePending(true);
    setDeleteError(null);
    const result = await deleteAnnouncement(removing.id);
    setDeletePending(false);
    if (!result.ok) {
      setDeleteError(result.error);
      return;
    }
    setRemoving(null);
    router.refresh();
  }

  if (announcements.length === 0) {
    return <p className="mt-4 text-sm text-ink-secondary">No notices yet.</p>;
  }

  return (
    <>
      <div className="mt-4 grid grid-cols-1 gap-3 md:grid-cols-2">
        {announcements.map((announcement) => (
          <div key={announcement.id} className="space-y-2">
            <AnnouncementCard
              category={announcement.category}
              title={announcement.title}
              description={announcement.description}
            />
            {announcement.canManage ? (
              <div className="flex items-center gap-1 px-1">
                <button
                  type="button"
                  className="inline-flex h-9 w-9 items-center justify-center rounded-lg text-ink-muted transition-colors hover:bg-surface-muted hover:text-ink focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-ring"
                  onClick={() =>
                    setEditing({
                      id: announcement.id,
                      title: announcement.title,
                      description: announcement.description,
                      audience: announcement.audience,
                    })
                  }
                  aria-label={`Edit ${announcement.title}`}
                  title="Edit"
                >
                  <Pencil size={16} aria-hidden />
                </button>
                <button
                  type="button"
                  className="inline-flex h-9 w-9 items-center justify-center rounded-lg text-ink-muted transition-colors hover:bg-danger-subtle hover:text-danger focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-danger-border"
                  onClick={() => {
                    setDeleteError(null);
                    setRemoving(announcement);
                  }}
                  aria-label={`Delete ${announcement.title}`}
                  title="Delete"
                >
                  <Trash2 size={16} aria-hidden />
                </button>
              </div>
            ) : null}
          </div>
        ))}
      </div>

      {editing ? (
        <CreateAnnouncementModal
          editing={editing}
          onCloseEdit={() => setEditing(null)}
        />
      ) : null}

      {removing ? (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-overlay p-4"
          onClick={(event) => {
            if (event.target === event.currentTarget && !deletePending) {
              setRemoving(null);
            }
          }}
        >
          <section
            role="dialog"
            aria-modal="true"
            aria-labelledby="delete-announcement-title"
            className="w-full max-w-md rounded-lg border border-line bg-surface p-6 text-ink shadow-lift"
          >
            <h2
              id="delete-announcement-title"
              className="text-lg font-semibold tracking-tight"
            >
              Delete announcement
            </h2>
            <p className="mt-2 text-sm text-ink-secondary">
              Are you sure? This removes &ldquo;{removing.title}&rdquo;.
            </p>
            {deleteError ? (
              <p role="alert" className={`mt-3 ${alertError}`}>
                {deleteError}
              </p>
            ) : null}
            <div className="mt-5 flex justify-end gap-3">
              <button
                type="button"
                className={buttonSecondary}
                disabled={deletePending}
                onClick={() => setRemoving(null)}
              >
                Cancel
              </button>
              <button
                type="button"
                className={buttonPrimary}
                disabled={deletePending}
                onClick={() => void onDelete()}
              >
                {deletePending ? "Removing…" : "Remove"}
              </button>
            </div>
          </section>
        </div>
      ) : null}
    </>
  );
}
