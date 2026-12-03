import type { ReactNode } from "react";
import { BookOpen } from "lucide-react";

type FeedCardProps = {
  eyebrow: string;
  title: string;
  meta: string;
  description?: string;
  badge?: ReactNode;
  showMark?: boolean;
  className?: string;
  children: ReactNode;
};

export function FeedCard({
  eyebrow,
  title,
  meta,
  description,
  badge,
  showMark = false,
  className = "",
  children,
}: FeedCardProps) {
  return (
    <article
      className={`flex h-full flex-col rounded-2xl border border-slate-200 bg-white p-5 text-ink shadow-card transition-[border-color,box-shadow] duration-200 hover:border-slate-300 hover:shadow-lift ${className}`.trim()}
    >
      <div className="mb-3 flex items-start justify-between gap-3">
        <div className="min-w-0">
          <p className="font-mono text-[10px] font-semibold uppercase tracking-[0.08em] text-slate-400">
            {eyebrow}
          </p>
          <h3 className="mt-1 break-words text-base font-bold tracking-tight text-product-navy">
            {title}
          </h3>
          <p className="mt-1 text-sm text-ink-secondary">{meta}</p>
        </div>

        {showMark ? (
          <div className="flex h-8 w-8 shrink-0 items-center justify-center rounded-xl bg-slate-50 text-slate-400">
            <BookOpen size={16} strokeWidth={1.75} aria-hidden />
          </div>
        ) : null}

        {badge}
      </div>

      {description ? (
        <p className="mb-3 line-clamp-3 text-sm leading-6 text-ink-secondary">{description}</p>
      ) : null}

      <div className="mt-auto">{children}</div>
    </article>
  );
}
