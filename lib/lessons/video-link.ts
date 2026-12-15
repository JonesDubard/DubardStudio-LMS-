/**
 * Video links on a lesson (US-046.4). A link must be https and come from one of the sites below.
 * The database repeats this check as a rule on lesson_materials, so a link that skips this code is
 * still refused; this file is where the clear message comes from. Keep both lists the same.
 */

/** Host name (lower case, exactly as in the link) -> the site's name. */
export const VIDEO_HOSTS: Readonly<Record<string, string>> = {
  "youtube.com": "YouTube",
  "www.youtube.com": "YouTube",
  "m.youtube.com": "YouTube",
  "youtu.be": "YouTube",
  "youtube-nocookie.com": "YouTube",
  "www.youtube-nocookie.com": "YouTube",
  "vimeo.com": "Vimeo",
  "www.vimeo.com": "Vimeo",
  "player.vimeo.com": "Vimeo",
  "drive.google.com": "Google Drive",
};

export const VIDEO_SITES_MESSAGE =
  "Only YouTube, Vimeo, and Google Drive links are supported.";

export type VideoLinkResult =
  | { ok: true; url: string; provider: string }
  | { ok: false; error: string };

const MAX_LENGTH = 2048;

export function checkVideoLink(input: string): VideoLinkResult {
  const text = (input ?? "").trim();
  if (text === "") return { ok: false, error: "Paste a video link." };
  if (text.length > MAX_LENGTH) return { ok: false, error: "That link is too long." };
  if (/[\s\u0000-\u001f\u007f]/.test(text)) return { ok: false, error: "That link has spaces in it. Copy it again." };

  let url: URL;
  try {
    url = new URL(text);
  } catch {
    return { ok: false, error: "That does not look like a link. Start it with https://" };
  }

  if (url.protocol !== "https:") return { ok: false, error: "The link must start with https://" };
  if (url.username !== "" || url.password !== "") {
    return { ok: false, error: "The link cannot contain a user name or password." };
  }
  if (url.port !== "") return { ok: false, error: VIDEO_SITES_MESSAGE };

  const host = url.hostname.toLowerCase();
  const provider = Object.prototype.hasOwnProperty.call(VIDEO_HOSTS, host) ? VIDEO_HOSTS[host] : null;
  if (!provider) return { ok: false, error: VIDEO_SITES_MESSAGE };

  // A link to a site's front page is not a video.
  if (url.pathname === "/" && url.search === "") {
    return { ok: false, error: "That link goes to the site, not to a video. Paste the video's own link." };
  }

  return { ok: true, url: url.toString(), provider };
}