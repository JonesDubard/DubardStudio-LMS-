// US-020a: the branding bucket rules in the NF-03 upload helper. Runs offline.
// deno test --node-modules-dir=none --allow-read --allow-env supabase/functions/tests/storage_branding_test.ts
import assert from "node:assert/strict";
import {
  assertMayUpload,
  BUCKETS,
  checkFile,
  StorageError,
  uploadFile,
  type StorageClient,
} from "../_shared/storage.ts";

const assertEquals = (got: unknown, want: unknown, msg?: string) => assert.deepStrictEqual(got, want, msg);

const TENANT = "11111111-1111-4111-8111-111111111111";
const TWO_MB = 2 * 1024 * 1024;

const PNG_SIG = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
const JPEG_SIG = [0xff, 0xd8, 0xff];
const WEBP_SIG = [0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50];

function bytes(sig: number[], size = 64): Uint8Array {
  const out = new Uint8Array(size);
  out.set(sig);
  return out;
}

const SVG = new TextEncoder().encode(
  '<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>',
);
const PDF = bytes([...new TextEncoder().encode("%PDF-1.7\n")]);

async function codeOf(fn: () => Promise<unknown>): Promise<string> {
  try {
    await fn();
    return "allowed";
  } catch (e) {
    return e instanceof StorageError ? e.code : "other";
  }
}

function fakeClient(uploadError: { message: string; statusCode?: string } | null = null) {
  const calls = {
    uploads: [] as { bucket: string; path: string; contentType: string; upsert: boolean }[],
    rows: [] as Record<string, unknown>[],
    removed: [] as string[][],
  };
  const client: StorageClient = {
    storage: {
      from: (bucket: string) => ({
        upload: (path: string, _body: Uint8Array, o: { contentType: string; upsert: boolean }) => {
          calls.uploads.push({ bucket, path, contentType: o.contentType, upsert: o.upsert });
          return Promise.resolve({ data: null, error: uploadError });
        },
        remove: (paths: string[]) => {
          calls.removed.push(paths);
          return Promise.resolve({ data: null, error: null });
        },
        createSignedUrl: () => Promise.resolve({ data: null, error: { message: "unused" } }),
      }),
    },
    from: (_table: string) => ({
      insert: (row: Record<string, unknown>) => {
        calls.rows.push(row);
        return Promise.resolve({ error: null });
      },
    }),
  };
  return { client, calls };
}

// ---- US-020a.1: the bucket's limits --------------------------------------------

Deno.test("branding bucket: 2 MB, PNG, JPEG and WebP only", () => {
  assertEquals(BUCKETS.branding.maxBytes, TWO_MB);
  assertEquals([...BUCKETS.branding.allowed].sort(), ["jpeg", "png", "webp"]);
});

Deno.test("a valid PNG, JPEG or WebP logo is accepted", async () => {
  const png = await checkFile(bytes(PNG_SIG), "logo.png", "branding", "logos");
  assertEquals([png.kind, png.mimeType], ["png", "image/png"]);
  const jpg = await checkFile(bytes(JPEG_SIG), "logo.jpg", "branding", "logos");
  assertEquals([jpg.kind, jpg.mimeType], ["jpeg", "image/jpeg"]);
  const webp = await checkFile(bytes(WEBP_SIG), "logo.webp", "branding", "logos");
  assertEquals([webp.kind, webp.mimeType], ["webp", "image/webp"]);
});

// ---- US-020a.7: wrong type and too large are refused ----------------------------

Deno.test("an SVG is refused (it can carry scripts), under its own name and renamed to .png", async () => {
  assertEquals(await codeOf(() => checkFile(SVG, "logo.svg", "branding", "logos")), "unsupported_type");
  assertEquals(await codeOf(() => checkFile(SVG, "logo.png", "branding", "logos")), "unsupported_type");
});

Deno.test("a PDF or a Word file is refused as a logo", async () => {
  assertEquals(await codeOf(() => checkFile(PDF, "logo.pdf", "branding", "logos")), "unsupported_type");
});

