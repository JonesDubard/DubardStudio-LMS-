# Report Cards Verification Checklist (Phase 2D)

Manual verification checklist and repeatable SQL/RLS checks for the Student (`/reports`) and Parent (`/parent/reports`) report card views, plus Admin/Teacher regression checks.

---

## 1. Prerequisites

### Accounts to sign in as
Prepare one test account per role in the same test school (do not run against production):

- **School Admin** — active `school_admin` membership
- **Teacher** — active `teacher` membership assigned to at least one class-subject
- **Student A** — active `student` membership, enrolled in a class with released grades and attendance
- **Student B** — active `student` membership, enrolled in a class with **no** released grades (ideally one with attendance recorded and/or a second student with neither grades nor attendance)
- **Parent A** — active `parent` membership linked to **Student A** (and optionally a second child, **Student A2**, to test multi-child switching)
- **Parent B** — active `parent` membership linked to **Student B** (a different family)
- **Parent C** (optional) — active `parent` membership with **no** linked children

### Data that needs to exist
- A current academic year and current term (`is_current = true`)
- At least one past term where Student A has at least one released, scored grade (to test the term selector)
- At least one term where Student A has **no** released grades (to test fallback on `?term=<unlisted-term-id>`)
- Released scored grades for Student A in the current term (and ideally an unreleased draft grade to confirm it stays off the card)
- Attendance records for Student A in the current term (present, absent, late)
- Zero attendance records for Student B (or a term with zero attendance) to verify the `attendanceTotal === 0` guard

### RLS policies that must be intact
Before starting browser checks, confirm these policies exist on `public.*` (see Section 5 for the verification query):

| Table | Required Policies |
|---|---|
| `public.grades` | `grades_student_read_released`, `grades_parent_read_released`, `grades_teacher_read`, `grades_admin_all` |
| `public.attendance` | `attendance_student_select`, `attendance_parent_select`, `attendance_teacher_select`, `attendance_admin_select` |
| `public.profiles` | `profiles_self_read`, `profiles_parent_read_children`, `profiles_teacher_read`, `profiles_admin_read` |
| `public.enrollments` | `enrollments_student_read_own`, `enrollments_parent_read`, `enrollments_teacher_read`, `enrollments_admin_all` |
| `public.assessments` | `assessments_student_read`, `assessments_parent_read` |
| `public.parent_children` | `parent_children_parent_read_own`, `parent_children_admin_all` |

---

## 2. Browser Checks (Per Persona)

### Student (sign in as Student A, then Student B)
- [ ] `/reports` renders the report card with school logo/name, **Report Card**, term name, academic year, student name, class name, subject table (`Subject`, `Percentage`, `Letter Grade`), and `Total aggregate` footer (percentage + letter grade + points).
- [ ] Attendance row appears when attendance records exist: `Attendance: <present> present, <absent> absent, <late> late (<percentage>%)` (where late counts as attended).
- [ ] On a term or student with zero attendance records (`attendanceTotal === 0`), attendance shows `No attendance recorded yet for this term` — **never** `0%`.
- [ ] Term selector lists the current term plus past terms with released grades; switching terms updates the URL (`?term=<id>`) and card data.
- [ ] Student with no grades in any term (Student B) sees the empty state: `No released grades yet for <term>. You'll see your report card here once your teachers release grades.`
- [ ] Student with no released grades but with attendance recorded still sees the Attendance section on the card.
- [ ] No Print, Download, or Save as PDF button appears anywhere on `/reports`; read-only note `For a printed copy, contact your school administrator.` is visible at the bottom.
- [ ] `/grades` shows the **View full report card** button in the page header linking to `/reports`.
- [ ] Navigating to `/reports?term=00000000-0000-0000-0000-000000000000` (or `?term=not-a-uuid`) silently falls back to the current term without an error.

