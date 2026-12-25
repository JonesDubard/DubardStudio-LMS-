import type { ReactNode } from "react";
import { OfflineIndicator } from "@/components/shared/OfflineIndicator";
import { RememberOfflineIdentity } from "@/components/shared/RememberOfflineIdentity";
import { SchoolMark } from "@/components/shared/SchoolMark";
import { ServiceWorkerRegister } from "@/components/shared/ServiceWorkerRegister";
import { BottomNav } from "@/components/student/BottomNav";
import { readShellBrand } from "@/lib/branding/shell";

export default async function StudentLayout({ children }: { children: ReactNode }) {
  const brand = await readShellBrand();
  const schoolName = brand.schoolName ?? "School";

  return (
    <div className="flex h-dvh min-w-0 overflow-hidden bg-canvas text-ink">
      <BottomNav schoolName={schoolName} logoUrl={brand.logoUrl} />
      <RememberOfflineIdentity allowedRole="student" />
      <ServiceWorkerRegister />
      <div className="min-h-0 min-w-0 flex-1 overflow-y-auto overflow-x-hidden pb-[calc(5rem+env(safe-area-inset-bottom))] md:pb-0">
        <header className="sticky top-0 z-20 flex items-center gap-3 border-b border-line bg-surface/95 px-4 py-2.5 backdrop-blur md:hidden">
          <SchoolMark src={brand.logoUrl} schoolName={schoolName} />
          <p className="min-w-0 truncate text-sm font-semibold tracking-tight text-ink">
            {schoolName}
          </p>
        </header>
        <OfflineIndicator />
        {children}
      </div>
    </div>
  );
}
