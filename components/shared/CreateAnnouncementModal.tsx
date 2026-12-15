"use client";

import { useEffect, useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import { X } from "lucide-react";
import {
  createAnnouncement,
  updateAnnouncement,
} from "@/app/(admin)/admin/announcements/actions";
import { FormField } from "@/components/shared/FormField";
import { Input } from "@/components/shared/Input";
import { Textarea } from "@/components/shared/Textarea";
import type { AnnouncementAudience } from "@/lib/queries/announcements";
import {
  alertError,
  buttonPrimary,
  buttonSecondary,
  fieldControl,
} from "@/lib/ui/styles";

export type AnnouncementEditValues = {
  id: string;
  title: string;
  description: string;
  audience: AnnouncementAudience;
};

export function CreateAnnouncementModal({
  buttonLabel = "Create announcement",
  editing = null,
  onCloseEdit,
}: {
  buttonLabel?: string;
  editing?: AnnouncementEditValues | null;
  onCloseEdit?: () => void;
}) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const isEdit = Boolean(editing);
  const dialogOpen = isEdit || open;

  useEffect(() => {
    if (!dialogOpen) return;

    function closeOnEscape(event: KeyboardEvent) {
      if (event.key === "Escape" && !pending) {
        if (isEdit) onCloseEdit?.();
        else setOpen(false);
      }
    }

    window.addEventListener("keydown", closeOnEscape);
    return () => window.removeEventListener("keydown", closeOnEscape);
  }, [dialogOpen, pending, isEdit, onCloseEdit]);

  function close() {
    if (pending) return;
    setError(null);
    if (isEdit) onCloseEdit?.();
    else setOpen(false);
  }

  async function onSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError(null);
    setPending(true);
    const formData = new FormData(event.currentTarget);
    const result = isEdit && editing
      ? await updateAnnouncement(editing.id, formData)
      : await createAnnouncement(formData);
    setPending(false);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    close();
    router.refresh();
  }

  return (
    <>
      {!isEdit ? (
        <button
          type="button"
          className={`${buttonPrimary} shrink-0`}
          onClick={() => {
            setError(null);
            setOpen(true);
          }}
        >
          {buttonLabel}
        </button>
      ) : null}

      {dialogOpen ? (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-overlay p-4"
          onClick={(event) => {
            if (event.target === event.currentTarget) close();
          }}
        >
          <section
            role="dialog"
            aria-modal="true"
            aria-labelledby="announcement-dialog-title"
            className="max-h-[90vh] w-full max-w-lg overflow-y-auto rounded-lg border border-line bg-surface p-6 text-ink shadow-lift"
          >
            <div className="flex items-start justify-between gap-4">
              <div>
                <p className="text-xs font-medium uppercase tracking-wide text-ink-muted">
                  Notice Board
                </p>
                <h2
                  id="announcement-dialog-title"
                  className="mt-1 text-lg font-semibold tracking-tight"
                >
                  {isEdit ? "Edit announcement" : "Create Announcement"}
                </h2>
              </div>
              <button
                type="button"
                onClick={close}
                className={`${buttonSecondary} min-h-10 px-2.5`}
                aria-label="Close announcement dialog"
                disabled={pending}
              >
                <X size={18} aria-hidden />
              </button>
            </div>

            <form className="mt-5 space-y-4" onSubmit={onSubmit} key={editing?.id ?? "create"}>
              <FormField id="announcement-title" label="Title">
                <Input
                  id="announcement-title"
                  name="title"
                  placeholder="e.g. General Assembly"
                  autoFocus
                  required
                  disabled={pending}
                  defaultValue={editing?.title ?? ""}
                />
              </FormField>
              <FormField id="announcement-message" label="Message">
                <Textarea
                  id="announcement-message"
                  name="message"
                  placeholder="Write your announcement..."
                  rows={5}
                  required
                  disabled={pending}
                  defaultValue={editing?.description ?? ""}
                />
              </FormField>
              <FormField id="announcement-audience" label="Audience">
                <select
                  id="announcement-audience"
                  name="audience"
                  className={fieldControl}
                  defaultValue={editing?.audience ?? "all"}
                  disabled={pending}
                >
                  <option value="all">All School</option>
                  <option value="teachers">Teachers</option>
                  <option value="students">Students</option>
                  <option value="parents">Parents</option>
                </select>
              </FormField>

              {error ? (
                <p role="alert" className={alertError}>
                  {error}
                </p>
              ) : null}

              <div className="flex justify-end">
                <button
                  type="submit"
                  disabled={pending}
                  className={buttonPrimary}
                >
                  {pending
                    ? isEdit
                      ? "Saving…"
                      : "Publishing…"
                    : isEdit
                      ? "Save changes"
                      : "Publish announcement"}
                </button>
              </div>
            </form>
          </section>
        </div>
      ) : null}
    </>
  );
}
