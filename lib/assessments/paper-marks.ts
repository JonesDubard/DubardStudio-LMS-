import type { GradeInput } from "@/lib/types/assessments";

/** One row for save_paper_marks() (0057). */
export type PaperMark = {
  student_id: string;
  score: number | null;
  feedback: string | null;
};

export type PaperMarksSaved = { saved: number; released: number; skipped: number };

const MAX_ROWS = 300;
const MAX_FEEDBACK = 2000;

function who(row: GradeInput): string {
  return row.studentName?.trim() || "a student";
}

/**
 * Checks the marks the teacher typed and builds the list for save_paper_marks().
 * Rows with no score and no feedback are left out. The database checks everything again.
 */
export function buildPaperMarks(
  rows: GradeInput[],
  maxScore: number | null,
  release: boolean,
): { ok: true; marks: PaperMark[] } | { ok: false; error: string } {
  const marks: PaperMark[] = [];
  const seen = new Set<string>();

  for (const row of rows) {
    const scoreText = row.score.trim();
    const feedback = row.feedback.trim();
    if (scoreText === "" && feedback === "") continue;

    if (seen.has(row.studentId)) {
      return { ok: false, error: `${who(row)} is listed twice.` };
    }
    seen.add(row.studentId);

    const score = scoreText === "" ? null : Number(scoreText);
    if (score !== null && (!Number.isFinite(score) || score < 0)) {
      return { ok: false, error: `Enter a score of 0 or more for ${who(row)}.` };
    }
    if (score !== null && maxScore !== null && score > maxScore) {
      return {
        ok: false,
        error: `The score for ${who(row)} is above the maximum of ${maxScore}.`,
      };
    }
    if (release && score === null) {
      return { ok: false, error: `Enter a score for ${who(row)} before releasing.` };
    }
    if (feedback.length > MAX_FEEDBACK) {
      return {
        ok: false,
        error: `Feedback for ${who(row)} must be ${MAX_FEEDBACK} characters or fewer.`,
      };
    }
    marks.push({ student_id: row.studentId, score, feedback: feedback || null });
  }

  if (marks.length === 0) return { ok: false, error: "Enter at least one score." };
  if (marks.length > MAX_ROWS) {
    return { ok: false, error: `Save at most ${MAX_ROWS} students at a time.` };
  }
  return { ok: true, marks };
}

function detail(message: string): string {
  const rest = message.slice(message.indexOf(":") + 1).trim();
  return rest ? `${rest.charAt(0).toUpperCase()}${rest.slice(1)}.` : "";
}

/** A message for the teacher from a save_paper_marks() error. */
export function paperMarksError(message: string): string {
  const code = message.split(":", 1)[0]?.trim();
  switch (code) {
    case "above_max":
      return detail(message);
    case "invalid_score":
      return "Enter a score of 0 or more for every student.";
    case "score_required":
      return "Enter a score for every student before releasing.";
    case "not_enrolled":
      return "One of these students is not actively enrolled in this class. Reload the page and try again.";
    case "not_published":
      return "Publish this assessment before releasing marks.";
    case "archived":
      return "This assessment is archived, so marks can't be changed.";
    case "not_paper":
      return "Assignments are graded from each submission.";
    case "assessment_not_found":
      return "That assessment is not available.";
    case "not_teacher":
      return "Only a teacher of this school can record marks.";
    case "invalid_input":
      return detail(message) || "Check the marks and try again.";
    default:
      // Not one of ours: don't show database details to the teacher. saveGrades() logs it.
      return "The marks could not be saved. Try again.";
  }
}

/**
 * The message after a save: how many marks were saved (and released), how many students were left
 * empty, and a hint that feedback-only rows stay hidden until they get a score.
 */
export function paperMarksNotice(rows: GradeInput[], saved: number, release: boolean): string {
  const plural = (n: number, one: string, many: string) => `${n} ${n === 1 ? one : many}`;
  const parts = [`${plural(saved, "mark", "marks")} saved${release ? " and released" : ""}.`];

  const empty = rows.filter((row) => row.score.trim() === "" && row.feedback.trim() === "").length;
  if (empty > 0) {
    parts.push(`${plural(empty, "student was", "students were")} left empty and not saved.`);
  }

  if (!release) {
    const feedbackOnly = rows.filter(
      (row) => row.score.trim() === "" && row.feedback.trim() !== "",
    ).length;
    parts.push("Students and parents see marks once released.");
    if (feedbackOnly > 0) {
      parts.push(
        `${plural(feedbackOnly, "student has", "students have")} feedback but no score, so ${
          feedbackOnly === 1 ? "it" : "they"
        } can't be released until a score is added.`,
      );
    }
  }
  return parts.join(" ");
}

/** The counts save_paper_marks() returns. */
export function paperMarksSaved(data: unknown): PaperMarksSaved {
  const value = (data ?? {}) as Partial<Record<keyof PaperMarksSaved, unknown>>;
  const count = (n: unknown) => (typeof n === "number" && Number.isFinite(n) ? n : 0);
  return { saved: count(value.saved), released: count(value.released), skipped: count(value.skipped) };
}
