import { AlertCircle, Calendar, Clock } from "lucide-react";
import type { ParentAssignment, ParentGrade } from "@/lib/queries/parent";

type AssignmentUrgency = "overdue" | "due-soon" | "upcoming";

const assignmentUrgencyStyles: Record<
  AssignmentUrgency,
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

function assignmentUrgency(
  item: ParentAssignment,
  now: Date,
): AssignmentUrgency {
  if (item.status === "overdue") return "overdue";
  if (!item.dueDate) return "upcoming";
  const dueTime = new Date(item.dueDate).getTime();
  if (!Number.isFinite(dueTime)) return "upcoming";
  const remaining = dueTime - now.getTime();
  if (remaining < 0) return "overdue";
  return remaining <= 3 * 24 * 60 * 60 * 1000 ? "due-soon" : "upcoming";
}

function gradeTone(percentage: number) {
  if (percentage >= 80) {
    return {
      badge: "border-success-border bg-success-subtle text-success",
      bar: "bg-success",
    };
  }
  if (percentage >= 60) {
    return {
      badge: "border-warning-border bg-warning-subtle text-warning",
      bar: "bg-warning",
    };
  }
  return {
    badge: "border-danger-border bg-danger-subtle text-danger",
    bar: "bg-danger",
  };
}

export function AssignmentCards({ items }: { items: ParentAssignment[] }) {
  const now = new Date();

  return (
    <div className="grid grid-cols-1 gap-3 md:grid-cols-2">
      {items.map((item) => {
        const urgency = assignmentUrgency(item, now);
        const style = assignmentUrgencyStyles[urgency];
        const BadgeIcon = style.icon;

        return (
          <article
            key={item.id}
            className={`rounded-xl border border-line bg-surface p-4 text-ink shadow-sm transition-[border-color,box-shadow] duration-200 hover:border-line-strong hover:shadow-md ${style.card}`}
          >
            <div className="flex items-start justify-between gap-3">
              <div className="min-w-0">
                <p className="text-xs font-medium uppercase tracking-wide text-ink-muted">
                  {item.subjectName}
                </p>
                <h3 className="mt-1 break-words text-base font-semibold tracking-tight text-ink">
                  {item.title}
                </h3>
                <p className="mt-1 text-sm leading-6 text-ink-secondary">{item.dueLabel}</p>
              </div>
              <span
                className={`inline-flex shrink-0 items-center gap-1.5 rounded-full border px-2.5 py-1 text-[11px] font-semibold tracking-wide ${style.badge}`}
              >
                <BadgeIcon size={14} strokeWidth={2} aria-hidden />
                {style.label}
              </span>
            </div>
          </article>
        );
      })}
    </div>
  );
}

export function GradeCards({ items }: { items: ParentGrade[] }) {
  return (
    <div className="grid grid-cols-1 gap-3">
      {items.map((item) => {
        const percentage =
          item.score !== null && item.maxScore !== null && item.maxScore > 0
            ? Math.min(100, Math.max(0, Math.round((item.score / item.maxScore) * 100)))
            : null;
        const tone = percentage === null ? null : gradeTone(percentage);

        return (
          <article
            key={item.id}
            className="rounded-xl border border-line bg-surface p-5 text-ink shadow-sm"
          >
            <div className="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
              <div className="min-w-0">
                <p className="text-xs font-medium uppercase tracking-wide text-ink-muted">
                  {item.subjectName} · {item.className}
                </p>
                <h3 className="mt-1 break-words text-base font-semibold tracking-tight text-ink">
                  {item.title}
                </h3>
                <p className="mt-3 text-4xl font-bold tracking-tight text-ink">
                  {item.scoreLabel}
                </p>
              </div>
              {percentage !== null && tone ? (
                <span
                  className={`inline-flex w-fit items-center rounded-full border px-3 py-1 text-sm font-semibold ${tone.badge}`}
                >
                  {percentage}%
                </span>
              ) : null}
            </div>
            {percentage !== null && tone ? (
              <div
                className="mt-4 h-3 overflow-hidden rounded-full bg-surface-muted"
                role="progressbar"
                aria-label={`${item.title} score`}
                aria-valuemin={0}
                aria-valuemax={100}
                aria-valuenow={percentage}
              >
                <div
                  className={`h-full rounded-full transition-[width] duration-300 ${tone.bar}`}
                  style={{ width: `${percentage}%` }}
                />
              </div>
            ) : null}
            {item.feedback ? (
              <div className="mt-4 rounded-r-lg border-l-4 border-brand-primary bg-surface-muted p-4">
                <p className="text-xs font-semibold uppercase tracking-wide text-ink-muted">
                  Teacher feedback
                </p>
                <p className="mt-1 text-sm leading-6 text-ink-secondary">{item.feedback}</p>
              </div>
            ) : null}
          </article>
        );
      })}
    </div>
  );
}
