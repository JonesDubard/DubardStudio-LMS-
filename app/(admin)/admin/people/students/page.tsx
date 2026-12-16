import type { Metadata } from "next";
import { AssignPersonButton } from "@/components/admin/AssignPersonButton";
import { BulkImportDialog } from "@/components/admin/BulkImportDialog";
import { CreatePersonForm } from "@/components/admin/CreatePersonForm";
import { PendingInvites } from "@/components/admin/PendingInvites";
import { PeopleSubNav } from "@/components/admin/PeopleSubNav";
import { ResetPersonPasswordButton } from "@/components/admin/ResetPersonPasswordButton";
import { UnassignPersonButton } from "@/components/admin/UnassignPersonButton";
import { DataTable } from "@/components/shared/DataTable";
import { StatusBadge } from "@/components/shared/StatusBadge";
import { assignStudentClass, removeStudentClass } from "@/app/(admin)/admin/people/actions";
import { classDisplayName } from "@/lib/academic/labels";
import { getClasses } from "@/lib/queries/academic";
import { listPeople } from "@/lib/queries/people";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = {
  title: "Manage Students",
};

export default async function AdminStudentsPage() {
  const supabase = await createClient();
  const [students, classes, yearResult] = await Promise.all([
    listPeople(supabase, "student", "Student"),
    getClasses(supabase),
    supabase
      .from("academic_years")
      .select("id")
      .eq("is_current", true)
      .maybeSingle<{ id: string }>(),
  ]);
  if (yearResult.error) throw new Error(`academic_years: ${yearResult.error.message}`);

  const classNames = classes.map((row) => row.name);
  const className = new Map(
    classes.map((row) => [row.id, classDisplayName(row.name, row.id, classNames)]),
  );
  const assignmentsByStudent = new Map<string, { id: string; label: string }[]>();
  if (yearResult.data) {
    const enrollmentResult = await supabase
      .from("enrollments")
      .select("student_id, class_id")
      .eq("academic_year_id", yearResult.data.id)
      .eq("status", "active")
      .returns<{ student_id: string; class_id: string }[]>();
    if (enrollmentResult.error) {
      throw new Error(`enrollments: ${enrollmentResult.error.message}`);
    }
    for (const row of enrollmentResult.data ?? []) {
      const label = className.get(row.class_id);
      if (!label) continue;
      const assigned = assignmentsByStudent.get(row.student_id) ?? [];
      assigned.push({ id: row.class_id, label });
      assignmentsByStudent.set(row.student_id, assigned);
    }
    for (const assigned of assignmentsByStudent.values()) {
      assigned.sort((left, right) => left.label.localeCompare(right.label));
    }
  }

  const options = classes.map((row) => ({
    id: row.id,
    label: className.get(row.id) ?? row.name,
  }));
  const blockedMessage = yearResult.data
    ? options.length === 0
      ? "Add a class under Academic before assigning one."
      : null
    : "Set a current academic year under Academic before assigning a class.";

  return (
    <main className="min-w-0 flex-1">
      <header className="border-b border-line bg-surface px-4 py-5 lg:px-8 lg:py-6">
        <p className="text-xs font-medium text-ink-muted">People / Students</p>
        <h1 className="mt-1 break-words text-xl font-semibold tracking-tight md:text-2xl">
          Students
        </h1>
        <p className="mt-1 text-sm text-ink-secondary">
          Manage student invitations and class assignments.
        </p>
      </header>

      <div className="space-y-6 p-4 lg:p-8">
        <PeopleSubNav />

        <section className="rounded-lg border border-line bg-surface p-5 shadow-card">
          <h2 className="text-lg font-semibold">Add a student</h2>
          <p className="mt-1 text-sm text-ink-secondary">
            With an email we send an invite. Without an email we create a Login ID and claim code.
          </p>
          <div className="mt-4">
            <CreatePersonForm role="student" />
          </div>
        </section>

        <PendingInvites role="student" />

        <div className="flex flex-wrap justify-between gap-4">
          <p className="text-sm text-ink-secondary">
            {students.length} {students.length === 1 ? "student" : "students"}
          </p>
          <BulkImportDialog role="student" />
        </div>

        <DataTable
          columns={[
            { key: "name", header: "Name" },
            { key: "login", header: "Login" },
            { key: "class", header: "Class" },
            { key: "status", header: "Status" },
            { key: "actions", header: "Actions" },
          ]}
          rows={students.map((student) => ({
            id: student.id,
            cells: [
              <span key="name" className="font-medium">
                {student.name}
              </span>,
              <span key="login" className="text-sm">
                {student.loginHandle ? (
                  <>
                    <span className="font-mono">{student.loginHandle}</span>
                    {student.email ? (
                      <span className="mt-0.5 block text-ink-secondary">{student.email}</span>
                    ) : null}
                  </>
                ) : (
                  student.email || "—"
                )}
              </span>,
              (assignmentsByStudent.get(student.id) ?? [])
                .map((row) => row.label)
                .join(", ") || "Not assigned",
              <StatusBadge key="status" label={student.status.toUpperCase()} />,
              <span key="action" className="inline-flex flex-wrap items-center gap-2">
                <AssignPersonButton
                  personId={student.id}
                  personName={student.name}
                  options={options}
                  fieldName="Class"
                  blockedMessage={blockedMessage}
                  isAssigned={(assignmentsByStudent.get(student.id)?.length ?? 0) > 0}
                  assign={assignStudentClass}
                />
                <UnassignPersonButton
                  personId={student.id}
                  personName={student.name}
                  assignments={assignmentsByStudent.get(student.id) ?? []}
                  fieldName="Class"
                  unassign={removeStudentClass}
                />
                {student.isHandleOnly ? (
                  <ResetPersonPasswordButton profileId={student.id} />
                ) : null}
              </span>,
            ],
          }))}
        />

        <div className="border border-line bg-surface p-5">
          <p className="font-medium">Parent Linking</p>
          <p className="mt-1 text-sm text-ink-secondary">
            After students are added, use People → Parents to invite parents and link them to one
            or more students.
          </p>
        </div>
      </div>
    </main>
  );
}
