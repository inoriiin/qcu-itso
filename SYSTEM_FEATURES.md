# QCU ITSO Intellectual Property System — Features

**Quezon City University · Innovation and Technology Support Office**
Live site: https://inoriiin.github.io/qcu-itso/ · Contact: itso@qcu.edu.ph

This document describes what the system does in plain language, organized by who uses it. For technical details see `TECHNICAL.md`.

---

## Access and sign-in

- **Sign in with Google only.** There are no passwords in the system.
- **Invitation-only.** Only email addresses on ITSO's approved list (managed on the Security page) can enter; anyone else sees a "Not authorized" page with the ITSO contact email.
- **Privacy notice.** Before first use, every person reads a Data Privacy Act notice and clicks "I have read and agree"; the time is recorded.
- **Legal-name onboarding.** On first sign-in everyone enters their legal name (given, middle, family, suffix) exactly as it should appear on IPOPHL filings and certificates.
- **Three applicant classifications**, chosen during onboarding (and changeable later):
  - **QCU Student** — college and program required (cascading lists); Student ID optional (`xx-xxxx` format when given).
  - **QCU Faculty / Staff** — office or department required; college optional.
  - **External (Non-QCU)** — organization or institution required (e.g. a company, another school, or "Independent inventor").
- **Update information** — users can correct their own name and classification details anytime from the profile menu.
- **Deactivated accounts** lose access immediately but keep their history.

---

## Applicant features

- **Submit a paper** with title, filing type (**Copyright, Patent, Utility Model, Industrial Design**), a Google Drive folder link, the classification it is filed under (shown read-only from their profile: college/program for students, office for staff, organization for external applicants; staff may optionally pick a college), and a Student ID field (optional, prefilled).
- **Document sharing instructions** — a popup explains exactly how to share the Drive folder with ITSO only, and the applicant confirms a checkbox before submitting.
- **Co-authors** — any number of co-authors with an optional email each; co-authors get email updates about the work even without an account.
- **My papers** — a table of the applicant's own filings with reference number (`ITSO-YYYY-NNNN`), type, status, dates and SER deadline; search and filters.
- **Paper details drawer** — full status timeline, filing information, remarks from ITSO, documents link, deadlines and history.
- **Status tracking** — Under Review → Submitted to IPOPHIL → Revisions Needed / Passed → Received eSOA → Paid → Approved with Certificate (or Withdrawn / Disapproved).
- **Substantive Examination deadline** — for Patent, Utility Model and Industrial Design filings, the 18-month SER deadline is shown and re-calculated if the filing date changes. **Copyright filings have no SER.**
- **Formality defects** — ITSO notices appear with their 60-day deadline, details text and a reply box; rounds are labelled "1st Formality Defect", "2nd Formality Defect", and so on. (Not used for Copyright.)
- **Certificates** — when approved, the e-Certificate Drive link appears in the record and an approval email arrives.
- **Broken Drive link** — applicants can report or be told a link is inaccessible, and replace it from the same drawer.
- **Events** — see announced ITSO events and register; registration status (pending / approved / declined) is shown.
- **Notifications bell** — unread count, refreshes every minute, plus an email for every event that matters to them.
- **Dark mode** — profile menu toggle; each device remembers its choice.
- **Contact ITSO** — the "Not authorized" screen and contact button copy itso@qcu.edu.ph to the clipboard.

---

## Admin features (ITSO staff)

Everything an applicant sees is available to admins across **all** records:

- **All papers table** — every submission with applicant name and classification, reference number, type, status, dates and SER deadline.
- **Filters** — search, college or classification (including "QCU Faculty / Staff" and "External (Non-QCU)" buckets), program, status, filing type, filing-date range; **totals and stat cards follow the filters**.
- **Status management** — set any status: Under Review, Submitted to IPOPHIL, Revisions Needed, Passed, Received eSOA, Paid, Approved with Certificate, Withdrawn, Disapproved. Remarks can be sent together with the status change and appear in the status email.
- **Date of filing** — filled automatically (Philippine date) when a paper reaches *Submitted to IPOPHIL*; admins can enter or correct it. Correcting it recalculates the SER deadline.
- **SER handling** — the 18-month Substantive Examination Request deadline appears in the table and record; admins mark it handled or not required with a resolution note. **Copyright filings are exempt** — no SER is created or shown.
- **Formality defects** — record a defect round (1st, 2nd, …) with the notice date and details; the system sets the 60-day deadline, emails the applicant and co-authors, tracks the applicant's reply, and marks it resolved. Not available for Copyright.
- **Certificates** — attach the e-Certificate link; the approval email goes out in ITSO's wording.
- **Broken-link reports** — admins can flag a Drive link to the applicant (with a note) or clear an existing report.
- **Edit papers** — title, type, authors, Drive link, remarks.
- **Archive and restore** — archive records out of the active list and restore them; submissions are **auto-archived 10 years** after completion or last activity.
- **Exports** — the filtered list exports to **CSV, Excel and PDF** (PDF carries the QCU header), including reference, title, applicant, classification, affiliation, student ID, college/program, authors, type, status, dates and SER deadline.
- **Analytics** — totals and status breakdown, filings by week / month / year charted by college or classification (staff and external counted as their own buckets), per-college breakdown, quick insights (e.g. top college, awaiting review), and a recent-activity feed.
- **Overview** — greeting, key totals, review queue, latest submissions, announcements.
- **Events module** — create/edit events with title, activity type (IP Awareness, Patent Search, Patent Drafting, combinations, or Others with a custom label), mode (Onsite / Online with venue or link), date, time, duration, expected participants and demographics; every active applicant is announced by email. Registrations are approved or declined (the applicant is emailed). Includes event filters, search, and a downloadable **event log** for reporting.
- **Whitelist management** — add or deactivate **applicant** accounts ("Add applicant email"). Admins cannot create or remove admins.
- **Delete submissions** — not available to ordinary admins (Super Admin only).

---

## Super Admin features (ITSO head / system owner)

Everything an Admin can do, plus:

- **Admin and Super Admin accounts** — add, edit and deactivate admin-level whitelist entries.
- **Admin action log** — a searchable, filterable record of every admin action (status changes, filing dates, remarks, defects, certificates, archive/restore, broken links, registration decisions, account changes, deletions) with who did it and when.
- **Delete submissions** permanently.

---

## Automatic emails and reminders

Every applicant-facing action produces an email (owner, co-authors and admins each get appropriately worded versions):

- Submission received (to the applicant) and new-submission alert (to admins)
- Every status change, with type-specific wording and the ITSO remark attached
- Filing recorded, with the 18-month SER deadline (not for Copyright)
- Remarks from ITSO
- Formality defect notices with the 60-day deadline
- Certificate attached (approval email)
- Event announcements and registration received / approved / declined
- Broken Drive link reports and link updates
- **Deadline reminders**, sent daily at 9:00 AM Philippine time:
  - SER: monthly, starting one month before the deadline, until handled
  - Formality defects: 30 days before, 7 days before, and on the due date

All emails are logged in the system with a delivery status (sent / failed / skipped) so ITSO can verify each person was notified.

---

## Scope boundaries

What the system deliberately does **not** do:

- **No file uploads** — documents stay in the applicant's Google Drive; the system stores only the folder link.
- **No passwords** — sign-in is Google only.
- **No chat or messaging** — communication is via remarks on filings and email.
- **No data migration from paper records** — the new system takes filings from an agreed start date.
- **Records retention** — filings are archived automatically 10 years after completion or last activity; archived records stay viewable in the Archives list.
