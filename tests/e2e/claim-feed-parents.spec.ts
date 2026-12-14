import { randomUUID } from "node:crypto";
import { expect, test } from "@playwright/test";
import { createClient } from "@supabase/supabase-js";
import { syntheticEmail } from "../../lib/auth/synthetic-email";
import { loadLocalEnv } from "../../scripts/load-env";

loadLocalEnv();

function requireEnv(name: string): string {
  const value = process.env[name]?.trim();
  if (!value) {
    throw new Error(`Missing ${name} in .env.local`);
  }
  return value;
}

test("claim-style synthetic student feed and parents list render", async ({
  browser,
}) => {
  test.setTimeout(120_000);

  const suffix = Date.now().toString();
  const tenantId = randomUUID();
  const password = "E2E-Claim-Password-1";
  const authUserIds: string[] = [];
  const adminEmail = `e2e-admin-${suffix}@pilotschool.test`;
  const studentHandle = `e2e-student-${suffix}`;
  const studentEmail = syntheticEmail(studentHandle);
  const supabase = createClient(
    requireEnv("NEXT_PUBLIC_SUPABASE_URL"),
    requireEnv("SUPABASE_SERVICE_ROLE_KEY"),
    { auth: { autoRefreshToken: false, persistSession: false } },
  );
  const adminContext = await browser.newContext({ baseURL: "http://localhost:3000" });
  const studentContext = await browser.newContext({ baseURL: "http://localhost:3000" });

  async function createMember(
    role: "school_admin" | "student" | "parent",
    fullName: string,
    email: string,
    loginHandle: string | null,
  ) {
    const created = await supabase.auth.admin.createUser({
      email,
      password,
      email_confirm: true,
      user_metadata: { full_name: fullName },
    });
    if (created.error || !created.data.user) {
      throw created.error ?? new Error("Auth Admin API did not return a user");
    }

    const userId = created.data.user.id;
    authUserIds.push(userId);

    const profile = await supabase.from("profiles").insert({
      id: userId,
      tenant_id: tenantId,
      full_name: fullName,
      email,
      login_handle: loginHandle,
      must_change_password: false,
    });
    if (profile.error) throw profile.error;

    const membership = await supabase.from("memberships").insert({
      tenant_id: tenantId,
      profile_id: userId,
      role,
      status: "active",
    });
    if (membership.error) throw membership.error;
  }

  try {
    const tenant = await supabase.from("tenants").insert({
      id: tenantId,
      name: "Claim Feed E2E",
      subdomain: `e2e-claim-${suffix}`,
    });
    if (tenant.error) throw tenant.error;

    await createMember("school_admin", "E2E School Admin", adminEmail, null);
    await createMember("student", "E2E Claim Student", studentEmail, studentHandle);

    const adminPage = await adminContext.newPage();
    await adminPage.goto("/login");
    await adminPage.getByLabel("Email or Login ID").fill(adminEmail);
    await adminPage.getByLabel("Password").fill(password);
    await adminPage.getByRole("button", { name: "Sign in" }).click();
    await adminPage.waitForURL("**/admin/dashboard");

    await adminPage.goto("/admin/people/parents");
    await expect(adminPage.getByText("No parents yet.", { exact: true })).toBeVisible();

    const firstParentHandle = `e2e-parent-one-${suffix}`;
    await createMember(
      "parent",
      "E2E Claim Parent One",
      syntheticEmail(firstParentHandle),
      firstParentHandle,
    );
    await adminPage.reload();
    await expect(
      adminPage.getByText("E2E Claim Parent One", { exact: true }).first(),
    ).toBeVisible();
    await expect(
      adminPage.getByRole("button", { name: "Reset password" }),
    ).toHaveCount(1);

    const secondParentHandle = `e2e-parent-two-${suffix}`;
    await createMember(
      "parent",
      "E2E Claim Parent Two",
      syntheticEmail(secondParentHandle),
      secondParentHandle,
    );
    await adminPage.reload();
    await expect(
      adminPage.getByText("E2E Claim Parent One", { exact: true }).first(),
    ).toBeVisible();
    await expect(
      adminPage.getByText("E2E Claim Parent Two", { exact: true }).first(),
    ).toBeVisible();
    await expect(
      adminPage.getByRole("button", { name: "Reset password" }),
    ).toHaveCount(2);

    const studentPage = await studentContext.newPage();
    await studentPage.goto("/login");
    await studentPage.getByLabel("Email or Login ID").fill(studentHandle);
    await studentPage.getByLabel("Password").fill(password);
    await studentPage.getByRole("button", { name: "Sign in" }).click();
    await studentPage.waitForURL("**/feed");
    await expect(
      studentPage.getByRole("banner").getByText("Student Home"),
    ).toBeVisible();
    await expect(
      studentPage.getByText("You are not enrolled in any classes yet.", {
        exact: true,
      }),
    ).toBeVisible();
  } finally {
    await adminContext.close();
    await studentContext.close();

    const cleanupErrors: string[] = [];
    for (const userId of authUserIds) {
      const { error } = await supabase.auth.admin.deleteUser(userId);
      if (error) cleanupErrors.push(error.message);
    }
    const { error: tenantError } = await supabase
      .from("tenants")
      .delete()
      .eq("id", tenantId);
    if (tenantError) cleanupErrors.push(tenantError.message);
    if (cleanupErrors.length > 0) {
      throw new Error(`E2E cleanup failed: ${cleanupErrors.join("; ")}`);
    }
  }
});
