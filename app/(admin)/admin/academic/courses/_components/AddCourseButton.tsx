"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { Modal } from "../../_components/Modal";
import { secondaryButtonClass } from "../../_components/FormControls";
import {
  CourseForm,
  type CourseClassSubjectOption,
  type CourseTermOption,
} from "./CourseForm";

export function AddCourseButton({
  classSubjects,
  terms,
}: {
  classSubjects: CourseClassSubjectOption[];
  terms: CourseTermOption[];
}) {
  const router = useRouter();
  const [open, setOpen] = useState(false);

  return (
    <>
      <button
        type="button"
        className={secondaryButtonClass}
        onClick={() => setOpen(true)}
      >
        Add course
      </button>
      {open ? (
        <Modal title="Add course" onClose={() => setOpen(false)}>
          <CourseForm
            classSubjects={classSubjects}
            terms={terms}
            defaultClassSubjectId={classSubjects[0]?.id ?? ""}
            defaultTermId={
              terms.find((term) => term.isCurrent)?.id ?? terms[0]?.id ?? ""
            }
            onDone={() => {
              setOpen(false);
              router.refresh();
            }}
          />
        </Modal>
      ) : null}
    </>
  );
}
