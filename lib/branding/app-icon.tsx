import { ImageResponse } from "next/og";
import { readShellBrand } from "@/lib/branding/shell";

export const PRODUCT_NAVY = "#002147";
export const EMERALD = "#50C878";

const OG_SAFE_IMAGE_TYPES = new Set([
  "image/png",
  "image/jpeg",
  "image/jpg",
  "image/gif",
]);

async function logoDataUrl(url: string): Promise<string | null> {
  try {
    const response = await fetch(url, { cache: "no-store" });
    if (!response.ok) return null;
    const contentType = (
      response.headers.get("content-type") || "image/png"
    )
      .split(";")[0]
      ?.trim()
      .toLowerCase();
    // next/og (Satori) cannot embed WebP; unsupported types crash with "u2 is not iterable".
    if (!contentType || !OG_SAFE_IMAGE_TYPES.has(contentType)) return null;
    const buffer = await response.arrayBuffer();
    return `data:${contentType};base64,${Buffer.from(buffer).toString("base64")}`;
  } catch {
    return null;
  }
}

function TerraLearnMark({ size }: { size: number }) {
  const unit = Math.round(size * 0.28);
  const gap = Math.round(size * 0.08);
  const radius = Math.max(2, Math.round(size * 0.06));
  const stroke = Math.max(2, Math.round(size * 0.04));

  return (
    <div
      style={{
        width: size,
        height: size,
        display: "flex",
        alignItems: "center",
        justifyContent: "center",
        background: PRODUCT_NAVY,
      }}
    >
      <div
        style={{
          width: unit * 2 + gap,
          height: unit * 2 + gap,
          display: "flex",
          flexWrap: "wrap",
          gap,
        }}
      >
        <div
          style={{
            width: unit,
            height: unit,
            borderRadius: radius,
            background: EMERALD,
          }}
        />
        <div
          style={{
            width: unit,
            height: unit,
            borderRadius: radius,
            border: `${stroke}px solid #FFFFFF`,
          }}
        />
        <div
          style={{
            width: unit,
            height: unit,
            borderRadius: radius,
            border: `${stroke}px solid #FFFFFF`,
          }}
        />
        <div
          style={{
            width: unit,
            height: unit,
            borderRadius: radius,
            background: "#FFFFFF",
          }}
        />
      </div>
    </div>
  );
}

function SchoolLogoIcon({ size, src }: { size: number; src: string }) {
  const pad = Math.round(size * 0.12);
  const inner = size - pad * 2;

  return (
    <div
      style={{
        width: size,
        height: size,
        display: "flex",
        alignItems: "center",
        justifyContent: "center",
        background: PRODUCT_NAVY,
        padding: pad,
      }}
    >
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img
        src={src}
        alt=""
        width={inner}
        height={inner}
        style={{
          width: inner,
          height: inner,
          objectFit: "contain",
        }}
      />
    </div>
  );
}

export async function renderAppIcon(size: number): Promise<ImageResponse> {
  const brand = await readShellBrand();
  const logoSrc = brand.schoolLogoUrl
    ? await logoDataUrl(brand.schoolLogoUrl)
    : null;

  return new ImageResponse(
    logoSrc ? (
      <SchoolLogoIcon size={size} src={logoSrc} />
    ) : (
      <TerraLearnMark size={size} />
    ),
    {
      width: size,
      height: size,
    },
  );
}
