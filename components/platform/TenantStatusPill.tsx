import { CheckCircle, Clock, MinusCircle } from "lucide-react";
import type { SubscriptionStatus } from "@/lib/platform/schools";
import { badgeBase } from "@/lib/ui/styles";

type TenantStatusPillProps = {
  status: SubscriptionStatus;
};

const statusClassName: Record<SubscriptionStatus, string> = {
  Trial: `${badgeBase} gap-1.5 border-amber-200 bg-amber-100 text-amber-700`,
  Active: `${badgeBase} gap-1.5 border-emerald-200 bg-emerald-100 text-emerald-700`,
  Suspended: `${badgeBase} gap-1.5 border-slate-200 bg-slate-100 text-slate-700`,
  Cancelled: `${badgeBase} border-line bg-surface-muted text-ink-muted line-through`,
};

const tenantAccentClassName: Record<SubscriptionStatus, string> = {
  Trial: "border-l-amber-400",
  Active: "border-l-emerald-500",
  Suspended: "border-l-slate-400",
  Cancelled: "border-l-line-strong",
};

const tenantAvatarClassName: Record<SubscriptionStatus, string> = {
  Trial: "bg-amber-100 text-amber-700",
  Active: "bg-emerald-100 text-emerald-700",
  Suspended: "bg-slate-100 text-slate-700",
  Cancelled: "bg-surface-muted text-ink-muted",
};

export function tenantAccentClass(status: SubscriptionStatus): string {
  return tenantAccentClassName[status];
}

export function tenantAvatarClass(status: SubscriptionStatus): string {
  return tenantAvatarClassName[status];
}

function PillIcon({ status }: { status: SubscriptionStatus }) {
  const iconClass = "size-3 shrink-0";
  if (status === "Active") {
    return <CheckCircle aria-hidden="true" className={iconClass} />;
  }
  if (status === "Trial") {
    return <Clock aria-hidden="true" className={iconClass} />;
  }
  if (status === "Suspended") {
    return <MinusCircle aria-hidden="true" className={iconClass} />;
  }
  return null;
}

export function TenantStatusPill({ status }: TenantStatusPillProps) {
  return (
    <span className={statusClassName[status]}>
      <PillIcon status={status} />
      {status}
    </span>
  );
}
