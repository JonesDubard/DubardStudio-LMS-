"use client";

import { useState } from "react";
import { Pencil, Trash2 } from "lucide-react";
import { useRouter } from "next/navigation";
import { deleteCourse } from "../actions";
import { DeleteConfirm } from "../../_components/DeleteConfirm";
import { Modal } from "../../_components/Modal";
import { AddCourseButton } from "./AddCourseButton";
import {
  CourseForm,
  type CourseClassSubjectOption,
  type CourseTermOption,
} from "./CourseForm";

export type CourseListItem = {
  id: string;
  name: string;
};

export type CourseGroup = {
  title: string;
  courses: CourseListItem[];
};

export function CoursesPanel({
  groups,
  classSubjects,
  terms,
}: {
  groups: CourseGroup[];
  classSubjects: CourseClassSubjectOption[];
  terms: CourseTermOption[];
}) {
  const router = useRouter();
  const [editing, setEditing] = useState<CourseListItem | null>(null);
  const [removing, setRemoving] = useState<CourseListItem | null>(null);
  const [deleteError, setDeleteError] = useState<string | null>(null);
  const [deletePending, setDeletePending] = useState(false);

  async function onDelete() {
    if (!removing) return;
    setDeletePending(true);
    setDeleteError(null);
    const result = await deleteCourse(removing.id);
    setDeletePending(false);
    if (!result.ok) {
      setDeleteError(result.error);
      return;
    }
    setRemoving(null);
    router.refresh();
  }

  return (
    <div className="space-y-4">
      <div className="flex justify-end">
        <AddCourseButton classSubjects={classSubjects} terms={terms} />
      </div>
      {groups.length === 0 ? (
        <p className="rounded-xl border border-line bg-surface p-6 text-sm text-ink-secondary">
          No courses yet. Link a subject to a class or add a course manually.
        </p>
      ) : (
        <div className="space-y-4">
          {groups.map((group) => (
            <section
              key={group.title}
              className="rounded-xl border border-line bg-surface p-5 shadow-sm"
            >
              <h2 className="font-semibold text-ink">{group.title}</h2>
              <ul className="mt-3 divide-y divide-line-subtle">
                {group.courses.map((course) => (
                  <li
                    key={course.id}
                    className="flex items-center justify-between gap-3 py-2 text-sm text-ink-secondary"
                  >
                    <span className="min-w-0 break-words text-ink">
                      {course.name}
                    </span>
                    <div className="flex shrink-0 items-center gap-1">
                      <button
                        type="button"
                        className="inline-flex h-9 w-9 items-center justify-center rounded-lg text-ink-muted transition-colors hover:bg-surface-muted hover:text-ink focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-ring"
                        onClick={() => setEditing(course)}
                        aria-label={`Edit ${course.name}`}
                        title="Edit"
                      >
                        <Pencil size={16} aria-hidden />
                      </button>
                      <button
                        type="button"
                        className="inline-flex h-9 w-9 items-center justify-center rounded-lg text-ink-muted transition-colors hover:bg-danger-subtle hover:text-danger focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-danger-border"
                        onClick={() => {
                          setDeleteError(null);
                          setRemoving(course);
                        }}
                        aria-label={`Delete ${course.name}`}
                        title="Delete"
                      >
                        <Trash2 size={16} aria-hidden />
                      </button>
                    </div>
                  </li>
                ))}
              </ul>
            </section>
          ))}
        </div>
      )}

      {editing ? (
        <Modal title={`Edit ${editing.name}`} onClose={() => setEditing(null)}>
          <CourseForm
            mode="edit"
            courseId={editing.id}
            defaultName={editing.name}
            classSubjects={classSubjects}
            terms={terms}
            defaultClassSubjectId=""
            defaultTermId=""
            onDone={() => {
              setEditing(null);
              router.refresh();
            }}
          />
        </Modal>
      ) : null}

      {removing ? (
        <Modal
          title={`Delete ${removing.name}`}
          onClose={() => {
            if (deletePending) return;
            setRemoving(null);
          }}
        >
          <DeleteConfirm
            name={removing.name}
            pending={deletePending}
            error={deleteError}
            onCancel={() => setRemoving(null)}
            onConfirm={onDelete}
          />
        </Modal>
      ) : null}
    </div>
  );
}
