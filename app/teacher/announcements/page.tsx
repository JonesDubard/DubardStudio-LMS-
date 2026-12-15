import type { Metadata } from "next";
import { Megaphone } from "lucide-react";
import { CreateAnnouncementModal } from "@/components/shared/CreateAnnouncementModal";
import { AnnouncementManageList } from "@/components/shared/AnnouncementManageList";
import { EmptyState } from "@/components/shared/EmptyState";
import { getAnnouncements } from "@/lib/queries/announcements";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = {
  title: "Announcements",
};

export default async function TeacherAnnouncementsPage() {
  const supabase = await createClient();
  const { data: userData } = await supabase.auth.getUser();
  const userId = userData.user?.id;
  const announcements = userId
    ? await getAnnouncements(supabase, {
        role: "teacher",
        authorId: userId,
      })
    : [];

  return (
    <main className="min-w-0 flex-1">
      <header className="border-b border-line bg-surface px-4 py-5 lg:px-8 lg:py-6">
        <div className="flex flex-col gap-4 sm:flex-row sm:items-start sm:justify-between">
          <div>
            <p className="text-xs font-medium text-ink-muted">Teacher</p>
            <h1 className="mt-1 break-words text-xl font-semibold tracking-tight md:text-2xl">
              Announcements
            </h1>
            <p className="mt-1 text-sm text-ink-secondary">
              Notices you have posted for the school.
            </p>
          </div>
          <CreateAnnouncementModal buttonLabel="New announcement" />
        </div>
      </header>

      <div className="p-4 lg:p-8">
        {announcements.length === 0 ? (
          <EmptyState
            icon={Megaphone}
            title="You have not posted any announcements yet."
          />
        ) : (
          <AnnouncementManageList
            announcements={announcements.map((announcement) => ({
              id: announcement.id,
              category: announcement.category,
              title: announcement.title,
              description: announcement.description,
              audience: announcement.audience,
              canManage: true,
            }))}
          />
        )}
      </div>
    </main>
  );
}
