/** Map auth-hook refusal codes to user-facing login messages. */

export function loginErrorMessage(err: { message?: string } | null | undefined): string {
  const message = err?.message ?? "";
  if (message.includes("school_suspended")) {
    return "Your school's access has been suspended. Please contact your school administrator.";
  }
  if (message.includes("school_cancelled")) {
    return "Your school's TerraLearn account is no longer active. Please contact your school administrator.";
  }
  if (message.includes("platform_admin_inactive")) {
    return "This account is no longer active. Contact TerraLearn support.";
  }
  return message || "Sign in failed. Try again.";
}
