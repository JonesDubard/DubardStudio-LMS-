import type { CSSProperties, ReactNode } from "react";
import { MarketingFooter } from "@/components/marketing/MarketingFooter";
import { MarketingHeader } from "@/components/marketing/MarketingHeader";

/** Dubard Brand DNA defaults for the public marketing site. */
const marketingBrand = {
  "--brand-primary": "#002147",
  "--brand-secondary": "#50C878",
} as CSSProperties;

export function MarketingShell({ children }: { children: ReactNode }) {
  return (
    <div style={marketingBrand} className="min-h-screen overflow-x-hidden bg-canvas text-ink">
      <MarketingHeader />
      {children}
      <MarketingFooter />
    </div>
  );
}
