import sharp from "sharp";
import { describe, expect, it } from "vitest";
import { resizeLogoToWebp } from "../../lib/branding/resize-logo";

describe("resizeLogoToWebp", () => {
  it("converts a wide PNG to WebP at most 400px wide", async () => {
    const input = await sharp({
      create: {
        width: 800,
        height: 200,
        channels: 3,
        background: { r: 0, g: 33, b: 71 },
      },
    })
      .png()
      .toBuffer();

    const output = await resizeLogoToWebp(input);
    const meta = await sharp(output).metadata();

    expect(meta.format).toBe("webp");
    expect(meta.width).toBeLessThanOrEqual(400);
    expect(meta.width).toBe(400);
    expect(meta.height).toBe(100);
  });

  it("does not enlarge a small image", async () => {
    const input = await sharp({
      create: {
        width: 120,
        height: 60,
        channels: 3,
        background: { r: 80, g: 200, b: 120 },
      },
    })
      .png()
      .toBuffer();

    const output = await resizeLogoToWebp(input);
    const meta = await sharp(output).metadata();

    expect(meta.format).toBe("webp");
    expect(meta.width).toBe(120);
    expect(meta.height).toBe(60);
  });
});
