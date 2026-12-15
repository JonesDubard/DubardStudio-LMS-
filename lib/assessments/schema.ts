import { z } from "zod";
import { ASSESSMENT_TYPES } from "@/lib/types/assessments";

export const createAssessmentSchema = z
  .object({
    lessonId: z.string().uuid("Choose a lesson."),
    title: z.string().trim().min(1, "Title is required.").max(200),
    type: z.enum(ASSESSMENT_TYPES),
    dueDate: z.string(),
    maxScore: z.string(),
    instructions: z.string().max(2000, "Instructions must be 2000 characters or fewer.").optional(),
    publish: z.boolean(),
  })
  .superRefine((value, ctx) => {
    if (value.type !== "assignment" && value.maxScore.trim() === "") {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        path: ["maxScore"],
        message: "Max score is required for a quiz, test, or exam.",
      });
    }
    if (value.maxScore.trim() !== "" && Number(value.maxScore) <= 0) {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        path: ["maxScore"],
        message: "Max score must be greater than 0.",
      });
    }
  });

export type CreateAssessmentInput = z.infer<typeof createAssessmentSchema>;

export const updateAssessmentSchema = z
  .object({
    title: z.string().trim().min(1, "Title is required.").max(200),
    dueDate: z.string(),
    maxScore: z.string(),
    instructions: z
      .string()
      .max(2000, "Instructions must be 2000 characters or fewer.")
      .optional(),
    /** Existing type — used only to validate max_score rules; never written. */
    type: z.enum(ASSESSMENT_TYPES),
  })
  .superRefine((value, ctx) => {
    if (value.type !== "assignment" && value.maxScore.trim() === "") {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        path: ["maxScore"],
        message: "Max score is required for a quiz, test, or exam.",
      });
    }
    if (value.maxScore.trim() !== "" && Number(value.maxScore) <= 0) {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        path: ["maxScore"],
        message: "Max score must be greater than 0.",
      });
    }
  });

export type UpdateAssessmentInput = z.infer<typeof updateAssessmentSchema>;
