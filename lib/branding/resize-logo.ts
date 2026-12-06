import sharp from "sharp";

const MAX_LOGO_WIDTH = 400;

/** Resize a logo to max width 400px and encode as WebP (Free-tier safe). */
export async function resizeLogoToWebp(input: Buffer): Promise<Buffer> {
  return sharp(input)
    .resize({
      width: MAX_LOGO_WIDTH,
      withoutEnlargement: true,
    })
    .webp()
    .toBuffer();
}
