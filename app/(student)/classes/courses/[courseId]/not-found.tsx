import { BookOpen } from "lucide-react";
import { EmptyState } from "@/components/shared/EmptyState";
import { PrimaryButton } from "@/components/shared/PrimaryButton";

export default function CourseNotFound() {
  return (
    <main className="px-4 py-8 md:px-8">
      <EmptyState
        icon={BookOpen}
        title="Course not found"
        description="This course is not one of your classes, or it no longer exists."
        action={<PrimaryButton href="/classes">Back to Classes</PrimaryButton>}
      />
    </main>
  );
}
