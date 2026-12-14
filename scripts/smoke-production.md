# Care Academy production read-only smoke test

Use this checklist after the migration verification query passes and the application fixes are deployed.

## Safety rules

- Use only approved demo credentials from the team's secure source. Do not put credentials in this document, terminal history, screenshots, or issue comments.
- Sign-in/sign-out may create or refresh an Auth session. These steps must not create, update, or delete profiles, memberships, invitations, classes, assignments, enrollments, or other tenant data.
- Navigate and load pages only. Do not click create, invite, reset-password, assign, save, delete, or other action controls.
- If an account is unavailable, skip that role and report it. Do not create or modify an account to complete this test.
- This manual check is for Care Academy production. Any E2E fixture that creates or deletes accounts must run only against local Supabase or `pilot1.terralearn.space`, never production.

## Before starting

1. Confirm the production migration verification query returned `PASS` for every required function and helper.
2. Open a private browser window and the browser console. Keep the Vercel runtime logs available in a separate window.
3. Record the test start time and timezone. For each page, note whether it rendered, showed an expected empty state, or failed.

## Admin

Sign in with the approved demo admin account. Load each page without using its action controls:

- `/admin/dashboard`
- `/admin/people/parents`
- `/admin/people/teachers`

Confirm each page renders without “Something went wrong.” Empty states are acceptable where there is no data.

## Teacher

Sign out, then sign in with the approved demo teacher account. Load:

- `/teacher/home`
- `/teacher/classes`

Confirm each page renders. An empty class state is acceptable if the demo teacher has no assignments.

## Student

Sign out, then sign in with the approved student account for `careacademy-s-3`. Load:

- `/feed`
- `/grades`

Confirm the feed renders, including its expected empty or unassigned state if applicable, and that neither page shows the generic error screen.

## Parent

Sign out, then sign in with the approved demo parent account. Load:

- `/parent/home`

Confirm the page renders, including an expected empty state if applicable.

## Record failures

For every failed page, record:

- Role and route
- Approximate time and timezone
- Exact visible error and any digest shown on the page
- Relevant browser-console or network error
- Matching Vercel runtime-log error and digest, if available

Do not include credentials, cookies, access tokens, claim codes, or other secrets in the report. Sign out of the demo account when finished.
