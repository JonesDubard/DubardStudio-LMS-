"use client";

import Link from "next/link";
import { Pencil } from "lucide-react";
import { DeleteLessonButton } from "@/components/teacher/DeleteLessonButton";

export function LessonRowActions({
  lessonId,
  lessonTitle,
}: {
  lessonId: string;
  lessonTitle: string;
}) {
  return (
    <div className="flex flex-nowrap items-center gap-1">
      <Link
        href={`/teacher/lessons/${lessonId}`}
        className="inline-flex h-9 w-9 items-center justify-center rounded-lg text-ink-muted transition-colors hover:bg-slate-100 hover:text-product-navy focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-ring"
        aria-label={`Edit ${lessonTitle}`}
        title="Edit"
      >
        <Pencil size={16} aria-hidden />
      </Link>
      <DeleteLessonButton lessonId={lessonId} lessonTitle={lessonTitle} />
    </div>
  );
}
