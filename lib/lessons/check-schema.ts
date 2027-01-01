import { z } from "zod";

const promptField = z
  .string()
  .trim()
  .min(1, "Each question needs a prompt.")
  .max(1000, "A question prompt must be 1000 characters or fewer.");

const optionField = z
  .string()
  .trim()
  .min(1, "Each choice needs text.")
  .max(200, "A choice must be 200 characters or fewer.");

const acceptedAnswerField = z
  .string()
  .trim()
  .min(1, "Each accepted answer needs text.")
  .max(200, "An accepted answer must be 200 characters or fewer.");

export const lessonCheckMcqSchema = z.object({
  question_type: z.literal("mcq"),
  prompt: promptField,
  options: z
    .array(optionField)
    .min(2, "A multiple-choice question needs 2 to 6 choices.")
    .max(6, "A multiple-choice question needs 2 to 6 choices."),
  correct_option_index: z.number().int().min(0),
});

export const lessonCheckShortTextSchema = z.object({
  question_type: z.literal("short_text"),
  prompt: promptField,
  accepted_answers: z
    .array(acceptedAnswerField)
    .min(1, "A short-text question needs at least one accepted answer.")
    .max(10, "A short-text question can have at most 10 accepted answers."),
});

export const lessonCheckQuestionSchema = z.discriminatedUnion("question_type", [
  lessonCheckMcqSchema,
  lessonCheckShortTextSchema,
]);

export const saveLessonCheckSchema = z
  .object({
    lessonId: z.string().uuid("The lesson was not found."),
    questions: z
      .array(lessonCheckQuestionSchema)
      .min(1, "A Lesson Check needs 1 to 5 questions.")
      .max(5, "A Lesson Check needs 1 to 5 questions."),
  })
  .superRefine((value, ctx) => {
    value.questions.forEach((question, index) => {
      if (
        question.question_type === "mcq" &&
        question.correct_option_index >= question.options.length
      ) {
        ctx.addIssue({
          code: z.ZodIssueCode.custom,
          path: ["questions", index, "correct_option_index"],
          message: "Choose the correct choice.",
        });
      }
    });
  });

export type LessonCheckQuestionInput = z.infer<typeof lessonCheckQuestionSchema>;
export type SaveLessonCheckInput = z.infer<typeof saveLessonCheckSchema>;

export const MAX_LESSON_CHECK_QUESTIONS = 5;
export const MIN_MCQ_OPTIONS = 2;
export const MAX_MCQ_OPTIONS = 6;
