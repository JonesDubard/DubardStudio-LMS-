/**
 * Turns a database error into one plain sentence for the School Admin screens
 * (US-026.5 and US-026.7). The database rules in migration 0032 start their message with a
 * short code ("class_in_use: 10A still has 1 student ..."); the text after the code is
 * already written for people and is shown as it is.
 *
 * Anything this file does not know falls back to a short generic sentence. The raw database
 * text is never shown, because it can name tables and columns.
 */

export type DbErrorLike = {
  message: string;
  code?: string | null;
};

/** Codes raised by the rules in migration 0032. The text after "code: " is for people. */
const RULE_CODES = [
  "term_outside_year",
  "year_excludes_terms",
  "year_in_use",
  "term_in_use",
  "class_in_use",
  "subject_in_use",
  "class_subject_in_use",
  "course_in_use",
] as const;

/** Unique indexes and checks, by the name Postgres puts in its message. */
const CONSTRAINT_MESSAGES: Record<string, string> = {
  academic_years_tenant_name_key: "A year with this name already exists.",
  terms_year_name_key: "A term with this name already exists in this academic year.",
  terms_year_sequence_key: "Another term already has that position in this year. Try again.",
  classes_tenant_name_key: "A class with this name already exists.",
  subjects_tenant_name_key: "A subject with this name already exists.",
  class_subjects_class_id_subject_id_key: "This subject is already linked to that class.",
  courses_class_subject_term_key: "This class and subject already have a course in that term.",
  academic_years_one_current: "Only one academic year can be current. Use \"Mark as current\".",
  terms_one_current: "Only one term can be current. Use \"Mark as current\".",
  academic_years_valid_date_range: "The end date cannot be before the start date.",
  terms_valid_date_range: "The end date cannot be before the start date.",
};

const COLUMN_LABELS: Record<string, string> = {
  name: "Name",
  start_date: "Start date",
  end_date: "End date",
  academic_year_id: "Academic year",
  class_id: "Class",
  subject_id: "Subject",
  class_subject_id: "Class and subject",
  term_id: "Term",
};

function humanize(column: string): string {
  const text = column.replace(/_/g, " ").trim();
  return text.charAt(0).toUpperCase() + text.slice(1);
}

/**
 * The sentence for an error this file knows exactly: one of the rules from migration 0032
 * (its own text, which says what is in the way) or a unique rule / check by name.
 * Returns null for anything else, so a caller can still use its own wording for those.
 */
export function knownDbError(error: DbErrorLike): string | null {
  const message = error.message ?? "";

  for (const code of RULE_CODES) {
    if (message.startsWith(`${code}: `)) return message.slice(code.length + 2);
  }

  for (const [name, text] of Object.entries(CONSTRAINT_MESSAGES)) {
    if (message.includes(`"${name}"`)) return text;
  }

  return null;
}

export function friendlyDbError(
  error: DbErrorLike,
  fallback = "That could not be saved. Try again.",
): string {
  const message = error.message ?? "";

  const known = knownDbError(error);
  if (known) return known;

  if (error.code === "23502" || message.includes("violates not-null constraint")) {
    const column = /null value in column "([^"]+)"/.exec(message)?.[1];
    if (column) return `${COLUMN_LABELS[column] ?? humanize(column)} is required.`;
    return "A required field is missing.";
  }

  if (
    error.code === "42501" ||
    message.toLowerCase().includes("row-level security") ||
    message.toLowerCase().includes("permission denied")
  ) {
    return "You do not have access to that record. Only a school admin can change this.";
  }

  if (error.code === "23503") {
    return "That record is still in use, or it points at something that does not exist.";
  }

  return fallback;
}