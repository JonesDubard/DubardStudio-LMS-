import { renderAppIcon } from "@/lib/branding/app-icon";

export const contentType = "image/png";

export function generateImageMetadata() {
  return [
    {
      contentType: "image/png",
      size: { width: 32, height: 32 },
      id: "32",
    },
    {
      contentType: "image/png",
      size: { width: 192, height: 192 },
      id: "192",
    },
  ];
}

export default async function Icon({ id }: { id: Promise<string> | string }) {
  const resolvedId = typeof id === "string" ? id : await id;
  const size = resolvedId === "192" ? 192 : 32;
  return renderAppIcon(size);
}
