# TerraLearn — Product Definition

*Note: Product vision, problem statement, and out-of-scope boundaries below are sourced from the project brief (`docs/prd.md` is not present in this repository). Every feature claim is grounded in the Phase 1 codebase inventory.*

## What TerraLearn is

TerraLearn is a multi-tenant, white-label academic delivery layer built for K-12 schools in Liberia. Each school runs at its own web address with its own logo and colours, where teachers publish lessons, collect assignments, record grades and attendance, and generate term report cards; students read lessons on their phones, save lessons for offline reading, and hand in work; and parents check their child's homework, released grades, attendance, and report cards from one place.

## What TerraLearn is not

TerraLearn is focused strictly on day-to-day academic delivery. It is not a full school administration suite, a live classroom tool, or a testing engine. Specifically:

- It does not replace the school's School Management System (SMS) for fees, enrollment, or payment collection.
- It does not do live video conferencing.
- It does not do auto-graded quizzes or timed digital exams.
- It does not do gradebook analytics or BI dashboards.

## The problem TerraLearn solves

Many K-12 schools already run a School Management System for administration, fees, and enrollment, yet still have no structured way to deliver daily academic work to students and parents. Teachers fall back on WhatsApp groups and email, where lessons get buried, parents miss due dates, students lose access to lessons on weak connections, and term report cards arrive late. TerraLearn fills that gap with a white-label, low-bandwidth academic delivery layer built for schools that already run an SMS.

## Who uses TerraLearn

**Platform Admin.** The DubardStudio team operates the platform layer. Platform Admins provision new schools with their own subdomain and default academic setup, invite and manage School Admins, set each school's subscription status (trial, active, suspended, or cancelled), and review the append-only audit log.

**School Admin.** The principal or head administrator prepares and oversees the school. School Admins configure branding (school logo, header logo, and primary and secondary colours), set up academic years, terms, classes, subjects, and courses, track setup progress, onboard teachers, students, and parents (by email invite, Login ID with a one-time claim slip, or bulk CSV for teachers and students), assign teachers to class-subjects and place students in classes, link parents to their children, post school announcements on the notice board (without push or email notifications), oversee daily class attendance, and print or save term report cards as PDF.

**Teacher.** Teachers run daily instruction for their assigned classes and subjects. They create, edit, duplicate, and publish lessons with file attachments (PDF, Word, PowerPoint, or images under 10 MB) and YouTube, Vimeo, or Google Drive video links; create and edit assignments, quizzes, tests, and exams; grade digital assignment submissions and enter scores for paper-based quizzes, tests, and exams before releasing marks; mark daily class attendance; post announcements for their school; and print or save term report cards as PDF.

**Student.** Students use TerraLearn primarily on a phone to keep up with classwork. They view upcoming and overdue assignments and published lessons on their home feed, browse their classes and courses, download lesson files or open video links, save published lessons to their device for offline reading, hand in assignment answers and files (PDF, Word, or images under 10 MB), and check their released grades and on-screen, read-only term report card.

**Parent.** Parents have a dedicated, read-only sign-in to stay informed about their linked child or children. They can switch between multiple linked children, view upcoming and overdue assignments (view-only), check current-term attendance totals, read released grades with teacher feedback, view the on-screen, read-only term report card, and open or save their child's published lessons for offline reading.

## How TerraLearn works with the school's SMS

TerraLearn complements a school's existing School Management System. The SMS continues to own fees, enrollment administration, and payment records, while TerraLearn owns the academic delivery layer — lessons, assignments, student submissions, grades, daily class attendance, report cards, and parent visibility. Both systems serve a clear purpose, and neither replaces the other.

## What makes TerraLearn different

- **Built for low-cost Android phones on 2G/3G connections.** TerraLearn runs as an installable web app (PWA) where students and parents can save published lessons and their downloadable files directly to their device and read them later without an active connection.
- **Full white-label identity for every school.** Each school gets its own subdomain, school logo, header logo, and primary and secondary colours, configured by the School Admin without engineering work.
- **Parent access as a first-class role.** Parents sign in with their own account to see their child's upcoming and overdue assignments, released grades, term attendance, and report card, with a built-in switcher for families with more than one child.
- **Paper-quiz grading built into the workflow.** Teachers enter scores for paper-based quizzes, tests, and exams directly in a class grade roster alongside digital assignment submissions, keeping all marks in one term report card.
- **K-12 academic structure.** Work is organized around academic years, terms, classes, subjects, and courses, matching how K-12 schools operate each term.
- **Designed to pair with an existing School Management System.** TerraLearn focuses on academic delivery so schools can keep their current SMS for fees, enrollment, and administration.
