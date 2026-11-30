# QCU ITSO Intellectual Property System — Technical Documentation

**Quezon City University · Innovation and Technology Support Office**
Live site: https://inoriiin.github.io/qcu-itso/ · Repository: `inoriiin/qcu-itso` · Office contact: itso@qcu.edu.ph

This document covers how the system is built, how its database is organized, how it is secured, which outside services it depends on, how to transfer it to new owners, and how to develop and maintain it. For a plain-language description of what the system does, see `SYSTEM_FEATURES.md`.

---

## Contents
1. [Overview](#1-overview)
2. [Tech stack and project layout](#2-tech-stack-and-project-layout)
3. [Database](#3-database)
4. [Security features and known limitations](#4-security-features-and-known-limitations)
5. [Third-party services](#5-third-party-services)
6. [Transfer / takeover guide](#6-transfer--takeover-guide)
7. [Development and maintenance](#7-development-and-maintenance)

---

## 1. Overview

The ITSO Intellectual Property System is the web application Quezon City University's Innovation and Technology Support Office uses to receive, track and process intellectual property filings — Copyright, Patent, Utility Model and Industrial Design — on their way to IPOPHL. Applicants (QCU students, QCU faculty/staff, and external applicants) sign in with Google, submit their works as links to Google Drive folders, and follow each filing through statuses, remarks, formality defects, deadlines and certificates. ITSO staff (Admins) manage every submission, deadline, event and account; a Super Admin additionally manages admin accounts and can read a full action log.

The system also sends email notifications for every meaningful event (status changes, remarks, certificates, deadline reminders, event announcements and registration decisions), produces reports and exports, and automatically archives records after a 10-year retention period.

**Architecture in one sentence:** a static single-page React app hosted on GitHub Pages talks directly to a Supabase Postgres database whose Row Level Security policies, triggers and scheduled jobs enforce all business rules, plus a small Deno Edge Function that sends email.

---

## 2. Tech stack and project layout

| Layer | Technology / version | What it is used for |
|---|---|---|
| UI framework | React 18 (`^18.3.1`) + TypeScript (`^5.6.3`) | Entire user interface; single-page application |
| Build tool | Vite 5 (`^5.4.11`) | Dev server and production build; `VITE_BASE` sets the GitHub Pages sub-path |
| Styling | Plain CSS | `src/index.css`, `src/enhancements.css`, `src/dark-manual.css` |
| Dark theme | `scripts/gen-dark.mjs` (Node) | Generates `src/dark.css` from the light CSS at `predev`/`prebuild`; never edit `dark.css` by hand |
| Fonts / icons | Google Fonts: DM Sans, Manrope, Material Symbols Outlined | Loaded in `index.html` / `src/index.css` |
| Database | Supabase Postgres | All data; business rules live in triggers and functions |
| Extensions | pg_cron, pg_net | Scheduled jobs; HTTP calls from the database to the email function |
| Authentication | Supabase Auth + Google OAuth | "Sign in with Google" only; no passwords |
| Authorization | Postgres Row Level Security | Per-table policies decide exactly who can read/write which rows |
| API | PostgREST via `@supabase/supabase-js` (`^2.119.0`) | All frontend reads/writes (`src/lib/db.ts`) |
| Email | Supabase Edge Function (Deno): `supabase/functions/send-notifications/index.ts` | Sends via Gmail SMTP, or Resend if Gmail secrets are absent |
| Exports | SheetJS `xlsx` (CDN tarball, `0.20.3`), `jspdf` (`^2.5.2`) + `jspdf-autotable` (`^3.8.4`) | CSV / Excel / PDF exports, lazy-loaded on demand |
| Documents | Google Drive links | Applicants share a Drive folder; the system stores only the link |
| Hosting / CI | GitHub Pages + GitHub Actions | `.github/workflows/deploy-pages.yml` builds and publishes on every push to `main` |

### Project layout
```
src/
  App.tsx                 Main application (all workspace pages)
  LoginScreen.tsx         Sign-in page
  main.tsx                Entry point
  lib/supabase.ts         Supabase client + live/offline detection
  lib/db.ts               All database reads/writes
  lib/contact.ts          ITSO contact email + copy helper
  index.css               Base light theme
  enhancements.css        Component styles layered on top
  dark-manual.css         Hand-written dark overrides
  dark.css                GENERATED dark theme — do not edit
scripts/
  gen-dark.mjs            Builds dark.css before every dev/build
public/brand/             QCU seal + ITSO logo (site, emails, PDFs)
supabase/
  ITSO_full_schema.sql    One-file database setup for new projects
  schema.sql, fixup.sql, phase3…phase16_*.sql   Individual migrations (history)
  functions/send-notifications/index.ts         Email Edge Function
  tests/rls_cross_access_test.sql               RLS regression test
.github/workflows/deploy-pages.yml              Automatic deployment
TECHNICAL.md              This document
SYSTEM_FEATURES.md        Plain-language feature description
ITSO_System_Feature_Spec.md                     Original feature specification
QCU Structure.md          College/program reference list
```

### Offline / demo mode
If the app is built without Supabase keys it runs a self-contained demo mode that stores data in the browser's `localStorage` (`itso.*` keys) and shows a role switcher. This exists only for development and demos; real use always runs against Supabase.

---

## 3. Database

Single-file setup: `supabase/ITSO_full_schema.sql` (run once on an empty project — see section 6). The individual migration files it was assembled from are kept in `supabase/` for history.

### Enums
- `user_role`: `student` (applicant), `admin`, `super_admin`
- `account_status`: `active`, `inactive`
- `applicant_type`: `student`, `staff`, `external`
- `filing_type`: `Copyright`, `Patent`, `Utility Model`, `Industrial Design`
- `submission_status`: `Paper Submitted` (deprecated, kept for history), `Under Review`, `Submitted to IPOPHIL`, `Revisions Needed`, `Passed`, `Received eSOA`, `Paid`, `Approved with Certificate`, `Withdrawn`, `Disapproved`
- `problem_type`: `Substantive Examination Request`, `Formality Defect`
- `problem_status`: `open`, `resolved`
- `event_activity_type`: IP Awareness, Patent Search, Patent Drafting, combinations, `Others`
- `event_mode`: `Onsite`, `Online`
- `registration_status`: `pending`, `approved`, `declined`

### Tables (17)
| Table | Purpose | Key columns |
|---|---|---|
| `authorized_emails` | Sign-in whitelist | email, role, status, added_by_email, `privacy_consented_at` |
| `students` | Applicant profiles (all classifications) | email, name parts, `applicant_type`, `student_id_number` (nullable), `affiliation`, `college_id`, `program_id`, `profile_completed_at` |
| `admins` | Admin / Super Admin profiles | email, full_name, role |
| `colleges` / `programs` | QCU colleges and programs (seeded, 5 + 9) | name; programs → college_id |
| `submissions` | IP filings | reference_number `ITSO-YYYY-NNNN`, title, filing_type, current_status, drive_folder_link, filing_date, applicant_type + affiliation snapshot, college_id/program_id (nullable), student_submitted_id_number, last_activity_at, archived, broken-link report fields |
| `submission_authors` | Authors/co-authors per filing | name, optional email (normalized), role stamped by the database |
| `status_history` | Append-only status timeline per filing | written only by trigger |
| `remarks` | ITSO remarks per filing | with_status flag rides along in the status email |
| `certificates` | e-Certificate records | file_reference (Drive link), https constraint |
| `problems` | Deadline items (SER / formality defects) | problem_type, status open/resolved, deadline, resolved_date, resolution_note |
| `formality_defects` | Defect rounds | round number, notice_date, details, deadline = notice + 60 days |
| `formality_defect_comments` | Applicant replies to defects | author stamped by the database |
| `notifications_log` | In-app bell feed **and** email outbox | recipient_email (`'admin'` = all admins), type, payload jsonb, read_at, delivery_status (pending / sending / sent / failed_* / skipped) |
| `admin_action_log` | Audit trail | written only by `trg_z_audit_*` triggers; Super Admin read |
| `events` | ITSO events | title, activity type, mode, venue/link, date/time, duration, participants, sector |
| `event_registrations` | Registrations | event_id, owner, status pending/approved/declined |

### Important functions / RPCs
- Identity/role: `auth_email()` (verified JWT email), `my_role()`, `is_admin()`, `is_super_admin()`, `my_student_id()`, `acting_admin()`
- Profile: `my_profile()`, `complete_my_profile()` (one-time onboarding guard, 9-arg, per-classification validation), `update_my_profile()`, `my_privacy_consent()`, `record_privacy_consent()`
- Submissions: `set_reference_number()`, `guard_submission_insert` trigger (non-admins can't set status/filing/archive fields), `default_filing_date()`, `submission_payload()` (full email payload, LEFT JOINs), `announce_submission()` (new-submission emails after authors are inserted)
- Deadlines: `maybe_create_ser()` (filing date + 18 months; **Copyright returns early**), `set_defect_deadline()` (notice + 60 days), `reject_copyright_defect()`, `defect_label()`, `send_deadline_reminders()`, `auto_archive_submissions()`
- Links/events: `report_broken_link()`, `update_my_drive_link()`, `clear_broken_link()`
- Notifications: `notify()`, `notify_submission()` (owner + distinct co-author emails), `notify_*` trigger functions for submissions, remarks, certificates, defects, events, registrations; `mark_notifications_read(uuid[])` (the only way to set `read_at`)
- Audit: `write_audit()` / `trg_z_audit_*` triggers — the only writers to `admin_action_log`; `log_admin_action()` execute revoked from roles
- Email outbox: `claim_pending_notifications(limit)` (`FOR UPDATE SKIP LOCKED`, expands `admin` recipient), `dispatch_emails_now()` trigger → pg_net → Edge Function

### Triggers (key ones)
- `trg_notify_*` / `notify_*` — create `notifications_log` rows on submissions insert/status change, remarks, certificates, defects, events, registration decisions
- `trg_a_ser_on_filing` — fires alphabetically before the status-email trigger so the SER problem exists when the email payload is built; no-op for Copyright
- `trg_0_guard_submission_insert` — submission insert guard
- `trg_z_audit_*` — trigger-written admin action log
- `trg_dispatch_emails_now` — instant email dispatch via pg_net on outbox insert
- `log_status_change` — status history
- `submission_author_email_normalize`, attribution stamping, `bump_submission_activity`

### Scheduled jobs (pg_cron)
- `itso-email-dispatch` — every 5 minutes; calls the `send-notifications` Edge Function with `x-cron-secret` (retry/backup path for instant dispatch)
- `itso-daily` — 01:00 UTC (= 09:00 Philippine time); `send_deadline_reminders()` (SER monthly from one month before deadline; defects at 30d/7d/due) + `auto_archive_submissions()` (10 years)

### Email outbox design
`notifications_log` is both the in-app bell feed and the email queue. Rows are created only by triggers/jobs. A statement-level trigger invokes the Edge Function instantly through pg_net; the 5-minute cron is the retry path. The function atomically claims rows (`claim_pending_notifications` → `delivery_status='sending'`) before sending, so overlapping runs never double-send. `delivery_status` records the outcome; `admin` recipients are expanded to all active admin emails at send time.

---

## 4. Security features and known limitations

The model is **deny-by-default, enforced in the database**. The website is only a UI; every permission decision happens in Postgres, so calling the API directly with the public anon key gives exactly the same restrictions.

### Features
- **Google OAuth sign-in only** — no password database to leak; Google's 2-Step Verification and login protection apply.
- **Email whitelist (`authorized_emails`)** — signing in is not enough; the email must be whitelisted *and* active to get a role. Unknown accounts see "Not authorized" and the database returns nothing.
- **Instant deactivation at the database** — an inactive whitelist row loses its role and read access to its own submissions and notifications on the next request.
- **Role-based RLS on all 17 tables** — applicants read only their own rows; only Super Admins manage admin accounts and read the action log; only Super Admins delete submissions.
- **Identity from the verified token** — `auth_email()` reads the signed JWT, never request data; users cannot impersonate others.
- **Ownership checks on writes** — submissions insert only for the caller's own profile; co-author edits only on own non-archived papers; registrations only for oneself and always start `pending`.
- **Submission insert guard** — non-admins cannot set status, filing date, archive flags or reference number; applicant filings always start clean at Under Review; classification fields are validated.
- **Hardened functions** — privileged functions are `SECURITY DEFINER` with fixed `search_path = public`, validate the caller and input (name required, student ID `xx-xxxx`, valid program/college, links must be `https://`).
- **Locked-down internal helpers** — `notify`, `submission_payload`, reminders, archiving, `claim_pending_notifications`, `dispatch_emails_now`, `log_admin_action` have EXECUTE revoked from `anon`/`authenticated`.
- **Trigger-written audit trails** — `status_history` and `admin_action_log` are written only by triggers; every admin action and whitelist change is recorded with the admin's verified email; the whitelist audit is automatic. Nobody can add or shape log entries.
- **Notification privacy** — users read/mark-read only rows addressed to their own email; `mark_notifications_read` is the only writer of `read_at`; the shared `admin` inbox is visible only to admins.
- **Protected email function** — rejects calls without the correct `x-cron-secret` (401); the service-role key exists only inside the function.
- **No double-sending** — atomic claiming of outbox rows before send.
- **Email content escaping** — every user-supplied value is HTML-escaped before entering an email.
- **Co-author email safety** — addresses normalized and format-checked in the database; co-author emails contain no workspace link.
- **Business rules in the database** — Copyright defects rejected by trigger; deadlines and reference numbers computed in the database.
- **HTTPS-only links + `safeUrl()`** — Drive/certificate/event links must start with `https://` (DB constraint); the app refuses to render non-http(s) hrefs.
- **Attribution stamping** — author roles, remark/comment authors and whitelist "added by" are stamped by the database, not trusted from the client.
- **Data Privacy Act consent** — every account must read the privacy notice and click agree once; timestamped in `authorized_emails.privacy_consented_at`.
- **Secrets out of code** — keys live in GitHub Secrets and Edge Function secrets; `.env.local` and `supabase/cron_secret.local.txt` are git-ignored.
- **No file uploads** — only Drive links are stored; no malware hosting or document storage on ITSO's side.
- **RLS cross-access test** — `supabase/tests/rls_cross_access_test.sql` impersonates every role (applicant, other applicant, deactivated, unknown, anonymous, admin, super admin), attempts 50+ forbidden actions inside a rolled-back transaction, and must print **ALL RLS TESTS PASSED**.

### Known limitations
- **Drive sharing is not enforceable** — the app instructs applicants to share only with itso@qcu.edu.ph (Restricted) but cannot verify their Drive settings.
- **Free Supabase plan** — no automatic backups and projects pause after 7 days of inactivity (the 5-minute cron keeps it awake); the Pro plan adds daily backups and removes pausing.
- **Gmail sending limit** — ~500 emails/day (free Gmail; ~2,000 on Workspace). Resend's free tier is 3,000/month.
- **Existing links** — the https-only constraint applies to new/edited rows; old non-https links must be found and fixed manually (see troubleshooting).
- **DPO review recommended** — QCU's Data Protection Officer should approve the privacy notice wording and decide export permissions.
- **Google OAuth Testing mode** — until the consent app is published, only listed test users (max 100) can sign in.

---

## 5. Third-party services

| Service | Purpose | Account needed | Free tier / limits | Secrets/settings held there |
|---|---|---|---|---|
| **Supabase** | Database, auth, RLS, scheduled jobs, Edge Function | Supabase org owner | Free OK to start; pauses after 7 days idle; no backups | Project URL, anon key, service-role key (function only), Edge Function secrets, cron secret |
| **Google Cloud (OAuth)** | Sign in with Google | Google account owning the Cloud project | Free | OAuth client ID/secret; consent screen; authorized redirect URI |
| **Gmail SMTP** | Sends system email | Sending Google account, 2-Step Verification + App Password | ~500 emails/day (Gmail), ~2,000 (Workspace) | `GMAIL_USER`, `GMAIL_APP_PASSWORD` |
| **Resend** (fallback) | Sends system email via API | Resend account + verified domain (DNS via QCU IT) | 3,000 emails/month | `RESEND_API_KEY`; verified domain records |
| **GitHub** | Source code, Pages hosting, Actions deploy | GitHub account with repo admin | Free for public repos | Secrets `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY`; variable `VITE_BASE` |
| **Google Drive** | Applicants' documents | Each applicant's own Drive | Free | Nothing — only links are stored |

Only one email provider is needed: if `GMAIL_USER` + `GMAIL_APP_PASSWORD` are set the function uses Gmail; otherwise Resend.

---

## 6. Transfer / takeover guide

Two situations:

- **A. Keep the existing Supabase project.** The current owner invites the new owner (Supabase → Organization → Team → Invite, role *Owner*) and transfers the GitHub repository (Repo → Settings → Transfer) or adds them as admin. Then rotate all secrets (6.6) and remove the previous owner everywhere.
- **B. Rebuild on new accounts** (e.g. QCU-owned Supabase and GitHub). Follow 6.1–6.7 in order.

Keep every value created below in a password manager. Never commit them.

### 6.1 Create the Supabase project
1. https://supabase.com → **New project**; name e.g. `qcu-itso`, strong DB password, region closest to the Philippines (Singapore).
2. Note from **Project Settings → API**: Project URL (`https://<project-ref>.supabase.co`), anon public key, and the project ref. The service_role key stays secret and is never needed outside the Edge Function.

### 6.2 Enable extensions
**Database → Extensions** → enable **pg_cron** and **pg_net**.

### 6.3 Create a cron secret
A random 64-character password shared between the database and the Edge Function:
```powershell
-join ((48..57)+(65..90)+(97..122) | Get-Random -Count 64 | % {[char]$_})
```

### 6.4 Import the database
1. Open `supabase/ITSO_full_schema.sql`; in section 07 replace `YOUR-PROJECT-REF` and `YOUR-CRON-SECRET`.
2. At the bottom, uncomment the first-super-admin block and put your own Google email in.
3. SQL Editor → paste the whole file → **Run**. Do not save the edited copy back into the repository.
- Run once on an empty project; a second run fails with "already exists".
- The file seeds 5 colleges and 9 programs; edit those inserts if QCU's list changed.

### 6.5 Google sign-in
Google Cloud Console: create project → OAuth consent screen (app name "QCU ITSO", authorized domain `supabase.co`, External user type; **Publish app** for production — Testing mode limits to 100 listed test users) → OAuth client ID (Web) with redirect URI `https://<project-ref>.supabase.co/auth/v1/callback`.
Supabase: **Authentication → Providers → Google** → enable with the client ID/secret. **URL Configuration**: Site URL = `https://<github-user>.github.io/<repo>/`; Redirect URLs add the same with `/**` plus `http://localhost:5173/**`.

### 6.6 Deploy the email Edge Function
Edge Functions → Deploy via editor → name exactly `send-notifications` → paste `supabase/functions/send-notifications/index.ts` → Deploy. Turn **Verify JWT OFF** (the function is protected by `x-cron-secret`). Set secrets:

| Secret | Value | Required |
|---|---|---|
| `CRON_SECRET` | From 6.3; must match schema section 07 | Yes |
| `SITE_URL` | Live site URL (email links/logos) | Yes |
| `GMAIL_USER` | Sending address | Gmail provider |
| `GMAIL_APP_PASSWORD` | 16-char App Password (myaccount.google.com/apppasswords; needs 2-Step Verification) | Gmail provider |
| `RESEND_API_KEY` | Resend API key | Resend provider |
| `EMAIL_FROM` | Display sender; Gmail = the account or a verified alias; Resend = on the verified domain | Optional |
| `EMAIL_TEST_RECIPIENT` | Redirects **all** email to one address — testing only, **must not be set in production** | Optional |

`SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` are provided automatically.

### 6.7 GitHub hosting
1. Push the code to `main`; Pages source = GitHub Actions.
2. Repo → Settings → Secrets and variables → Actions: secrets `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY`; variable `VITE_BASE` = `/<repo>/`.
3. Run the workflow; the site goes live at `https://<github-user>.github.io/<repo>/`. Keep `SITE_URL` and the Supabase URL config consistent.
4. Sign in with the super-admin email, complete onboarding, then add people on the Security page.

**Secret rotation table** (do at every handover): cron secret → regenerate + update `CRON_SECRET` and re-run the section-07 `cron.schedule` block; Gmail App Password → revoke and recreate → `GMAIL_APP_PASSWORD`; Resend key → revoke + create → `RESEND_API_KEY`; Google OAuth client secret → reset → Supabase provider settings; DB password → reset (nothing else uses it); anon key/JWT secret → rotate only if leaked → update GitHub secret + redeploy. Also remove the previous owner from Supabase Team, GitHub collaborators and Google Cloud IAM.

**Backups:** Pro plan gives daily restorable backups. On the free plan, export weekly (Table Editor → Export CSV per table, or `pg_dump`); store in an ITSO-only Drive — backups contain personal data.

**Verification checklist:** sign in as super admin; add an admin and an applicant; run `select * from cron.job;` (two jobs); change any paper's status and confirm an email arrives and `notifications_log.delivery_status` = `sent`; run `supabase/tests/rls_cross_access_test.sql` → **ALL RLS TESTS PASSED**.

---

## 7. Development and maintenance

### Local setup
```bash
npm install
# .env.local (see .env.example):
#   VITE_SUPABASE_URL=https://<project-ref>.supabase.co
#   VITE_SUPABASE_ANON_KEY=<anon key>
npm run dev        # http://localhost:5173
npm run build      # type-check + production build → dist/
```
On Windows PowerShell, if `npm` is blocked by execution policy, use `npm.cmd` instead.

### Styling rules
`src/dark.css` is **generated** by `scripts/gen-dark.mjs` (runs automatically via `predev`/`prebuild`, or `npm run gen:dark`). Edit `src/index.css` / `src/enhancements.css`; hand-written dark-only fixes belong in `src/dark-manual.css` (selectors prefixed `html[data-theme="dark"]`).

### Making database changes
Never edit an applied migration. Add a new idempotent file `supabase/phaseN_<name>.sql` (`if not exists`, `drop … if exists`, `create or replace`), run it in the SQL Editor, then `notify pgrst, 'reload schema';`. Append the same file to `ITSO_full_schema.sql` so the one-file setup stays current, and run the RLS test.

Status and filing-type lists are Postgres enums — if one is added, update the lists in `src/App.tsx` too.

### Day-to-day
- Add/remove people: Security page in the app.
- Deploy website changes: push to `main`; Actions publishes in ~1–2 min (users may need Ctrl+Shift+R).
- Change email wording: edit the Edge Function source and redeploy it via the dashboard editor.
- Check email health: `notifications_log.delivery_status` + Edge Function logs.
- Check jobs: `select * from cron.job_run_details order by start_time desc limit 20;`

### Troubleshooting
| Symptom | Likely cause / fix |
|---|---|
| Sign-in returns to the page without logging in | Site URL / Redirect URLs don't match the live address (check trailing `/`, repo name) |
| "Access blocked: app is in testing" from Google | Add the person as a Test user, or publish the OAuth app |
| "Not authorized" after signing in | Email not whitelisted or inactive |
| `403` / `42501 permission denied` | Missing table grants — re-run section 02 (`fixup.sql`) |
| `PGRST202` function not found | Migration not run or stale schema cache — `notify pgrst, 'reload schema';` |
| Saves "succeed" but nothing changes | RLS blocked the update (0 rows matched); check the sign-in role |
| Emails link to `localhost` | `SITE_URL` secret missing or wrong |
| Emails never arrive | Check `notifications_log.delivery_status` and function logs; `CRON_SECRET` must match section 07; Verify JWT OFF; Gmail/Resend secrets correct; remove `EMAIL_TEST_RECIPIENT` in production |
| Saving a paper/certificate fails with `submissions_drive_https` / `certificates_link_https` | An old link isn't `https://`. Find: `select reference_number, drive_folder_link from submissions where drive_folder_link !~* '^https://';` and `select submission_id, file_reference from certificates where file_reference !~* '^https://';`, fix, then `alter table … validate constraint …` |
| Blank page after deploy | `VITE_BASE` doesn't match the repository name |
| Site shows the offline role switcher | `VITE_SUPABASE_URL` / `VITE_SUPABASE_ANON_KEY` GitHub secrets missing |
| Deadline emails arrive at the wrong hour | Jobs run in UTC; `itso-daily` at 01:00 UTC = 09:00 Philippine time |
