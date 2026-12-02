"use client";

import {
  Award,
  BookOpen,
  ClipboardList,
  Download,
  Home,
  Settings,
} from "lucide-react";
import Link from "next/link";
import { usePathname, useSearchParams } from "next/navigation";
import type { LucideIcon } from "lucide-react";
import { NavIconBadge } from "@/components/shared/NavIconBadge";
import { SchoolMark } from "@/components/shared/SchoolMark";
import { SignOutButton } from "@/components/shared/SignOutButton";
import {
  mobileDock,
  navLabel,
  navLink,
  navLinkActive,
  sideNavAside,
} from "@/lib/ui/styles";

const sideItems: {
  href: string;
  label: string;
  icon: LucideIcon;
}[] = [
  { href: "/parent/home", label: "Home", icon: Home },
  { href: "/parent/assignments", label: "Assignments", icon: ClipboardList },
  { href: "/parent/library", label: "Library", icon: BookOpen },
  { href: "/parent/offline", label: "Offline", icon: Download },
  { href: "/parent/grades", label: "Grades", icon: Award },
  { href: "/settings", label: "Settings", icon: Settings },
];

const dockHrefs = [
  "/parent/home",
  "/parent/assignments",
  "/parent/offline",
  "/parent/grades",
  "/parent/library",
];

export function ParentNav({
  schoolName = "School",
  logoUrl = null,
}: {
  schoolName?: string;
  logoUrl?: string | null;
}) {
  const pathname = usePathname();
  const child = useSearchParams().get("child");

  const dockClass =
    "flex min-h-16 flex-col items-center justify-center gap-1 px-1 text-xs font-medium transition-colors duration-200 motion-reduce:transition-none";

  function hrefFor(href: string) {
    return child ? `${href}?child=${encodeURIComponent(child)}` : href;
  }

  function isActive(href: string) {
    if (href === "/parent/home") return pathname === "/parent/home";
    if (href === "/parent/offline") {
      return pathname === "/parent/offline" || pathname.startsWith("/parent/offline/");
    }
    return pathname.startsWith(href);
  }

  const dockItems = sideItems.filter((item) => dockHrefs.includes(item.href));

  return (
    <>
      <aside className={`${sideNavAside} max-md:hidden`} aria-label="Parent">
        <div className="mb-6 flex flex-col items-center lg:mb-8 lg:items-start lg:px-2">
          <SchoolMark src={logoUrl} schoolName={schoolName} />
          <p className={`mt-3 text-xs font-medium text-ink-muted ${navLabel}`}>Parent</p>
        </div>
        <nav className="min-h-0 flex-1 space-y-1 overflow-y-auto">
          {sideItems.map((item) => {
            const active = isActive(item.href);
            return (
              <Link
                key={item.href}
                href={hrefFor(item.href)}
                className={active ? navLinkActive : navLink}
                title={item.label}
                aria-current={active ? "page" : undefined}
              >
                <NavIconBadge icon={item.icon} active={active} />
                <span className={navLabel}>{item.label}</span>
              </Link>
            );
          })}
        </nav>
        <div className="mt-4 shrink-0 border-t border-line pt-3">
          <SignOutButton />
        </div>
      </aside>

      <nav aria-label="Parent" className={mobileDock}>
        <div className="mx-auto grid w-full grid-cols-5">
          {dockItems.map((item) => {
            const active = isActive(item.href);
            const Icon = item.icon;
            return (
              <Link
                key={item.href}
                href={hrefFor(item.href)}
                aria-current={active ? "page" : undefined}
                className={
                  active
                    ? `${dockClass} font-semibold text-brand-primary focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-ring`
                    : `${dockClass} text-ink-muted hover:text-ink focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-ring`
                }
              >
                <span
                  className={`flex h-9 w-9 items-center justify-center rounded-full transition-colors ${
                    active
                      ? "bg-emeraldBrand/15 text-emeraldBrand"
                      : "text-ink-muted"
                  }`}
                >
                  <Icon size={18} strokeWidth={1.75} aria-hidden />
                </span>
                <span>{item.label}</span>
              </Link>
            );
          })}
        </div>
      </nav>
    </>
  );
}
