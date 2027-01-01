import { NextResponse } from "next/server";
import { readAccessTokenClaims } from "@/lib/auth/claims";
import { buildLessonCheckProgressCsv } from "@/lib/lessons/progress";
import {
  getSchoolAdminLessonCheckProgress,
  parseProgressFilters,
} from "@/lib/queries/progress";
import { createClient } from "@/lib/supabase/server";

export async function GET(request: Request) {
  const supabase = await createClient();
  const { data: sessionData, error: sessionError } = await supabase.auth.getSession();
  if (sessionError) {
    return new NextResponse("Forbidden", { status: 403 });
  }
  const accessToken = sessionData.session?.access_token;
  if (!accessToken) {
    return new NextResponse("Forbidden", { status: 403 });
  }

  const claims = readAccessTokenClaims(accessToken);
  if (!claims.app_roles.includes("school_admin") || !claims.tenantId) {
    return new NextResponse("Forbidden", { status: 403 });
  }

  const url = new URL(request.url);
  const filters = parseProgressFilters({
    classId: url.searchParams.get("classId") ?? undefined,
    subjectId: url.searchParams.get("subjectId") ?? undefined,
    termId: url.searchParams.get("termId") ?? undefined,
  });

  try {
    const rows = await getSchoolAdminLessonCheckProgress(supabase, filters);
    const csv = buildLessonCheckProgressCsv(rows);
    return new NextResponse(csv, {
      status: 200,
      headers: {
        "Content-Type": "text/csv; charset=utf-8",
        "Content-Disposition": 'attachment; filename="lesson-check-progress.csv"',
        "Cache-Control": "no-store",
      },
    });
  } catch (error) {
    const message = error instanceof Error ? error.message : "";
    if (message.includes("not_school_admin")) {
      return new NextResponse("Forbidden", { status: 403 });
    }
    throw error;
  }
}
