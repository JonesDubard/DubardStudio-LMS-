import { describe, expect, it } from "vitest";
import { checkVideoLink, VIDEO_HOSTS } from "../../lib/lessons/video-link";

const ok = (u: string) => {
  const r = checkVideoLink(u);
  expect(r.ok, u).toBe(true);
  return r as Extract<ReturnType<typeof checkVideoLink>, { ok: true }>;
};
const bad = (u: string) => {
  const r = checkVideoLink(u);
  expect(r.ok, u).toBe(false);
  return (r as Extract<ReturnType<typeof checkVideoLink>, { ok: false }>).error;
};

describe("checkVideoLink (US-046.4)", () => {
  it("accepts links from YouTube, Vimeo and Google Drive", () => {
    expect(ok("https://www.youtube.com/watch?v=dQw4w9WgXcQ").provider).toBe("YouTube");
    expect(ok("https://youtu.be/dQw4w9WgXcQ").provider).toBe("YouTube");
    expect(ok("https://m.youtube.com/watch?v=abc").provider).toBe("YouTube");
    expect(ok("https://www.youtube-nocookie.com/embed/abc").provider).toBe("YouTube");
    expect(ok("https://vimeo.com/123456789").provider).toBe("Vimeo");
    expect(ok("https://player.vimeo.com/video/123456789").provider).toBe("Vimeo");
    expect(ok("https://drive.google.com/file/d/1AbC/view").provider).toBe("Google Drive");
  });

  it("ignores capital letters in the host and trims spaces around the link", () => {
    expect(ok("  HTTPS://WWW.YOUTUBE.COM/watch?v=abc  ").provider).toBe("YouTube");
  });

  it("refuses http and other schemes", () => {
    expect(bad("http://www.youtube.com/watch?v=abc")).toMatch(/https/);
    expect(bad("javascript:alert(1)")).toMatch(/https/);
    expect(bad("ftp://youtube.com/x")).toMatch(/https/);
    expect(bad("data:text/html,<script>alert(1)</script>")).toMatch(/https/);
  });

  it("refuses other sites, and look-alikes of the allowed ones", () => {
    for (const u of [
      "https://example.com/video",
      "https://evil.com/youtube.com/watch?v=abc",
      "https://youtube.com.evil.com/watch?v=abc",
      "https://notyoutube.com/watch?v=abc",
      "https://youtube.com.:443/watch?v=abc",
      "https://docs.google.com/document/d/1/edit",
      "https://www.vimeo.com.evil.org/1",
    ]) {
      expect(bad(u)).toMatch(
        /Only YouTube, Vimeo, and Google Drive links are supported/,
      );
    }
  });

  it("refuses a link that hides another site behind a user name", () => {
    expect(bad("https://www.youtube.com@evil.com/watch")).toMatch(/user name or password|YouTube, Vimeo/);
    expect(bad("https://user:pw@www.youtube.com/watch?v=abc")).toMatch(/user name or password/);
  });

  it("refuses a custom port", () => {
    expect(bad("https://www.youtube.com:8443/watch?v=abc")).toMatch(
      /Only YouTube, Vimeo, and Google Drive links are supported/,
    );
  });

  it("refuses empty, broken and spaced links", () => {
    expect(bad("")).toMatch(/Paste/);
    expect(bad("   ")).toMatch(/Paste/);
    expect(bad("not a link")).toMatch(/spaces|link/);
    expect(bad("www.youtube.com/watch?v=abc")).toMatch(/link/);
    expect(bad("https://www.youtube.com/watch?v=a b")).toMatch(/spaces/);
    expect(bad("https://www.youtube.com/\u0000x")).toMatch(/spaces/);
  });

  it("refuses a site's front page and very long links", () => {
    expect(bad("https://www.youtube.com/")).toMatch(/not to a video/);
    expect(bad("https://vimeo.com")).toMatch(/not to a video/);
    expect(bad("https://www.youtube.com/watch?v=" + "a".repeat(3000))).toMatch(/too long/);
  });

  it("only lists lower case host names, so the database list can match it exactly", () => {
    for (const host of Object.keys(VIDEO_HOSTS)) expect(host).toBe(host.toLowerCase());
  });
});