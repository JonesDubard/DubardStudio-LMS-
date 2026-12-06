import { expect, test } from "@playwright/test";
import { signIn } from "./sign-in";

/** Minimal valid PDF bytes for upload. */
const TINY_PDF = Buffer.from(
  "%PDF-1.1\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF\n",
  "utf8",
);

test("teacher can upload a PDF material on a lesson", async ({ page }) => {
  test.setTimeout(180_000);

  await signIn(page, "teacher@pilot1.test");
  await expect(page.getByText("Teacher Home")).toBeVisible();

  const title = `E2E upload ${Date.now()}`;
  await page.getByRole("link", { name: "Create Lesson" }).click();
  await page.waitForURL("**/teacher/lessons/new");
  await page.getByLabel("Title").fill(title);
  await page.getByLabel("Description").fill("Upload material e2e.");
  await page.getByRole("button", { name: "Save Draft" }).click();
  await expect(page).toHaveURL(/\/teacher\/lessons$/, { timeout: 90_000 });
  await page.getByRole("link", { name: title, exact: true }).click();
  await page.waitForURL(/\/teacher\/lessons\/[0-9a-f-]{36}$/);

  const fileName = `e2e-notes-${Date.now()}.pdf`;
  await page.locator('input[type="file"]').setInputFiles({
    name: fileName,
    mimeType: "application/pdf",
    buffer: TINY_PDF,
  });
  await page.getByRole("button", { name: "Add file" }).click();
  await expect(page.getByRole("button", { name: "Add file" })).toBeEnabled({
    timeout: 60_000,
  });

  const uploadError = page.getByText(/Files Error:|Storage Error:|Materials Error:/);
  if (await uploadError.count()) {
    throw new Error(`Upload failed: ${await uploadError.first().textContent()}`);
  }
  await expect(page.getByText(fileName, { exact: true })).toBeVisible({
    timeout: 60_000,
  });
});
