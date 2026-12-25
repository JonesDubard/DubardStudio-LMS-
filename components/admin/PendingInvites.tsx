import { DataTable } from "@/components/shared/DataTable";
import { StatusBadge } from "@/components/shared/StatusBadge";
import { isSyntheticEmail } from "@/lib/auth/synthetic-email";
import { createClient } from "@/lib/supabase/server";
import { ResendParentInviteButton } from "./ResendParentInviteButton";
import { ResendStudentInviteButton } from "./ResendStudentInviteButton";

type InviteRole = "teacher" | "student" | "school_admin" | "parent";

export async function PendingInvites({ role }: { role: InviteRole }) {
  const supabase = await createClient();
  const result = await supabase
    .from("invitations")
    .select("id, email, created_at")
    .eq("role", role)
    .eq("status", "pending")
    .order("created_at", { ascending: false })
    .returns<{ id: string; email: string | null; created_at: string }[]>();
  if (result.error) throw new Error(`invitations: ${result.error.message}`);
  const pending = result.data ?? [];
  const canResend = role === "parent" || role === "student";

  function resendCell(invite: { id: string; email: string | null }) {
    if (role === "parent") {
      return <ResendParentInviteButton key="resend" invitationId={invite.id} />;
    }
    if (role === "student" && invite.email && !isSyntheticEmail(invite.email)) {
      return <ResendStudentInviteButton key="resend" invitationId={invite.id} />;
    }
    return null;
  }

  return (
    <section className="space-y-3">
      <h2 className="text-sm font-semibold tracking-tight text-ink">Pending invitations</h2>
      {pending.length === 0 ? (
        <p className="text-sm text-ink-secondary">No pending invitations.</p>
      ) : (
        <DataTable
          columns={[
            { key: "email", header: "Email" },
            { key: "status", header: "Status" },
            ...(canResend ? [{ key: "resend", header: "" }] : []),
          ]}
          rows={pending.map((invite) => ({
            id: invite.id,
            cells: [
              invite.email ?? "No email",
              <StatusBadge key="status" label="PENDING" />,
              ...(canResend ? [resendCell(invite)] : []),
            ],
          }))}
        />
      )}
    </section>
  );
}
