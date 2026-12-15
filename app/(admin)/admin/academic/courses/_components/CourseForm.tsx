"use client";

import { zodResolver } from "@hookform/resolvers/zod";
import { useState } from "react";
import { useForm } from "react-hook-form";
import { createCourse, updateCourse } from "../actions";
import {
  courseNameSchema,
  courseSchema,
  type CourseInput,
  type CourseNameInput,
} from "@/lib/academic/schema";
import {
  FieldError,
  FormActions,
  ServerError,
  inputClass,
  labelClass,
} from "../../_components/FormControls";

export type CourseClassSubjectOption = {
  id: string;
  label: string;
  className: string;
  subjectName: string;
};

export type CourseTermOption = {
  id: string;
  label: string;
  name: string;
  isCurrent: boolean;
};

export function CourseForm({
  mode = "create",
  courseId,
  defaultName,
  classSubjects,
  terms,
  defaultClassSubjectId,
  defaultTermId,
  onDone,
}: {
  mode?: "create" | "edit";
  courseId?: string;
  defaultName?: string;
  classSubjects: CourseClassSubjectOption[];
  terms: CourseTermOption[];
  defaultClassSubjectId: string;
  defaultTermId: string;
  onDone: () => void;
}) {
  const [serverError, setServerError] = useState<string | null>(null);

  const createForm = useForm<CourseInput>({
    resolver: zodResolver(courseSchema),
    defaultValues: {
      classSubjectId: defaultClassSubjectId,
      termId: defaultTermId,
      name: "",
    },
  });

  const editForm = useForm<CourseNameInput>({
    resolver: zodResolver(courseNameSchema),
    defaultValues: {
      name: defaultName ?? "",
    },
  });

  const selectedClassSubject = classSubjects.find(
    (row) => row.id === createForm.watch("classSubjectId"),
  );
  const selectedTerm = terms.find((row) => row.id === createForm.watch("termId"));
  const suggestedName =
    selectedClassSubject && selectedTerm
      ? `${selectedClassSubject.className} ${selectedClassSubject.subjectName} (${selectedTerm.name})`
      : "";

  async function onCreate(values: CourseInput) {
    setServerError(null);
    const result = await createCourse(values);
    if (!result.ok) {
      setServerError(result.error);
      return;
    }
    onDone();
  }

  async function onEdit(values: CourseNameInput) {
    setServerError(null);
    const result = await updateCourse(courseId ?? "", values);
    if (!result.ok) {
      setServerError(result.error);
      return;
    }
    onDone();
  }

  if (mode === "edit") {
    return (
      <form
        onSubmit={editForm.handleSubmit(onEdit)}
        className="space-y-4"
        noValidate
      >
        <ServerError message={serverError} />
        <div>
          <label htmlFor="course-name-edit" className={labelClass}>
            Name
          </label>
          <input
            id="course-name-edit"
            className={inputClass}
            aria-invalid={editForm.formState.errors.name ? true : undefined}
            {...editForm.register("name")}
          />
          <FieldError message={editForm.formState.errors.name?.message} />
        </div>
        <FormActions
          pending={editForm.formState.isSubmitting}
          label="Save"
        />
      </form>
    );
  }

  return (
    <form
      onSubmit={createForm.handleSubmit(onCreate)}
      className="space-y-4"
      noValidate
    >
      <ServerError message={serverError} />
      {classSubjects.length === 0 ? (
        <p className="text-sm text-ink-secondary">
          Link a subject to a class before creating a course.
        </p>
      ) : null}
      {terms.length === 0 ? (
        <p className="text-sm text-ink-secondary">
          Create an academic year and term before creating a course.
        </p>
      ) : null}
      <div>
        <label htmlFor="course-class-subject" className={labelClass}>
          Class subject
        </label>
        <select
          id="course-class-subject"
          className={inputClass}
          aria-invalid={
            createForm.formState.errors.classSubjectId ? true : undefined
          }
          {...createForm.register("classSubjectId")}
        >
          <option value="">Select a class and subject</option>
          {classSubjects.map((row) => (
            <option key={row.id} value={row.id}>
              {row.label}
            </option>
          ))}
        </select>
        <FieldError
          message={createForm.formState.errors.classSubjectId?.message}
        />
      </div>
      <div>
        <label htmlFor="course-term" className={labelClass}>
          Term
        </label>
        <select
          id="course-term"
          className={inputClass}
          aria-invalid={createForm.formState.errors.termId ? true : undefined}
          {...createForm.register("termId")}
        >
          <option value="">Select a term</option>
          {terms.map((term) => (
            <option key={term.id} value={term.id}>
              {term.label}
            </option>
          ))}
        </select>
        <FieldError message={createForm.formState.errors.termId?.message} />
      </div>
      <div>
        <label htmlFor="course-name" className={labelClass}>
          Name (optional)
        </label>
        <input
          id="course-name"
          className={inputClass}
          placeholder={suggestedName}
          aria-invalid={createForm.formState.errors.name ? true : undefined}
          {...createForm.register("name")}
        />
        <p className="mt-1 text-xs text-ink-muted">
          {suggestedName
            ? `Suggested: ${suggestedName}`
            : "A name will be suggested from the class, subject, and term."}
        </p>
        <FieldError message={createForm.formState.errors.name?.message} />
      </div>
      <FormActions
        pending={createForm.formState.isSubmitting}
        label="Create course"
      />
    </form>
  );
}
