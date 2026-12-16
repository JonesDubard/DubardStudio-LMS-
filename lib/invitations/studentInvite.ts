// A School Admin resends a pending student invite the same way teachers and
// parents are resent (US-030 / US-033.1): same invitation, new link, 7 new days.
import type { InviteResult } from "./sendInvite";
import {
  resendSchoolInvite,
  teacherInviteError,
  type Caller,
  type TeacherInviteDeps,
} from "./teacherInvite";

/** "Resend" on a pending student invite: same invitation, new link, 7 new days. */
export function resendStudentInvite(
  caller: Caller,
  invitationId: string,
  deps: TeacherInviteDeps,
): Promise<InviteResult> {
  return resendSchoolInvite(caller, invitationId, "student", deps);
}

/** The sentence a School Admin sees for each refusal code. */
export function studentInviteError(code: string): string {
  switch (code) {
    case "not_school_admin":
      return "Only a School Admin of this school can invite students.";
    case "already_member":
      return "This person is already a student at your school.";
    case "no_open_invite":
      return "That invite is no longer open. The student may have accepted it already.";
    default:
      return teacherInviteError(code);
  }
}

/** Shown when the invitation was saved but the email did not go out. */
export const STUDENT_INVITE_NOT_SENT =
  "The invite was saved, but the email did not go out. Use Resend under Pending invitations.";