### Parent (sign in as Parent A, then Parent C)
- [ ] `/parent/reports` renders the report card for the selected linked child.
- [ ] `ChildSwitcher` displays linked children at the top of `/parent/reports`.
- [ ] Switching children via `ChildSwitcher` updates `?child=<id>` and resets the term to the new child's current term (or most recent graded term if no current term exists).
- [ ] Term selector works and preserves `?child=<id>` in the URL (`/parent/reports?child=<id>&term=<termId>`).
- [ ] Attendance row appears when attendance records exist, and shows `No attendance recorded yet for this term` (never `0%`) when `attendanceTotal === 0`.
- [ ] Multi-child parent (Parent A with Student A and Student A2): switching between children updates student name, class, subjects, aggregate, and attendance for each child.
- [ ] Parent with no linked children (Parent C): sees `No children linked to your account.` empty state.
- [ ] Child with no released grades for the selected term: sees `No released grades yet for <child name> this term.`
- [ ] No Print, Download, or Save as PDF button appears; read-only note `For a printed copy, contact your school administrator.` is visible.
- [ ] `/parent/home` shows the **Full report card →** link in the **Recent grades** section header, linking to `/parent/reports?child=<id>`.
- [ ] `/parent/grades` shows the **View full report card** button in the page header, linking to `/parent/reports?child=<id>`.
- [ ] **Back to grades** link on `/parent/reports` returns to `/parent/grades?child=<id>`.

### Admin (sign in as School Admin)
- [ ] `/admin/reports` loads classes and terms and lists enrolled students as before.
- [ ] Selecting **View Report** opens the modal with subject table, aggregate, attendance, and **Print / Save as PDF** button.
- [ ] Clicking **Print / Save as PDF** opens the print dialog cleanly with school logo and report card content.
- [ ] Navigating to `/parent/reports` as School Admin: *known existing gap (deferred to Tier 8)* — admin sees the parent shell with admin-level data permissions (do not treat as a Phase 2 regression; confirm it does not crash).

### Teacher (sign in as Teacher)
- [ ] `/teacher/reports` loads the teacher's classes/terms and lists students as before.
- [ ] Selecting **View Report** → **Print / Save as PDF** works as before.
- [ ] Navigating to `/parent/reports` as Teacher: sees `No children linked to your account.` empty state and **no** student data.

---

## 3. RLS & URL Tampering Checks

- [ ] **Parent → another family's child:** Signed in as Parent A, open `/parent/reports?child=<Student-B-UUID>`. Confirm it falls back to Parent A's first linked child and shows **zero** data from Student B.
- [ ] **Student → unlisted/teacher-only term:** Signed in as Student A, open `/reports?term=<term-id-with-no-grades-for-student-A>`. Confirm it silently falls back to Student A's current term.
- [ ] **Student → `?student=` tampering:** Signed in as Student A, open `/reports?student=<Student-B-UUID>`. Confirm `?student=` is not read anywhere and only Student A's report card is shown.
- [ ] **Parent → both invalid:** Signed in as Parent A, open `/parent/reports?child=<Student-B-UUID>&term=<other-term-UUID>`. Confirm it falls back on both `child` and `term` to Parent A's first child and current term.
- [ ] **Parent → `/admin/reports`:** Signed in as Parent A, open `/admin/reports`. Confirm redirect away to parent home (blocked by `requirePersonaRole("school_admin")`).

---

## 4. Regression Checks

- [ ] `/admin/reports` → **View Report** → **Print / Save as PDF**: modal renders, print CSS isolates `.report-print-root`, school logo appears.
- [ ] `/teacher/reports` → **View Report** → **Print / Save as PDF**: same as admin.
- [ ] Student `/reports`: no visual regression compared to Phase 1 (only addition is the Attendance section).
- [ ] Parent `/parent/reports`: no visual regression compared to Phase 2B (only addition is the Attendance section).
- [ ] Unreleased draft grades do **not** appear on Student, Parent, Admin, or Teacher report cards.

---

## 5. SQL & Terminal Checks (RLS Verification)

### A. Single Supabase SQL Editor verification block
Run this in the Supabase SQL Editor (replace `<PARENT_USER_UUID>` and `<TENANT_UUID>` with real IDs from your test school):

