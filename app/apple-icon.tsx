import { renderAppIcon } from "@/lib/branding/app-icon";

export const size = {
  width: 180,
  height: 180,
};

export const contentType = "image/png";

export default async function AppleIcon() {
  return renderAppIcon(180);
}
