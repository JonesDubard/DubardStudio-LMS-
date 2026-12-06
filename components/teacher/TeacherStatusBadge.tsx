import { Archive, CheckCircle, Pencil } from "lucide-react";

export type PublishStatus = "draft" | "published" | "archived";

export function asPublishStatus(value: string): PublishStatus {
  if (value === "published" || value === "draft" || value === "archived") {
    return value;
  }
  return "draft";
}

export function TeacherStatusBadge({ status }: { status: PublishStatus }) {
  if (status === "published") {
    return (
      <span className="inline-flex items-center gap-1.5 rounded-full border border-success-border bg-success-subtle px-2.5 py-0.5 text-xs font-semibold tracking-wide text-product-navy">
        <CheckCircle size={14} strokeWidth={2} className="text-emeraldBrand" aria-hidden />
        PUBLISHED
      </span>
    );
  }

  if (status === "draft") {
    return (
      <span className="inline-flex items-center gap-1.5 rounded-full border border-slate-200 bg-slate-50 px-2.5 py-0.5 text-xs font-semibold tracking-wide text-slate-600">
        <Pencil size={14} strokeWidth={2} aria-hidden />
        DRAFT
      </span>
    );
  }

  return (
    <span className="inline-flex items-center gap-1.5 rounded-full border border-slate-200 bg-slate-100 px-2.5 py-0.5 text-xs font-semibold tracking-wide text-slate-500">
      <Archive size={14} strokeWidth={2} aria-hidden />
      ARCHIVED
    </span>
  );
}
