import type { Metadata } from "next";
import { AssignPersonButton } from "@/components/admin/AssignPersonButton";
import { BulkImportDialog } from "@/components/admin/BulkImportDialog";
import { PeopleSubNav } from "@/components/admin/PeopleSubNav";
import { UnassignPersonButton } from "@/components/admin/UnassignPersonButton";
import { DataTable } from "@/components/shared/DataTable";
import { StatusBadge } from "@/components/shared/StatusBadge";
import { assignTeacherClass, unassignTeacherClass } from "@/app/(admin)/admin/people/actions";
import { classDisplayName } from "@/lib/academic/labels";
import { getClasses, getSubjects } from "@/lib/queries/academic";
import { listPeople } from "@/lib/queries/people";
import { createClient } from "@/lib/supabase/server";
import { surfaceCard } from "@/lib/ui/styles";
import { CreatePersonForm } from "@/components/admin/CreatePersonForm";
import { ResetPersonPasswordButton } from "@/components/admin/ResetPersonPasswordButton";
import { isSyntheticEmail } from "@/lib/auth/synthetic-email";
import { ResendTeacherInviteButton } from "./ResendTeacherInviteButton";

export const metadata: Metadata = {
  title: "Manage Teachers",
};

/** US-030: what the admin needs to know about an open invite. */
function inviteLabel(invite: { sent_at: string | null; expires_at: string }, now: number): string {
  if (Date.parse(invite.expires_at) <= now) return "EXPIRED";
  return invite.sent_at ? "SENT" : "NOT SENT";
}

function countLabel(count: number, singular: string, plural: string): string {
  return `${count} ${count === 1 ? singular : plural}`;
}

