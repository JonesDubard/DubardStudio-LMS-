import type { Metadata } from "next";
import { DM_Mono, DM_Sans } from "next/font/google";
import type { ReactNode } from "react";
import { DevServiceWorkerReset } from "@/components/shared/DevServiceWorkerReset";
import { brandStyleText } from "@/lib/branding/colors";
import { readShellBrand } from "@/lib/branding/shell";
import "./globals.css";

const dmSans = DM_Sans({
  subsets: ["latin"],
  display: "swap",
  variable: "--font-dm-sans",
});

const dmMono = DM_Mono({
  subsets: ["latin"],
  weight: ["400", "500"],
  display: "swap",
  variable: "--font-dm-mono",
});

export const metadata: Metadata = {
  title: "TerraLearn",
  description: "White-label learning platform for Liberian schools.",
  icons: {
    icon: [
      { url: "/icon/32", sizes: "32x32", type: "image/png" },
      { url: "/icon/192", sizes: "192x192", type: "image/png" },
    ],
    apple: [{ url: "/apple-icon", sizes: "180x180", type: "image/png" }],
  },
  manifest: "/manifest.webmanifest",
};

export default async function RootLayout({ children }: { children: ReactNode }) {
  const brand = await readShellBrand();

  return (
    <html
      lang="en"
      className={`${dmSans.variable} ${dmMono.variable} scroll-smooth`}
    >
      <body suppressHydrationWarning>
        {process.env.NODE_ENV === "development" ? <DevServiceWorkerReset /> : null}
        <style>{brandStyleText(brand.primary, brand.secondary)}</style>
        {children}
      </body>
    </html>
  );
}
