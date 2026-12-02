import type { MetadataRoute } from "next";
import { readShellBrand } from "@/lib/branding/shell";

export default async function manifest(): Promise<MetadataRoute.Manifest> {
  const brand = await readShellBrand();
  const schoolName = brand.schoolName?.trim() || null;
  const name = schoolName || "TerraLearn";
  const shortName = schoolName
    ? schoolName.length > 12
      ? `${schoolName.slice(0, 11)}…`
      : schoolName
    : "TerraLearn";

  return {
    name,
    short_name: shortName,
    description: schoolName
      ? `${schoolName} learning platform powered by TerraLearn.`
      : "White-label learning platform for Liberian schools.",
    start_url: "/",
    display: "standalone",
    background_color: "#F8FAFC",
    theme_color: "#002147",
    icons: [
      {
        src: "/icon/32",
        sizes: "32x32",
        type: "image/png",
        purpose: "any",
      },
      {
        src: "/icon/192",
        sizes: "192x192",
        type: "image/png",
        purpose: "any",
      },
      {
        src: "/apple-icon",
        sizes: "180x180",
        type: "image/png",
        purpose: "any",
      },
    ],
  };
}
