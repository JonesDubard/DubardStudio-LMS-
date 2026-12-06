import type { Metadata } from "next";
import { OfflineLibrary } from "@/components/student/OfflineLibrary";
import { PageHeader } from "@/components/shared/PageHeader";

export const metadata: Metadata = {
  title: "Offline Library",
};

export default function ParentOfflinePage() {
  return (
    <>
      <PageHeader
        variant="section"
        eyebrow="Parent"
        title="Offline Library"
        backHref="/parent/library"
        backLabel="Back to Library"
      />
      <p className="mx-auto w-full max-w-3xl px-4 pt-4 text-xs text-ink-muted md:px-8">
        Lessons you save offline are stored on this device under your parent
        account.
      </p>
      <OfflineLibrary allowedRole="parent" />
    </>
  );
}
