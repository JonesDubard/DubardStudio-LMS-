/**
 * Copying a lesson into another term (US-052). Pure helpers, so they can be unit tested.
 */

export type CopyTarget = { termId: string } | { courseId: string };

/** The message to show for an error from duplicate_lesson() (0045). Returns null when it is not one of ours. */
export function copyDbMessage(error: { message: string; code?: string }): string | null {
  const text = error.message.toLowerCase();
  if (text.includes("lesson_not_found")) return "The lesson was not found.";
  if (text.includes("no_course_in_term")) {
    return "This class and subject has no course in that term yet. Ask your school admin to set it up.";
  }
  if (text.includes("not_assigned")) return "You can only copy a lesson into a course you are assigned to.";
  if (text.includes("not_teacher")) return "Only teachers can copy lessons.";
  if (text.includes("invalid_input")) return "Choose the term to copy the lesson into.";
  if (text.includes("copied_from_lesson_id")) return "That change is not allowed.";
  return null;
}

/** The arguments for the duplicate_lesson() call. A bare string is a course id (the older call shape). */
export function copyArguments(
  lessonId: string,
  target: string | CopyTarget,
): { p_lesson_id: string; p_term_id: string | null; p_course_id: string | null } {
  if (typeof target === "string") return { p_lesson_id: lessonId, p_term_id: null, p_course_id: target };
  if ("termId" in target) return { p_lesson_id: lessonId, p_term_id: target.termId, p_course_id: null };
  return { p_lesson_id: lessonId, p_term_id: null, p_course_id: target.courseId };
}

export type FileRemoval = {
  /** Result of deleting one files row: the paths it removed, and the database error if any. */
  deleted: { storage_path: string }[] | null;
  errorCode?: string;
  errorMessage?: string;
};

/**
 * Decides what to do after trying to delete one file row.
 *  - "remove": the row is gone, so remove the stored object
 *  - "keep": another material (a copy of the lesson) still uses the file, or the row is not the caller's: leave the object
 *  - "error": a real failure
 */
export function fileRemovalOutcome(result: FileRemoval): { kind: "remove"; path: string } | { kind: "keep" } | { kind: "error"; message: string } {
  if (result.errorCode === "23503") return { kind: "keep" };
  if (result.errorMessage) return { kind: "error", message: result.errorMessage };
  const row = result.deleted?.[0];
  if (!row) return { kind: "keep" };
  return { kind: "remove", path: row.storage_path };
}