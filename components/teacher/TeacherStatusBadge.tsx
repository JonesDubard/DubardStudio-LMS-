import { CheckCircle, Pencil } from "lucide-react";
import { StatusBadge } from "@/components/shared/StatusBadge";
import type { LessonStatus } from "@/lib/types/lessons";

export function TeacherStatusBadge({ status }: { status: LessonStatus }) {
  if (status === "published") {
    return (
      <span className="inline-flex items-center gap-1.5 rounded-md border border-green-200 bg-green-100 px-2 py-0.5 text-xs font-medium leading-5 text-green-700">
        <CheckCircle size={14} strokeWidth={2} aria-hidden />
        PUBLISHED
      </span>
    );
  }

  if (status === "draft") {
    return (
      <span className="inline-flex items-center gap-1.5 rounded-md border border-amber-200 bg-amber-100 px-2 py-0.5 text-xs font-medium leading-5 text-amber-700">
        <Pencil size={14} strokeWidth={2} aria-hidden />
        DRAFT
      </span>
    );
  }

  return <StatusBadge label="ARCHIVED" />;
}
