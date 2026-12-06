// US-033.1: a School Admin invites a parent by email with the shared send-invite function
// (US-008b), the same way teachers are invited (US-030). The parent's children are linked
// on the Parents page once the parent has joined (US-033.2).
// US-033.3: a parent who is already in this school gets no new invite. The database refuses
// with already_member, and the admin links the new child to the existing parent instead.
// Server only: deps.db and deps.read must be the service-role client.
import type { InviteResult } from "./sendInvite";
import {
    inviteToSchool,
    resendSchoolInvite,
    teacherInviteError,
    type Caller,
    type TeacherInviteDeps,
} from "./teacherInvite";

/** Invite one parent into the caller's own school. New invitations only (no duplicates). */
export function inviteParent(caller: Caller, email: string, deps: TeacherInviteDeps): Promise<InviteResult> {
    return inviteToSchool(caller, email, "parent", deps);
}

/** "Resend" on a pending parent invite: same invitation, new link, 7 new days. */
export function resendParentInvite(
    caller: Caller,
    invitationId: string,
    deps: TeacherInviteDeps,
): Promise<InviteResult> {
    return resendSchoolInvite(caller, invitationId, "parent", deps);
}

/** The sentence a School Admin sees for each refusal code. */
export function parentInviteError(code: string): string {
    switch (code) {
        case "not_school_admin":
            return "Only a School Admin of this school can invite parents.";
        case "already_member":
            return "This person is already a parent at your school. Select them in the list below to link a child. No new invite is needed.";
        case "no_open_invite":
            return "That invite is no longer open. The parent may have accepted it already.";
        default:
            return teacherInviteError(code);
    }
}

/** Shown when the invitation was saved but the email did not go out. */
export const PARENT_INVITE_NOT_SENT =
    "The invite was saved, but the email did not go out. Use Resend under Pending invitations.";
