import type { SupabaseClient } from "@supabase/supabase-js";
import { readAccessTokenClaims } from "@/lib/auth/claims";

const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export type LessonActivityItem = {
  lessonId: string;
  title: string;
  className: string;
  subjectName: string;
  viewedAt: string;
};

/** Record that the signed-in student opened a published lesson. Failures are logged, not thrown. */
export async function recordStudentLessonView(
  supabase: SupabaseClient,
  lessonId: string,
): Promise<void> {
  if (!UUID_RE.test(lessonId)) return;

  const [{ data: userData }, { data: sessionData }] = await Promise.all([
    supabase.auth.getUser(),
    supabase.auth.getSession(),
  ]);
  const userId = userData.user?.id;
  const token = sessionData.session?.access_token;
  if (!userId || !token) return;

  const claims = readAccessTokenClaims(token);
  if (!claims.tenantId || !claims.app_roles.includes("student")) return;

  const { error } = await supabase.from("lesson_views").upsert(
    {
      tenant_id: claims.tenantId,
      student_id: userId,
      lesson_id: lessonId,
      viewed_at: new Date().toISOString(),
    },
    { onConflict: "student_id,lesson_id" },
  );
  if (error) {
    console.error("lesson_views upsert failed", error.message);
  }
}

export async function listChildLessonActivity(
  supabase: SupabaseClient,
  studentId: string,
  limit = 8,
): Promise<LessonActivityItem[]> {
  if (!UUID_RE.test(studentId)) return [];

  const viewsResult = await supabase
    .from("lesson_views")
    .select("lesson_id, viewed_at")
    .eq("student_id", studentId)
    .order("viewed_at", { ascending: false })
    .limit(limit)
    .returns<{ lesson_id: string; viewed_at: string }[]>();
  if (viewsResult.error) {
    const message = viewsResult.error.message;
    if (
      message.includes("lesson_views") &&
      (message.includes("schema cache") ||
        message.includes("does not exist") ||
        message.includes("Could not find"))
    ) {
      console.error("lesson_views unavailable", message);
      return [];
    }
    throw new Error(`lesson_views: ${message}`);
  }
  const views = viewsResult.data ?? [];
  if (views.length === 0) return [];

  const lessonIds = [...new Set(views.map((row) => row.lesson_id))];
  const lessonsResult = await supabase
    .from("lessons")
    .select("id, title, course_id")
    .in("id", lessonIds)
    .returns<{ id: string; title: string; course_id: string }[]>();
  if (lessonsResult.error) {
    throw new Error(`lessons: ${lessonsResult.error.message}`);
  }
  const lessons = lessonsResult.data ?? [];
  const lessonById = new Map(lessons.map((row) => [row.id, row]));

  const courseIds = [...new Set(lessons.map((row) => row.course_id))];
  const coursesResult =
    courseIds.length === 0
      ? { data: [], error: null }
      : await supabase
          .from("courses")
          .select("id, class_subject_id")
          .in("id", courseIds)
          .returns<{ id: string; class_subject_id: string }[]>();
  if (coursesResult.error) {
    throw new Error(`courses: ${coursesResult.error.message}`);
  }
  const courses = coursesResult.data ?? [];
  const classSubjectIds = [...new Set(courses.map((row) => row.class_subject_id))];
  const linksResult =
    classSubjectIds.length === 0
      ? { data: [], error: null }
      : await supabase
          .from("class_subjects")
          .select("id, class_id, subject_id")
          .in("id", classSubjectIds)
          .returns<{ id: string; class_id: string; subject_id: string }[]>();
  if (linksResult.error) {
    throw new Error(`class_subjects: ${linksResult.error.message}`);
  }
  const links = linksResult.data ?? [];
  const linkById = new Map(links.map((row) => [row.id, row]));

  const classIds = [...new Set(links.map((row) => row.class_id))];
  const subjectIds = [...new Set(links.map((row) => row.subject_id))];
  const [classesResult, subjectsResult] = await Promise.all([
    classIds.length === 0
      ? Promise.resolve({ data: [], error: null })
      : supabase
          .from("classes")
          .select("id, name")
          .in("id", classIds)
          .returns<{ id: string; name: string }[]>(),
    subjectIds.length === 0
      ? Promise.resolve({ data: [], error: null })
      : supabase
          .from("subjects")
          .select("id, name")
          .in("id", subjectIds)
          .returns<{ id: string; name: string }[]>(),
  ]);
  if (classesResult.error) throw new Error(`classes: ${classesResult.error.message}`);
  if (subjectsResult.error) {
    throw new Error(`subjects: ${subjectsResult.error.message}`);
  }
  const classNameById = new Map((classesResult.data ?? []).map((row) => [row.id, row.name]));
  const subjectNameById = new Map(
    (subjectsResult.data ?? []).map((row) => [row.id, row.name]),
  );
  const courseById = new Map(courses.map((row) => [row.id, row]));

  return views.flatMap((view) => {
    const lesson = lessonById.get(view.lesson_id);
    if (!lesson) return [];
    const course = courseById.get(lesson.course_id);
    const link = course ? linkById.get(course.class_subject_id) : undefined;
    return [
      {
        lessonId: lesson.id,
        title: lesson.title,
        className: (link && classNameById.get(link.class_id)) || "Class",
        subjectName: (link && subjectNameById.get(link.subject_id)) || "Subject",
        viewedAt: view.viewed_at,
      },
    ];
  });
}
