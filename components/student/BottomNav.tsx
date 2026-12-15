"use client";

import { Award, BookOpen, Download, Home, School, Settings } from "lucide-react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { NavIconBadge } from "@/components/shared/NavIconBadge";
import { SchoolMark } from "@/components/shared/SchoolMark";
import { SignOutButton } from "@/components/shared/SignOutButton";
import {
  desktopSideNav,
  mobileDock,
  navLabel,
  navLink,
  navLinkActive,
} from "@/lib/ui/styles";

const items = [
  {
    href: "/feed",
    label: "Home",
    icon: Home,
    active: (path: string) =>
      path === "/feed" ||
      path.startsWith("/lessons") ||
      path.startsWith("/assignments"),
  },
  {
    href: "/classes",
    label: "Classes",
    icon: School,
    active: (path: string) => path.startsWith("/classes"),
  },
  {
    href: "/library",
    label: "Library",
    icon: BookOpen,
    active: (path: string) => path.startsWith("/library"),
  },
  {
    href: "/offline",
    label: "Offline",
    icon: Download,
    active: (path: string) => path.startsWith("/offline"),
  },
  {
    href: "/grades",
    label: "Grades",
    icon: Award,
    active: (path: string) => path.startsWith("/grades"),
  },
  {
    href: "/settings",
    label: "Settings",
    icon: Settings,
    active: (path: string) => path.startsWith("/settings"),
  },
] as const;

export function BottomNav({
  schoolName = "School",
  logoUrl = null,
}: {
  schoolName?: string;
  logoUrl?: string | null;
}) {
  const pathname = usePathname();

  const dockClass =
    "flex min-h-16 flex-col items-center justify-center gap-1 px-1 text-xs font-medium transition-colors duration-200 motion-reduce:transition-none";

  return (
    <>
      <aside className={desktopSideNav} aria-label="Student">
        <div className="mb-6 flex flex-col items-center lg:mb-8 lg:items-start lg:px-2">
          <SchoolMark src={logoUrl} schoolName={schoolName} />
          <p className={`mt-3 text-xs font-medium text-ink-muted ${navLabel}`}>Student</p>
          <p className={`mt-0.5 max-w-full truncate text-sm font-semibold text-ink ${navLabel}`}>
            {schoolName}
          </p>
        </div>
        <nav className="min-h-0 flex-1 space-y-1 overflow-y-auto">
          {items.map((item) => {
            const active = item.active(pathname);
            const Icon = item.icon;
            return (
              <Link
                key={item.href}
                href={item.href}
                className={active ? navLinkActive : navLink}
                title={item.label}
                aria-current={active ? "page" : undefined}
              >
                <NavIconBadge icon={Icon} active={active} />
                <span className={navLabel}>{item.label}</span>
              </Link>
            );
          })}
        </nav>
        <div className="mt-4 shrink-0 border-t border-line pt-3">
          <SignOutButton />
        </div>
      </aside>

      <nav
        aria-label="Student"
        className={mobileDock}
      >
        <div className="mx-auto grid w-full grid-cols-6">
          {items.map((item) => {
            const active = item.active(pathname);
            const Icon = item.icon;
            return (
              <Link
                key={item.href}
                href={item.href}
                className={
                  active
                    ? `${dockClass} font-semibold text-brand-primary focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-ring`
                    : `${dockClass} text-ink-muted hover:text-ink focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-ring`
                }
                aria-current={active ? "page" : undefined}
              >
                <span
                  className={`flex h-9 w-9 items-center justify-center rounded-full transition-colors ${
                    active
                      ? "bg-brand-subtle text-brand-primary"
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
