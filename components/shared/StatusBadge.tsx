import { AlertCircle, CheckCircle, Clock, MinusCircle } from "lucide-react";
import { badgeBase } from "@/lib/ui/styles";

const toneClass = {
  due: `${badgeBase} border-warning-border bg-warning-subtle text-warning`,
  dueOnLight: `${badgeBase} border-warning-border bg-surface text-warning`,
  submitted: `${badgeBase} border-success-border bg-success-subtle text-success`,
  ready: `${badgeBase} border-info-border bg-info-subtle text-info`,
} as const;

const statusClass = {
  ACTIVE: `${badgeBase} gap-1.5 border-emerald-200 bg-emerald-100 text-emerald-700`,
  PENDING: `${badgeBase} gap-1.5 border-amber-200 bg-amber-100 text-amber-700`,
  EXPIRED: `${badgeBase} gap-1.5 border-rose-200 bg-rose-100 text-rose-700`,
  SUSPENDED: `${badgeBase} gap-1.5 border-slate-200 bg-slate-100 text-slate-700`,
  FALLBACK: `${badgeBase} border-line bg-surface-muted text-ink-secondary`,
} as const;

type PeopleStatus = keyof typeof statusClass;

type StatusBadgeProps = {
  label: string;
  tone?: keyof typeof toneClass;
  className?: string;
};

function resolvePeopleStatus(label: string): PeopleStatus {
  const normalized = label.trim().toUpperCase();
  if (normalized === "ACTIVE") return "ACTIVE";
  if (normalized === "EXPIRED") return "EXPIRED";
  if (normalized === "SUSPENDED" || normalized === "REMOVED") return "SUSPENDED";
  if (
    normalized === "PENDING" ||
    normalized === "SENT" ||
    normalized === "NOT SENT" ||
    normalized === "INVITED"
  ) {
    return "PENDING";
  }
  return "FALLBACK";
}

function StatusIcon({ status }: { status: Exclude<PeopleStatus, "FALLBACK"> }) {
  const iconClass = "size-3 shrink-0";
  if (status === "ACTIVE") {
    return <CheckCircle aria-hidden="true" className={iconClass} />;
  }
  if (status === "PENDING") {
    return <Clock aria-hidden="true" className={iconClass} />;
  }
  if (status === "EXPIRED") {
    return <AlertCircle aria-hidden="true" className={iconClass} />;
  }
  return <MinusCircle aria-hidden="true" className={iconClass} />;
}

export function StatusBadge({
  label,
  tone,
  className,
}: StatusBadgeProps) {
  if (tone) {
    return <span className={toneClass[tone]}>{label}</span>;
  }
  if (className) {
    return <span className={className}>{label}</span>;
  }

  const status = resolvePeopleStatus(label);
  if (status === "FALLBACK") {
    return <span className={statusClass.FALLBACK}>{label}</span>;
  }

  return (
    <span className={statusClass[status]}>
      <StatusIcon status={status} />
      {label}
    </span>
  );
}
