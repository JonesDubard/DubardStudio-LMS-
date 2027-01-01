/**
 * School Admin Lesson Check progress. Tenant comes from the session JWT.
 * Uses school_admin_lesson_check_progress only. Do not filter tenant_id here.
 */
import type { SupabaseClient } from "@supabase/supabase-js";
import {
  parseSchoolAdminProgress,
  type AdminProgressRow,
} from "@/lib/lessons/progress";

const UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export type ProgressFilters = {
  classId: string | null;
  subjectId: string | null;
  termId: string | null;
};

export function parseProgressFilters(input: {
  classId?: string;
  subjectId?: string;
  termId?: string;
}): ProgressFilters {
  return {
    classId: input.classId && UUID_PATTERN.test(input.classId) ? input.classId : null,
    subjectId:
      input.subjectId && UUID_PATTERN.test(input.subjectId) ? input.subjectId : null,
    termId: input.termId && UUID_PATTERN.test(input.termId) ? input.termId : null,
  };
}

export async function getSchoolAdminLessonCheckProgress(
  supabase: SupabaseClient,
  filters: ProgressFilters,
): Promise<AdminProgressRow[]> {
  const { data, error } = await supabase.rpc("school_admin_lesson_check_progress", {
    p_class_id: filters.classId,
    p_subject_id: filters.subjectId,
    p_term_id: filters.termId,
  });
  if (error) {
    throw new Error(`school_admin_lesson_check_progress: ${error.message}`);
  }
  return parseSchoolAdminProgress(data);
}
