const focusRing =
  "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-ring focus-visible:ring-offset-2";

const interactive =
  `inline-flex min-h-10 items-center justify-center gap-2 rounded-xl text-sm font-bold tracking-tight transition-[color,background-color,border-color,box-shadow,transform] duration-200 ease-out disabled:cursor-not-allowed disabled:opacity-40 active:translate-y-px ${focusRing}`;

/** Dark navy primary (Brand DNA dark primary variant) — works with school overrides. */
export const buttonPrimary = `${interactive} border border-transparent bg-brand-primary px-4 py-2.5 text-white shadow-card hover:bg-brand-hover hover:shadow-lift active:bg-brand-active`;

export const buttonPrimaryCompact = `${interactive} border border-transparent bg-brand-primary px-3 py-2 text-white shadow-card hover:bg-brand-hover hover:shadow-lift active:bg-brand-active`;

/** Emerald accent CTA from Brand DNA (navy text on emerald). */
export const buttonAccent = `${interactive} border border-transparent bg-emeraldBrand px-4 py-2.5 text-product-navy shadow-card hover:bg-emeraldBrand-hover hover:shadow-emerald`;

export const buttonSecondary = `${interactive} border border-slate-200 bg-white px-4 py-2.5 font-semibold text-ink shadow-card hover:border-slate-300 hover:bg-slate-50`;

export const buttonOutline = `${interactive} border border-brand-border bg-surface px-4 py-2.5 font-semibold text-brand-primary hover:bg-brand-subtle`;

export const buttonGhost = `${interactive} border border-transparent bg-transparent px-3 py-2 font-semibold text-ink-secondary hover:bg-slate-50 hover:text-ink`;

export const buttonProduct = `${interactive} border border-transparent bg-product-navy px-4 py-2.5 text-white shadow-card hover:bg-product-navy/80`;

export const surfaceCard =
  "rounded-2xl border border-slate-200 bg-white text-ink shadow-card transition-[border-color,box-shadow] duration-200";

export const surfaceMuted = "rounded-2xl bg-surface-muted";

export const fieldLabel =
  "mb-1.5 block font-mono text-xs font-medium uppercase tracking-wider text-slate-400";

export const fieldHelper = "mt-1.5 text-[13px] leading-5 text-ink-secondary";

export const fieldError = "mt-1.5 text-[13px] leading-5 text-danger";

export const fieldControlBase =
  "rounded-xl border border-slate-200 bg-white px-4 py-3 text-sm text-slate-800 shadow-card transition-[border-color,box-shadow] duration-200 placeholder:text-slate-300 hover:border-slate-300 focus:border-transparent focus:outline-none focus:ring-2 focus:ring-emeraldBrand disabled:cursor-not-allowed disabled:bg-surface-disabled disabled:text-ink-disabled aria-[invalid=true]:border-danger aria-[invalid=true]:ring-2 aria-[invalid=true]:ring-danger-ring";

export const fieldControl = `w-full ${fieldControlBase}`;

export const alertError =
  "rounded-xl border border-danger-border bg-danger-subtle px-3 py-2 text-sm text-danger";

export const badgeBase =
  "inline-flex items-center rounded-full border px-2.5 py-0.5 text-xs font-semibold leading-5 tracking-wide";

export const tableHeaderCell =
  "px-4 py-3 text-left text-xs font-semibold uppercase tracking-wider text-slate-500";

export const tableBodyCell = "px-4 py-4 align-middle text-sm text-ink";

export const tableRow =
  "border-b border-slate-200 transition-colors duration-150 hover:bg-slate-50";

export const navLink =
  "flex min-h-11 min-w-11 items-center justify-center gap-3 rounded-xl px-2 py-2.5 text-sm text-ink-secondary transition-[color,background-color] duration-200 hover:bg-slate-50 hover:text-ink focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-ring lg:justify-start lg:px-3";

export const navLinkActive =
  "flex min-h-11 min-w-11 items-center justify-center gap-3 rounded-xl bg-brand-subtle px-2 py-2.5 text-sm font-semibold text-brand-primary focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-ring lg:justify-start lg:px-3";

export const navLabel = "sr-only lg:not-sr-only";

export const sideNavAside =
  "sticky top-0 flex h-screen w-20 shrink-0 flex-col border-r border-slate-200 bg-white px-2 py-4 lg:w-64 lg:px-4 lg:py-5";

/** Desktop rail inside a fixed-height shell. Hidden below the md breakpoint. */
export const desktopSideNav =
  "hidden h-full w-20 shrink-0 flex-col border-r border-slate-200 bg-white px-2 py-4 md:flex lg:w-64 lg:px-4 lg:py-5";

export const mobileDock =
  "fixed inset-x-0 bottom-0 z-10 border-t border-slate-200 bg-white/95 pb-[env(safe-area-inset-bottom)] shadow-dock backdrop-blur-md md:hidden";
