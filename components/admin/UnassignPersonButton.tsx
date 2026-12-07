"use client";

import { useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import { Modal } from "@/app/(admin)/admin/academic/_components/Modal";
import {
  alertError,
  buttonPrimary,
  buttonSecondary,
  fieldControl,
  fieldLabel,
} from "@/lib/ui/styles";

type UnassignResult = { ok: true } | { ok: false; error: string };

export function UnassignPersonButton({
  personId,
  personName,
  assignments,
  fieldName,
  unassign,
}: {
  personId: string;
  personName: string;
  assignments: { id: string; label: string }[];
  fieldName: string;
  unassign: (personId: string, optionId: string) => Promise<UnassignResult>;
}) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [optionId, setOptionId] = useState(assignments[0]?.id ?? "");
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);

  if (assignments.length === 0) return null;

  function close() {
    if (pending) return;
    setOpen(false);
  }

  async function onSubmit(event: FormEvent) {
    event.preventDefault();
    if (!optionId) return;
    setError(null);
    setPending(true);
    const result = await unassign(personId, optionId);
    setPending(false);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    setOpen(false);
    router.refresh();
  }

  return (
    <>
      <button
        type="button"
        className={buttonSecondary}
        onClick={() => {
          setError(null);
          setOptionId(assignments[0]?.id ?? "");
          setOpen(true);
        }}
      >
        Unassign
      </button>
      {open ? (
        <Modal title={`Unassign ${personName}`} onClose={close}>
          <form onSubmit={(event) => void onSubmit(event)} className="space-y-4">
            {error ? (
              <p role="alert" className={alertError}>
                {error}
              </p>
            ) : null}
            <div>
              <label className={fieldLabel} htmlFor={`unassign-${personId}`}>
                {fieldName}
              </label>
              <select
                id={`unassign-${personId}`}
                className={fieldControl}
                value={optionId}
                onChange={(event) => setOptionId(event.target.value)}
              >
                {assignments.map((assignment) => (
                  <option key={assignment.id} value={assignment.id}>
                    {assignment.label}
                  </option>
                ))}
              </select>
            </div>
            <button type="submit" className={buttonPrimary} disabled={pending || !optionId}>
              {pending ? "Removing..." : "Unassign"}
            </button>
          </form>
        </Modal>
      ) : null}
    </>
  );
}
