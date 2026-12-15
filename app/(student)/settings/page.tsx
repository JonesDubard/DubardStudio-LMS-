import type { Metadata } from "next";
import { SettingsScreen } from "@/components/settings/SettingsScreen";
import { requireSettingsRole } from "@/lib/auth/require-settings-role";

export const metadata: Metadata = {
  title: "Settings",
};

export default async function StudentSettingsPage() {
  await requireSettingsRole("student");
  return <SettingsScreen />;
}
