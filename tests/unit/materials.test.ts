import { describe, expect, it } from "vitest";
import {
  checkMaterialFile,
  FILE_TYPE_MESSAGE,
  materialDbMessage,
  materialKindFor,
  MATERIAL_FILE_LIMIT,
  MATERIAL_FILE_TYPES,
  uploadFailureMessage,
  VIDEO_FILE_MESSAGE,
} from "../../lib/lessons/materials";
import { VIDEO_SITES_MESSAGE } from "../../lib/lessons/video-link";

const file = (name: string, type: string, size = 1000) => ({ name, type, size });

describe("checkMaterialFile (US-046.1)", () => {
  it("accepts PDF, Word, PowerPoint and image files", () => {
    for (const [name, type] of [
      ["a.pdf", "application/pdf"],
      ["b.doc", "application/msword"],
      ["c.docx", "application/vnd.openxmlformats-officedocument.wordprocessingml.document"],
      ["d.pptx", "application/vnd.openxmlformats-officedocument.presentationml.presentation"],
      ["e.jpg", "image/jpeg"],
      ["f.png", "image/png"],
      ["g.webp", "image/webp"],
    ]) {
      expect(checkMaterialFile(file(name, type)), name).toBeNull();
    }
  });

  it("refuses video files with a message that says to paste a link", () => {
    for (const [name, type] of [["x.mp4", "video/mp4"], ["x.mov", "video/quicktime"], ["x.webm", "video/webm"]]) {
      expect(checkMaterialFile(file(name, type)), name).toBe(VIDEO_FILE_MESSAGE);
    }
    expect(VIDEO_FILE_MESSAGE).toMatch(
      /Only YouTube, Vimeo, and Google Drive links are supported/,
    );
  });

  it("refuses a video whose type the browser left empty, by its extension", () => {
    expect(checkMaterialFile(file("lesson.MP4", ""))).toBe(VIDEO_FILE_MESSAGE);
    expect(checkMaterialFile(file("lesson.mkv", ""))).toBe(VIDEO_FILE_MESSAGE);
  });

  it("refuses other types", () => {
    for (const [name, type] of [
      ["x.zip", "application/zip"],
      ["x.svg", "image/svg+xml"],
      ["x.html", "text/html"],
      ["x.exe", "application/x-msdownload"],
      ["x", ""],
      ["x.gif", "image/gif"],
    ]) {
      expect(checkMaterialFile(file(name, type)), name).toBe(FILE_TYPE_MESSAGE);
    }
  });

  it("refuses an empty file and a file over 10 MB, and accepts exactly 10 MB", () => {
    expect(checkMaterialFile(file("a.pdf", "application/pdf", 0))).toMatch(/Choose a file/);
    expect(checkMaterialFile(file("a.pdf", "application/pdf", MATERIAL_FILE_LIMIT + 1))).toMatch(/larger than 10 MB/);
    expect(checkMaterialFile(file("a.pdf", "application/pdf", MATERIAL_FILE_LIMIT))).toBeNull();
  });

  it("allows no video type at all", () => {
    for (const type of MATERIAL_FILE_TYPES) expect(type.startsWith("video/")).toBe(false);
  });
});

describe("materialKindFor", () => {
  it("gives the kind the database expects (0044)", () => {
    expect(materialKindFor("application/pdf")).toBe("pdf");
    expect(materialKindFor("application/msword")).toBe("doc");
    expect(materialKindFor("application/vnd.openxmlformats-officedocument.presentationml.presentation")).toBe("doc");
    expect(materialKindFor("image/webp")).toBe("image");
  });
  it("gives nothing for a type that cannot be attached", () => {
    expect(materialKindFor("video/mp4")).toBeNull();
    expect(materialKindFor("image/svg+xml")).toBeNull();
    expect(materialKindFor("")).toBeNull();
  });
});

describe("uploadFailureMessage", () => {
  it("uses the message of the upload function", () => {
    expect(uploadFailureMessage(415, { error: { code: "invalid_type", message: "That file type is not allowed." } }))
      .toBe("That file type is not allowed.");
  });
  it("falls back to a message for the status", () => {
    expect(uploadFailureMessage(413, null)).toMatch(/10 MB/);
    expect(uploadFailureMessage(401, {})).toMatch(/sign in/);
    expect(uploadFailureMessage(403, { error: {} })).toMatch(/cannot upload/);
    expect(uploadFailureMessage(429, "x")).toMatch(/Too many/);
    expect(uploadFailureMessage(500, undefined)).toMatch(/not uploaded/);
    expect(uploadFailureMessage(400, { error: { message: "  " } })).toMatch(/not uploaded/);
  });
});

describe("materialDbMessage", () => {
  it("explains the video link rule", () => {
    expect(materialDbMessage({ message: 'new row for relation "lesson_materials" violates check constraint "lesson_materials_video_link_ok"', code: "23514" }))
      .toBe(VIDEO_SITES_MESSAGE);
  });
  it("explains file type and kind refusals", () => {
    expect(materialDbMessage({ message: "material_type: this file type cannot be attached." })).toBe(FILE_TYPE_MESSAGE);
    expect(materialDbMessage({ message: 'material_kind: this file is a pdf, so the material must be of kind "pdf"' })).toMatch(/does not match/);
  });
  it("explains order problems", () => {
    expect(materialDbMessage({ message: "invalid_order: send every material of this lesson once" })).toMatch(/out of date/);
    expect(materialDbMessage({ message: "not_allowed: you cannot change the materials" })).toMatch(/cannot change/);
    expect(materialDbMessage({ message: 'duplicate key value violates unique constraint "lesson_materials_order_key"', code: "23505" })).toMatch(/same moment/);
  });
  it("explains a refused write", () => {
    expect(materialDbMessage({ message: 'new row violates row-level security policy for table "lesson_materials"' })).toMatch(/do not have access/);
  });
  it("leaves other errors alone", () => {
    expect(materialDbMessage({ message: "something else" })).toBeNull();
  });
});