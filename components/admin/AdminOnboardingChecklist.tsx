import Link from "next/link";
import { Check, Circle } from "lucide-react";
import type { AdminOnboardingItem } from "@/lib/academic/onboarding-checklist";
import { buttonSecondary, surfaceCard } from "@/lib/ui/styles";

type AdminOnboardingChecklistProps = {
  items: AdminOnboardingItem[];
  completedCount: number;
  totalCount: number;
  nextStep: AdminOnboardingItem | null;
};

export function AdminOnboardingChecklist({
  items,
  completedCount,
  totalCount,
  nextStep,
}: AdminOnboardingChecklistProps) {
  return (
    <section className={`${surfaceCard} p-5`} aria-labelledby="onboarding-title">
      <div className="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
        <div>
          <h2 id="onboarding-title" className="text-lg font-semibold tracking-tight text-ink">
            Onboarding checklist
          </h2>
          <p className="mt-1 text-sm text-ink-secondary">
            Work through the setup steps to prepare your school for teaching and learning.
          </p>
        </div>
        <span className="shrink-0 rounded-full border border-line bg-surface-muted px-3 py-1.5 text-sm font-medium text-ink-secondary">
          {completedCount} of {totalCount} complete
        </span>
      </div>

      <ol className="mt-5 grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-4">
        {items.map((item, index) => (
          <li key={item.id}>
            <Link
              href={item.href}
              className={`block h-full rounded-lg border p-4 transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-ring ${
                item.complete
                  ? "border-success-border bg-success-subtle hover:border-success"
                  : "border-line bg-surface hover:border-brand-border hover:bg-surface-muted"
              }`}
              aria-label={`${index + 1}. ${item.title}: ${item.complete ? "Done" : "To do"}. ${item.description}`}
            >
              <span className="flex items-center justify-between gap-3">
                <span className="font-medium text-ink">
                  {index + 1}. {item.title}
                </span>
                <span className="inline-flex items-center gap-1.5 text-xs font-semibold text-ink-secondary">
                  {item.complete ? (
                    <Check size={15} strokeWidth={2} className="text-success" aria-hidden />
                  ) : (
                    <Circle size={15} strokeWidth={1.75} className="text-ink-disabled" aria-hidden />
                  )}
                  {item.complete ? "Done" : "To do"}
                </span>
              </span>
              <span className="mt-2 block text-sm text-ink-secondary">{item.description}</span>
            </Link>
          </li>
        ))}
      </ol>

      {nextStep ? (
        <div className="mt-5">
          <Link href={nextStep.href} className={buttonSecondary}>
            Continue setup: {nextStep.title}
          </Link>
        </div>
      ) : (
        <p className="mt-5 text-sm font-medium text-success">
          Your school has completed the onboarding steps.
        </p>
      )}
    </section>
  );
}