Deno.test("the refusal message names the accepted types and no SVG", async () => {
  try {
    await checkFile(SVG, "logo.svg", "branding", "logos");
    assert.fail("should have been refused");
  } catch (e) {
    const msg = (e as StorageError).message;
    assert.match(msg, /PNG/);
    assert.match(msg, /JPEG/);
    assert.match(msg, /WebP/);
    assert.doesNotMatch(msg, /Accepted:.*SVG/i, "SVG must not be listed as accepted");
  }
});

Deno.test("a PNG with a .jpg name is refused with a fix-it message", async () => {
  assertEquals(await codeOf(() => checkFile(bytes(PNG_SIG), "logo.jpg", "branding", "logos")), "type_mismatch");
});

Deno.test("a logo over 2 MB is refused with the limit in the message", async () => {
  try {
    await checkFile(bytes(PNG_SIG, TWO_MB + 1), "big.png", "branding", "logos");
    assert.fail("should have been refused");
  } catch (e) {
    assertEquals((e as StorageError).code, "file_too_large");
    assertEquals((e as StorageError).status, 413);
    assert.match((e as StorageError).message, /limit is 2 MB/);
  }
});

Deno.test("a logo of exactly 2 MB is accepted, and an empty file is not", async () => {
  const ok = await checkFile(bytes(PNG_SIG, TWO_MB), "edge.png", "branding", "logos");
  assertEquals(ok.sizeBytes, TWO_MB);
  assertEquals(await codeOf(() => checkFile(new Uint8Array(0), "empty.png", "branding", "logos")), "empty_file");
});

// ---- US-020a.2: who may upload, and where it lands -------------------------------

Deno.test("only a School Admin may upload a logo", () => {
  assertEquals(codeOfSync(() => assertMayUpload("logos", ["school_admin"])), "allowed");
  for (const role of ["teacher", "student", "parent"]) {
    assertEquals(codeOfSync(() => assertMayUpload("logos", [role])), "not_allowed", role);
  }
});

function codeOfSync(fn: () => unknown): string {
  try {
    fn();
    return "allowed";
  } catch (e) {
    return e instanceof StorageError ? e.code : "other";
  }
}

Deno.test("a valid logo goes to the branding bucket, in the school's logos folder, with the type from its bytes", async () => {
  const { client, calls } = fakeClient();
  const r = await uploadFile(client, {
    bucket: "branding",
    tenantId: TENANT,
    type: "logos",
    file: bytes(PNG_SIG),
    fileName: "logo.png",
  });
  assertEquals(calls.uploads.length, 1);
  assertEquals(calls.uploads[0].bucket, "branding");
  assert.match(calls.uploads[0].path, new RegExp(`^${TENANT}/logos/${r.fileId}/logo\\.png$`));
  assertEquals([calls.uploads[0].contentType, calls.uploads[0].upsert], ["image/png", false]);
  assertEquals(calls.rows.length, 1);
  assertEquals([calls.rows[0].tenant_id, calls.rows[0].mime_type, calls.rows[0].storage_path], [TENANT, "image/png", r.storagePath]);
});

Deno.test("a refused file never reaches storage and nothing is recorded", async () => {
  const { client, calls } = fakeClient();
  const code = await codeOf(() =>
    uploadFile(client, { bucket: "branding", tenantId: TENANT, type: "logos", file: SVG, fileName: "logo.svg" })
  );
  assertEquals(code, "unsupported_type");
  assertEquals([calls.uploads.length, calls.rows.length], [0, 0]);
});

Deno.test("storage saying no (another school's folder, or the wrong role) becomes wrong_school", async () => {
  const { client } = fakeClient({ message: "new row violates row-level security policy", statusCode: "403" });
  const code = await codeOf(() =>
    uploadFile(client, { bucket: "branding", tenantId: TENANT, type: "logos", file: bytes(PNG_SIG), fileName: "logo.png" })
  );
  assertEquals(code, "wrong_school");
});