```sql
-- 1. Verify grades_parent_read_released and grades_student_read_released exist,
--    and list EVERY policy on public.grades so you can confirm no extra policy
--    grants parents broader read access.
SELECT
  policyname,
  cmd,
  roles,
  qual AS using_expression,
  with_check
FROM pg_policies
WHERE schemaname = 'public'
  AND tablename = 'grades'
ORDER BY policyname;

-- 2. Verify public.my_child_ids() exists and inspect its definition
SELECT
  p.proname,
  pg_get_functiondef(p.oid) AS definition
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname = 'my_child_ids';

-- 3. Simulate a parent JWT and confirm my_child_ids() returns ONLY that parent's linked children
BEGIN;
SET LOCAL role = authenticated;
SELECT set_config(
  'request.jwt.claims',
  json_build_object(
    'sub', '<PARENT_USER_UUID>',
    'role', 'authenticated',
    'tenant_id', '<TENANT_UUID>',
    'app_roles', json_build_array('parent')
  )::text,
  true
);

SELECT * FROM public.my_child_ids();

-- Confirm parent can only read released grades for their own linked children
SELECT id, student_id, assessment_id, score, released_at
FROM public.grades;
ROLLBACK;
```

**Expected results:**
1. `pg_policies` on `public.grades` shows only: `tenant_isolation` (restrictive), `grades_admin_all`, `grades_teacher_read`, `grades_teacher_insert`, `grades_teacher_update`, `grades_student_read_released`, and `grades_parent_read_released`. No other policy allows `parent` to `SELECT` grades.
2. `my_child_ids()` filters `parent_children` by `parent_id = auth.uid()`, `tenant_id = jwt_tenant_id()`, and `is_active_member(..., 'parent')`.
3. Under the simulated parent JWT, `my_child_ids()` returns only Parent A's linked `student_id`s, and `SELECT ... FROM public.grades` returns only rows where `student_id` is in that set and `released_at IS NOT NULL`.

### B. Student RLS verification block (Supabase SQL Editor)
Replace `<STUDENT_USER_UUID>` and `<TENANT_UUID>`:

```sql
BEGIN;
SET LOCAL role = authenticated;
SELECT set_config(
  'request.jwt.claims',
  json_build_object(
    'sub', '<STUDENT_USER_UUID>',
    'role', 'authenticated',
    'tenant_id', '<TENANT_UUID>',
    'app_roles', json_build_array('student')
  )::text,
  true
);

-- Should return ONLY this student's released grades
SELECT id, student_id, assessment_id, score, released_at
FROM public.grades;

-- Should return ONLY this student's attendance
SELECT student_id, date, status
FROM public.attendance;
ROLLBACK;
```

### C. Optional `curl` check against Supabase REST API
Using a real parent access token (`$PARENT_JWT`) and an unlinked student's ID (`$OTHER_STUDENT_ID`):

```bash
curl -sS \
  -H "apikey: $NEXT_PUBLIC_SUPABASE_ANON_KEY" \
  -H "Authorization: Bearer $PARENT_JWT" \
  "$NEXT_PUBLIC_SUPABASE_URL/rest/v1/grades?select=id,student_id,score,released_at&student_id=eq.$OTHER_STUDENT_ID"
```

**Expected output:** `[]`

---

## 6. Known Deferred Items

- **Persona gate on student and parent layouts:** `app/(student)/layout.tsx` and `app/(parent)/layout.tsx` do not call `requirePersonaRole`. A School Admin visiting `/parent/reports` sees the parent shell with admin-level permissions. Deferred to Tier 8.
- **No Reports item in `ParentNav`:** Intentional. The mobile dock stays at 4 items; parents reach `/parent/reports` from `/parent/home` (**Full report card →** in Recent grades) and `/parent/grades` (**View full report card** in the header).
- **Print / PDF request for students and parents:** Out of scope; print/download remains admin/teacher-only.

---

## 7. Sign-Off Checklist

- [ ] All student checks pass
- [ ] All parent checks pass
- [ ] All admin regression checks pass
- [ ] All teacher regression checks pass
- [ ] All RLS checks pass
- [ ] No visual regressions
