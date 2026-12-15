"use client";

import {
  BarChart3,
  BookOpen,
  CalendarCheck,
  CheckCheck,
  ClipboardList,
  Home,
  Megaphone,
  School,
  Settings,
} from "lucide-react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import type { LucideIcon } from "lucide-react";
import type { ReactNode } from "react";
import { MobileNavBar } from "@/components/shared/MobileNavDrawer";
import { NavIconBadge } from "@/components/shared/NavIconBadge";
import { PersonaShell } from "@/components/shared/PersonaShell";
import { SchoolMark } from "@/components/shared/SchoolMark";
import { SignOutButton } from "@/components/shared/SignOutButton";
import { desktopSideNav, navLabel, navLink, navLinkActive } from "@/lib/ui/styles";

const navItems: {
  label: string;
  href: string;
  icon: LucideIcon;
  match: (path: string) => boolean;
}[] = [
  {
    label: "Home",
    href: "/teacher/home",
    icon: Home,
    match: (path: string) => path === "/teacher/home",
  },
  {
    label: "Announcements",
    href: "/teacher/announcements",
    icon: Megaphone,
    match: (path: string) => path.startsWith("/teacher/announcements"),
  },
  {
    label: "Classes",
    href: "/teacher/classes",
    icon: School,
    match: (path: string) => path.startsWith("/teacher/classes"),
  },
  {
    label: "Lessons",
    href: "/teacher/lessons",
    icon: BookOpen,
    match: (path: string) => path.startsWith("/teacher/lessons"),
  },
  {
    label: "My Library",
    href: "/teacher/library",
    icon: BookOpen,
    match: (path: string) => path.startsWith("/teacher/library"),
  },
  {
    label: "Assignments",
    href: "/teacher/assignments",
    icon: ClipboardList,
    match: (path: string) =>
      path.startsWith("/teacher/assignments") && !path.includes("/submissions"),
  },
  {
    label: "Grading",
    href: "/teacher/grading",
    icon: CheckCheck,
    match: (path: string) =>
      path.startsWith("/teacher/grading") ||
      path.includes("/submissions") ||
      path.includes("/grade-entry"),
  },
  {
    label: "Attendance",
    href: "/teacher/attendance",
    icon: CalendarCheck,
    match: (path: string) => path.startsWith("/teacher/attendance"),
  },
  {
    label: "Reports",
    href: "/teacher/reports",
    icon: BarChart3,
    match: (path: string) => path.startsWith("/teacher/reports"),
  },
  {
    label: "Settings",
    href: "/teacher/settings",
    icon: Settings,
    match: (path: string) => path.startsWith("/teacher/settings"),
  },
];

type TeacherSideNavProps = {
  teacherName?: string;
  schoolName?: string;
  portalLabel?: string;
  logoUrl?: string | null;
  children: ReactNode;
};

export function TeacherSideNav({
  teacherName = "",
  schoolName = "School",
  portalLabel = "Teacher Portal",
  logoUrl = null,
  children,
}: TeacherSideNavProps) {
  const pathname = usePathname();
  const items = navItems.map((item) => ({
    label: item.label,
    href: item.href,
    icon: item.icon,
    active: item.match(pathname),
  }));
  const dockItems = items.filter((item) =>
    ["/teacher/home", "/teacher/lessons", "/teacher/assignments", "/teacher/grading"].includes(
      item.href,
    ),
  );

  return (
    <PersonaShell
      sidebar={
        <aside className={desktopSideNav} aria-label="Teacher">
          <div className="mb-6 flex flex-col items-center lg:mb-8 lg:items-start lg:px-2">
            <SchoolMark src={logoUrl} schoolName={schoolName} />
            <p className={`mt-3 text-xs font-medium text-ink-muted ${navLabel}`}>{portalLabel}</p>
            {teacherName ? (
              <p className={`font-semibold tracking-tight text-ink ${navLabel}`}>{teacherName}</p>
            ) : null}
          </div>
          <nav className="min-h-0 flex-1 space-y-1 overflow-y-auto">
            {items.map((item) => {
              return (
                <Link
                  key={item.href}
                  href={item.href}
                  className={item.active ? navLinkActive : navLink}
                  title={item.label}
                  aria-current={item.active ? "page" : undefined}
                >
                  <NavIconBadge icon={item.icon} active={item.active} />
                  <span className={navLabel}>{item.label}</span>
                </Link>
              );
            })}
          </nav>
          <div className="mt-4 shrink-0 border-t border-line pt-3">
            <SignOutButton />
          </div>
        </aside>
      }
      mobile={
        <MobileNavBar
          title={teacherName || portalLabel}
          subtitle={teacherName ? portalLabel : undefined}
          renderLogo={() => <SchoolMark src={logoUrl} schoolName={schoolName} />}
          items={items}
          dockItems={dockItems}
        />
      }
    >
      <div className="pb-[calc(5rem+env(safe-area-inset-bottom))] md:pb-0">{children}</div>
    </PersonaShell>
  );
}
