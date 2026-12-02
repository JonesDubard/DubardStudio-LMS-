import { AlertCircle, Calendar, Clock } from "lucide-react";
import { StatusBadge } from "@/components/shared/StatusBadge";
import type {
  AssessmentStatus,
  AssessmentType,
} from "@/lib/types/assessments";

export type AssessmentUrgency = "overdue" | "due-soon" | "upcoming";

const urgencyStyles: Record<
  AssessmentUrgency,
  { card: string; badge: string; label: string; icon: typeof AlertCircle }
> = {
  overdue: {
    card: "border-l-4 border-l-red-500",
    badge: "border-red-200 bg-red-100 text-red-700",
    label: "OVERDUE",
    icon: AlertCircle,
  },
  "due-soon": {
    card: "border-l-4 border-l-amber-500",
    badge: "border-amber-200 bg-amber-100 text-amber-700",
    label: "DUE SOON",
    icon: Clock,
  },
  upcoming: {
    card: "border-l-4 border-l-slate-300",
    badge: "border-slate-200 bg-slate-100 text-slate-700",
    label: "UPCOMING",
    icon: Calendar,
  },
};

const assessmentTypeStyles: Record<AssessmentType, string> = {
  assignment: "border-blue-200 bg-blue-100 text-blue-700",
  quiz: "border-purple-200 bg-purple-100 text-purple-700",
  test: "border-purple-200 bg-purple-100 text-purple-700",
  exam: "border-purple-200 bg-purple-100 text-purple-700",
};

export function getAssessmentUrgency(
  dueDate: string | null,
  now: Date = new Date(),
): AssessmentUrgency {
  if (!dueDate) return "upcoming";
  const dueTime = new Date(dueDate).getTime();
  if (!Number.isFinite(dueTime)) return "upcoming";
  const remaining = dueTime - now.getTime();
  if (remaining < 0) return "overdue";
  return remaining <= 3 * 24 * 60 * 60 * 1000 ? "due-soon" : "upcoming";
}

export function assessmentUrgencyCardClass(urgency: AssessmentUrgency): string {
  return urgencyStyles[urgency].card;
}

export function AssessmentUrgencyBadge({
  urgency,
}: {
  urgency: AssessmentUrgency;
}) {
  const style = urgencyStyles[urgency];
  const Icon = style.icon;

  return (
    <span
      className={`inline-flex shrink-0 items-center gap-1.5 rounded-full border px-2.5 py-1 text-[11px] font-semibold tracking-wide ${style.badge}`}
    >
      <Icon size={14} strokeWidth={2} aria-hidden />
      {style.label}
    </span>
  );
}

export function AssessmentTypeBadge({ type }: { type: AssessmentType }) {
  return (
    <span
      className={`inline-flex w-fit items-center rounded-full border px-2.5 py-1 text-[11px] font-semibold uppercase tracking-wide ${assessmentTypeStyles[type]}`}
    >
      {type}
    </span>
  );
}

export function AssessmentStatusBadge({ status }: { status: AssessmentStatus }) {
  return (
    <StatusBadge
      label={status.toUpperCase()}
      tone={status === "published" ? "submitted" : undefined}
    />
  );
}

export function AssessmentDueDate({ dueDate }: { dueDate: string | null }) {
  if (!dueDate) return <span>No due date</span>;
  const date = new Date(dueDate);
  const label = Number.isNaN(date.getTime())
    ? dueDate
    : new Intl.DateTimeFormat("en-GB", {
        day: "numeric",
        month: "short",
        year: "numeric",
      }).format(date);

  return (
    <span className="inline-flex items-center gap-1.5">
      <Calendar size={14} strokeWidth={1.75} aria-hidden />
      {label}
    </span>
  );
}