export default async function AdminTeachersPage() {
  const supabase = await createClient();
  const [teachers, classes, subjects, linkResult, assignmentResult, invitationResult] =
    await Promise.all([
      listPeople(supabase, "teacher", "Teacher"),
      getClasses(supabase),
      getSubjects(supabase),
      supabase
        .from("class_subjects")
        .select("id, class_id, subject_id")
        .returns<{ id: string; class_id: string; subject_id: string }[]>(),
      supabase
        .from("teacher_assignments")
        .select("teacher_id, class_subject_id")
        .returns<{ teacher_id: string; class_subject_id: string }[]>(),
      supabase
        .from("invitations")
        .select("id, email, created_at, sent_at, expires_at")
        .eq("role", "teacher")
        .eq("status", "pending")
        .order("created_at", { ascending: false })
        .limit(100)
        .returns<
          {
            id: string;
            email: string | null;
            created_at: string;
            sent_at: string | null;
            expires_at: string;
          }[]
        >(),
    ]);
  if (linkResult.error) throw new Error(`class_subjects: ${linkResult.error.message}`);
  if (assignmentResult.error) {
    throw new Error(`teacher_assignments: ${assignmentResult.error.message}`);
  }
  if (invitationResult.error) throw new Error(`invitations: ${invitationResult.error.message}`);

  const classNames = classes.map((row) => row.name);
  const className = new Map(
    classes.map((row) => [row.id, classDisplayName(row.name, row.id, classNames)]),
  );
  const subjectName = new Map(subjects.map((row) => [row.id, row.name]));
  const linkLabel = new Map(
    (linkResult.data ?? []).map((row) => [
      row.id,
      `${className.get(row.class_id) ?? "Class"} · ${subjectName.get(row.subject_id) ?? "Subject"}`,
    ]),
  );
  const options = [...linkLabel.entries()]
    .map(([id, label]) => ({ id, label }))
    .sort((a, b) => a.label.localeCompare(b.label));
  const assignmentsByTeacher = new Map<string, { id: string; label: string }[]>();
  for (const row of assignmentResult.data ?? []) {
    const label = linkLabel.get(row.class_subject_id);
    if (!label) continue;
    const assigned = assignmentsByTeacher.get(row.teacher_id) ?? [];
    assigned.push({ id: row.class_subject_id, label });
    assignmentsByTeacher.set(row.teacher_id, assigned);
  }
  for (const assigned of assignmentsByTeacher.values()) {
    assigned.sort((left, right) => left.label.localeCompare(right.label));
  }
  const pending = invitationResult.data ?? [];
  const now = Date.now();
  const blockedMessage =
    options.length === 0
      ? "Link a subject to a class under Academic before assigning a teacher."
      : null;

  return (
    <main className="min-w-0 flex-1">
      <header className="border-b border-line bg-surface px-4 py-5 lg:px-8 lg:py-6">
        <p className="text-xs font-medium text-ink-muted">People / Teachers</p>
        <h1 className="mt-1 break-words text-xl font-semibold tracking-tight md:text-2xl">
          Teachers
        </h1>
        <p className="mt-1 text-sm text-ink-secondary">
          Manage teacher invitations and class assignments.
        </p>
      </header>

      <div className="space-y-6 p-4 lg:p-8">
        <PeopleSubNav />

        <div>
          <p className="text-sm text-ink-secondary">
            {countLabel(teachers.length, "teacher", "teachers")} ·{" "}
            {countLabel(pending.length, "pending invite", "pending invites")}
          </p>
        </div>

        <section className={`${surfaceCard} p-5`}>
          <h2 className="text-lg font-semibold">Add a teacher</h2>
          <p className="mt-1 text-sm text-ink-secondary">
            With an email we send an invite link. Without an email we create a Login ID
            and a one-time claim code you can print.
          </p>
          <div className="mt-4">
            <CreatePersonForm role="teacher" />
          </div>
        </section>

        <section className="space-y-3">
          <h2 className="text-sm font-semibold tracking-tight text-ink">Teachers</h2>
          <DataTable
            columns={[
              { key: "name", header: "Name" },
              { key: "login", header: "Login" },
              { key: "classes", header: "Classes" },
              { key: "status", header: "Status" },
              { key: "actions", header: "Actions" },
            ]}
            rows={teachers.map((teacher) => ({
              id: teacher.id,
              cells: [
                <span key="name" className="font-medium">
                  {teacher.name}
                </span>,
                <span key="login" className="text-sm">
                  {teacher.loginHandle ? (
                    <>
                      <span className="font-mono">{teacher.loginHandle}</span>
                      {teacher.email ? (
                        <span className="mt-0.5 block text-ink-secondary">{teacher.email}</span>
                      ) : null}
                    </>
                  ) : (
                    teacher.email || "—"
                  )}
                </span>,
                (assignmentsByTeacher.get(teacher.id) ?? [])
                  .map((row) => row.label)
                  .join(", ") || "Not assigned",
                <StatusBadge key="status" label={teacher.status.toUpperCase()} />,
                <span key="action" className="inline-flex flex-wrap items-center gap-2">
                  <AssignPersonButton
                    personId={teacher.id}
                    personName={teacher.name}
                    options={options}
                    fieldName="Class and subject"
                    blockedMessage={blockedMessage}
                    isAssigned={(assignmentsByTeacher.get(teacher.id)?.length ?? 0) > 0}
                    assign={assignTeacherClass}
                  />
                  <UnassignPersonButton
                    personId={teacher.id}
                    personName={teacher.name}
                    assignments={assignmentsByTeacher.get(teacher.id) ?? []}
                    fieldName="Class and subject"
                    unassign={unassignTeacherClass}
                  />
                  {teacher.isHandleOnly ? (
                    <ResetPersonPasswordButton profileId={teacher.id} />
                  ) : null}
                </span>,
              ],
            }))}
          />
        </section>

        <section className="space-y-3">
          <h2 className="text-sm font-semibold tracking-tight text-ink">Pending invitations</h2>
          <DataTable
            columns={[
              { key: "email", header: "Email" },
              { key: "status", header: "Status" },
              { key: "actions", header: "Actions" },
            ]}
            rows={pending
              .filter((invite) => invite.email && !isSyntheticEmail(invite.email))
              .map((invite) => ({
              id: invite.id,
              cells: [
                invite.email ?? "No email",
                <StatusBadge key="status" label={inviteLabel(invite, now)} />,
                <ResendTeacherInviteButton key="resend" invitationId={invite.id} />,
              ],
            }))}
          />
        </section>

        <div className="flex justify-end">
          <BulkImportDialog role="teacher" />
        </div>
      </div>
    </main>
  );
}
