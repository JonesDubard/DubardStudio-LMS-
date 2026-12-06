// US-010.4: a Platform Admin reads which setup steps one school has done, skipped or still has to do.
//   POST { "tenant_id": "<school id>" }
//   200  { "tenant_id": "...", "onboarding_status": "not_started" | "in_progress" | "complete",
//          "steps": [ { "step": "branding" | "academic_setup" | "first_teacher_invited" | "first_lesson_published",
//                       "state": "done" | "skipped" | "to_do" }, ... ] }
// Built with adminHandler(): the caller must be an active Platform Admin, exactly one school is
// named, and every call, refused or not, writes an audit row (action tenant.view_setup).
// There is no list here (always the same four steps), so no paging.
// School Admins do not use this function: they call my_school_setup() / set_setup_step_skipped()
// from the app with their own token (see supabase/migrations/0020_school_setup_steps.sql).
import { adminHandler, HttpError } from "../_shared/admin.ts";

const STATES = ["done", "skipped", "to_do"] as const;

interface Report {
  tenant_id: string;
  onboarding_status: string;
  steps: { step: string; state: string }[];
}

function isReport(v: unknown): v is Report {
  const r = v as Report | null;
  return (
    !!r &&
    typeof r.tenant_id === "string" &&
    typeof r.onboarding_status === "string" &&
    Array.isArray(r.steps) &&
    r.steps.length === 4 &&
    r.steps.every((s) => typeof s?.step === "string" && (STATES as readonly string[]).includes(s.state))
  );
}

export const schoolSetup = (testDb?: Parameters<typeof adminHandler>[0]["db"]) =>
  adminHandler(
    { scope: "one_school", action: "tenant.view_setup", resourceType: "tenant", db: testDb },
    async ({ school }) => {
      const { data, error } = await school.rpc("school_setup_report");
      if (error) {
        if (String(error.message ?? "").includes("school_not_found")) throw new HttpError(404, "school_not_found");
        throw new Error(`school_setup_report failed: ${error.message}`);
      }
      if (!isReport(data)) throw new Error("school_setup_report returned an unexpected shape");

      const counts = { done: 0, skipped: 0, to_do: 0 };
      for (const s of data.steps) counts[s.state as keyof typeof counts]++;

      return {
        body: data,
        resourceId: school.tenantId,
        details: { onboarding_status: data.onboarding_status, ...counts },
      };
    },
  );