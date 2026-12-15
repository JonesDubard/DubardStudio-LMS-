/**
 * Read announcements through the caller's Supabase client.
 * RLS applies the JWT tenant_id. Audience is filtered here by persona role.
 */
import type { SupabaseClient } from "@supabase/supabase-js";

export type AnnouncementAudience = "all" | "teachers" | "students" | "parents";

export type AnnouncementViewerRole =
  | "school_admin"
  | "teacher"
  | "student"
  | "parent";

export type AnnouncementListItem = {
  id: string;
  category: string;
  title: string;
  description: string;
  audience: AnnouncementAudience;
  authorId: string;
  createdAt: string;
};

type AnnouncementRow = {
  id: string;
  title: string;
  content: string;
  audience: string;
  author_id: string;
  created_at: string;
};

const AUDIENCE_LABELS: Record<AnnouncementAudience, string> = {
  all: "All School",
  teachers: "Teachers",
  students: "Students",
  parents: "Parents",
};

const AUDIENCE_BY_ROLE: Record<
  Exclude<AnnouncementViewerRole, "school_admin">,
  AnnouncementAudience[]
> = {
  student: ["all", "students"],
  parent: ["all", "parents"],
  teacher: ["all", "teachers"],
};

function isAudience(value: string): value is AnnouncementAudience {
  return value === "all" || value === "teachers" || value === "students" || value === "parents";
}

function toListItem(row: AnnouncementRow): AnnouncementListItem {
  const audience = isAudience(row.audience) ? row.audience : "all";
  return {
    id: row.id,
    category: AUDIENCE_LABELS[audience],
    title: row.title,
    description: row.content,
    audience,
    authorId: row.author_id,
    createdAt: row.created_at,
  };
}

export async function getAnnouncements(
  supabase: SupabaseClient,
  options: {
    role: AnnouncementViewerRole;
    limit?: number;
    authorId?: string;
  },
): Promise<AnnouncementListItem[]> {
  let query = supabase
    .from("announcements")
    .select("id, title, content, audience, author_id, created_at")
    .order("created_at", { ascending: false });

  if (options.authorId) {
    query = query.eq("author_id", options.authorId);
  } else if (options.role !== "school_admin") {
    query = query.in("audience", AUDIENCE_BY_ROLE[options.role]);
  }

  if (options.limit !== undefined) {
    query = query.limit(options.limit);
  }

  const result = await query.returns<AnnouncementRow[]>();
  if (result.error) {
    throw new Error(`announcements: ${result.error.message}`);
  }

  return (result.data ?? []).map(toListItem);
}
