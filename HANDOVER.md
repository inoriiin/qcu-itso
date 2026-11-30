# QCU ITSO Intellectual Property System — Handover Guide

**Quezon City University · Innovation and Technology Support Office**
Live site: https://inoriiin.github.io/qcu-itso/ · Repository: `inoriiin/qcu-itso` · Office contact: itso@qcu.edu.ph

This document is for whoever takes over the system. It covers what it is built with, what it does, which outside services it depends on, how to set everything up from zero, and how it is secured.

---

## Contents
1. [Tech stack](#1-tech-stack)
2. [System features](#2-system-features)
3. [Third-party services](#3-third-party-services)
4. [Full setup / takeover instructions](#4-full-setup--takeover-instructions)
5. [Security briefing](#5-security-briefing)
6. [Day-to-day maintenance](#6-day-to-day-maintenance)
7. [Troubleshooting](#7-troubleshooting)

---

## 1. Tech stack

| Layer | Technology | How it is used |
|---|---|---|
| Frontend framework | **React 18 + TypeScript** | The entire user interface (`src/App.tsx`, `src/LoginScreen.tsx`). Single-page application. |
| Build tool | **Vite 5** | Dev server (`npm run dev`) and production build (`npm run build` → `dist/`). `VITE_BASE` sets the sub-path for GitHub Pages. |
| Styling | **Plain CSS** | `src/index.css` + `src/enhancements.css`. Brand colors `#002366` (blue) and `#FD7201` (orange). |
| Dark mode | **Generated CSS** | `scripts/gen-dark.mjs` builds `src/dark.css` from the light CSS automatically before every dev/build. Never edit `dark.css` by hand. |
| Fonts / icons | **Google Fonts** | DM Sans, Manrope, Material Symbols Outlined (loaded in `src/index.css`). |
| Database | **Supabase Postgres** | All data. Business rules (deadlines, notifications, archiving) live in the database as triggers and functions. |
| Authentication | **Supabase Auth + Google OAuth** | "Sign in with Google" only. No passwords are stored by the system. |
| Authorization | **Postgres Row Level Security (RLS)** | Every table has policies deciding who can read/write which rows. |
| API | **Supabase PostgREST** (auto-generated) | The frontend talks to the database through `@supabase/supabase-js` (`src/lib/supabase.ts`, `src/lib/db.ts`). |
| Scheduled jobs | **pg_cron** (Postgres extension) | Daily reminders + auto-archive; email dispatch backup every 5 minutes. |
| Outbound HTTP from DB | **pg_net** (Postgres extension) | Lets the database call the email function instantly when a notification is created. |
| Email sending | **Supabase Edge Function** (Deno) | `supabase/functions/send-notifications/index.ts`. Sends through **Gmail SMTP** (current) or **Resend** (fallback). |
| Exports | **SheetJS (xlsx)**, **jsPDF + jspdf-autotable** | CSV / Excel / PDF exports, loaded only when a user exports. |
| Documents | **Google Drive links** | Applicants share a Drive folder link; the system stores the link, not the files. |
| Hosting | **GitHub Pages + GitHub Actions** | `.github/workflows/deploy-pages.yml` builds and publishes on every push to `main`. |

### Project layout
```
src/
  App.tsx              Main application (all workspace pages)
  LoginScreen.tsx      Sign-in page
  lib/supabase.ts      Supabase client + config detection
  lib/db.ts            All database reads/writes used by the app
  lib/contact.ts       ITSO contact email + copy-to-clipboard helper
  index.css, enhancements.css, dark.css (generated)
public/brand/          QCU seal + ITSO logo (also used in emails and PDFs)
supabase/
  ITSO_full_schema.sql         ← ONE-FILE database setup (use this for new projects)
  schema.sql, fixup.sql, phase3…phase16_*.sql   ← the individual migrations it was built from
  functions/send-notifications/index.ts          ← email Edge Function
.github/workflows/deploy-pages.yml               ← automatic deployment
ITSO_System_Feature_Spec.md                      ← original feature specification
AGENTS.md                                        ← developer notes / conventions
```

### Offline mode
If the app is built **without** Supabase keys, it runs in a self-contained offline/demo mode that saves to the browser's `localStorage` (`itso.*` keys) and shows a role switcher. This is only for demos and development; real use always runs against Supabase.

---

## 2. System features

### Roles
| Role | Who | Can do |
|---|---|---|
| **Applicant** (database role `student`) | QCU Students, QCU Faculty/Staff, External (non-QCU) applicants | Submit and track their own papers, manage their co-authors, register for events, view their own notifications |
| **Admin** | ITSO staff | Everything about every submission: statuses, remarks, defects, certificates, filing dates, events, registrations; add/deactivate **applicant** whitelist entries |
| **Super Admin** | ITSO head / system owner | Everything an Admin can do, plus manage Admin/Super Admin accounts, delete submissions, read the admin action log |

### Access and accounts
- **Google sign-in only**, restricted to a **whitelist** of email addresses managed inside the app (Security page).
- **First sign-in onboarding:** every user enters their legal name (given, middle, family, suffix) as it should appear on IPOPHL filings and certificates.
- **Applicant classification** chosen at onboarding:
  - **QCU Student**: college and program required, student ID optional (format `xx-xxxx`).
  - **QCU Faculty / Staff**: office/department required, college optional.
  - **External (Non-QCU)**: organization/institution required.
- **Update information** (avatar menu): users can correct their own name and classification details later.
- Non-whitelisted or deactivated accounts see a "Not authorized" page with the ITSO contact email (copy button).

### Submissions (Papers)
- Submit a paper with: title, filing type (**Copyright, Patent, Utility Model, Industrial Design**), Google Drive folder link, author list, and the classification it is being filed under.
- **Co-authors** with an optional email each; co-authors receive email updates even without an account.
- Automatic reference number `ITSO-YYYY-NNNN`.
- **Status flow:** Under Review → Submitted to IPOPHIL → Revisions Needed / Passed → Received eSOA → Paid → Approved with Certificate (or Withdrawn / Disapproved). New submissions start at **Under Review**.
- **Date of filing:** filled in automatically (Philippine date) when the status becomes *Submitted to IPOPHIL*; admins may override or correct it.
- **Substantive Examination Request (SER) deadline:** filing date + 18 months, recalculated if the filing date changes; shown in the table and details. **Copyright filings are exempt** — no SER is created or shown for them.
- **Formality defects** (not applicable to Copyright): labelled "1st Formality Defect", "2nd …"; deadline exactly **60 days** after the notice date; details text, resolution tracking, comments.
- **Remarks** from ITSO, optionally sent together with a status change.
- **Certificates:** admin attaches the e-Certificate (Drive link) → approval email in the office's wording.
- **Broken Drive link reporting:** owner or admin can flag a link; owner can replace it; admin clears the flag.
- **Activity timeline** per paper (submission, status changes, filing, defects, remarks).
- **Filters** (college/classification, program, status, filing type, filed-from/to, search) with **live totals** that follow the filters.
- **Exports:** CSV, Excel and PDF (PDF has the QCU header).
- **Archives:** submissions are automatically archived 10 years after completion or 10 years without activity.

### Events
- Admins create events (IP Awareness, Patent Search, Patent Drafting, combinations, Others) with mode (Onsite/Online), venue, date/time, duration, participants and demographics.
- Every active applicant gets an announcement; applicants register; admins approve/decline; everyone involved is emailed.
- Event log for reporting.

### Analytics / Overview
- Totals, status breakdown, per-college/classification breakdown and chart, recent activity feed, latest submissions, time-aware greeting.

### Notifications
- **In-app bell** with unread count (refreshes every 60 seconds).
- **Email for every event:** submission received, every status change (type-specific wording), remarks, defects, certificates (approval template), filing + SER deadline, deadline reminders, broken links, events and registrations. Owner, co-authors and admins each get appropriately worded versions.
- **Automatic reminders** (daily at 9:00 AM Philippine time):
  - SER: monthly, starting one month before the deadline, until handled.
  - Formality defects: at 30 days left, 7 days left, and on the due date.

### Interface
- Responsive layout, sidebar navigation, avatar menu (Update information, Dark/Light mode, Sign out), dark mode that remembers each device's choice, QCU and ITSO branding throughout.

---

## 3. Third-party services

| Service | What it does for ITSO | Account needed | Cost |
|---|---|---|---|
| **Supabase** | Database, sign-in, security rules, scheduled jobs, email function | Supabase account (organization owner) | Free tier is enough to start. Free projects **pause after 7 days of no activity**; the Pro plan avoids this. |
| **Google Cloud (OAuth)** | "Sign in with Google" | Google account that owns the Cloud project | Free |
| **Gmail SMTP** (current email provider) | Sends system emails from a Gmail/Google Workspace account | The sending Google account with 2-Step Verification + an App Password | Free (Gmail limit ~500 emails/day; Workspace ~2,000/day) |
| **Resend** (optional fallback) | Sends system emails through an API | Resend account + a verified sending domain (e.g. `qcu.edu.ph`, needs DNS records from QCU IT) | Free tier: 3,000 emails/month |
| **GitHub** | Source code + hosting (GitHub Pages) + automatic deployment (Actions) | GitHub account with admin access to the repository | Free for public repositories |
| **Google Drive** | Where applicants keep their documents | Each applicant's own Drive | Free |

Only **one** email provider is needed. If `GMAIL_USER` + `GMAIL_APP_PASSWORD` are set, Gmail is used; otherwise Resend is used.

---

## 4. Full setup / takeover instructions

There are two takeover situations:

- **A. Keep the existing Supabase project.** The current owner invites you (Supabase → Organization → Team → Invite, role *Owner*), and transfers the GitHub repository (Repo → Settings → Transfer) or adds you as admin. Then rotate the secrets (see 4.9) and you are done.
- **B. Move to brand-new accounts** (for example, a QCU-owned Supabase and GitHub). Follow every step below in order.

> Tip: keep a private password manager entry with every value you create below (Project URL, anon key, CRON_SECRET, Gmail App Password, etc.). Never put them in the code or commit them.

### 4.1 Create the Supabase project
1. Sign in at https://supabase.com → **New project**.
2. Pick a name (e.g. `qcu-itso`), a strong database password, and the region closest to the Philippines (e.g. **Southeast Asia (Singapore)**).
3. When it's ready, open **Project Settings → API** and note:
   - **Project URL** (`https://<project-ref>.supabase.co`)
   - **anon public key**
   - **Project ref** (the `<project-ref>` part, also in **Settings → General**)
   - The **service_role key** is secret. The app never needs it; the Edge Function receives it automatically.

### 4.2 Enable the extensions
**Database → Extensions** → enable **pg_cron** and **pg_net**. (The SQL also tries to enable them, but enabling them in the dashboard first avoids permission problems.)

### 4.3 Create a CRON secret
This is a random password that lets the database call the email function. Generate one (64 random characters), for example in PowerShell:
```powershell
-join ((48..57)+(65..90)+(97..122) | Get-Random -Count 64 | % {[char]$_})
```
Keep it; you need it in 4.4 and 4.6.

### 4.4 Import the database (one file)
1. Open `supabase/ITSO_full_schema.sql` in a text editor.
2. Find **SECTION 07** and replace:
   - `YOUR-PROJECT-REF` → your project ref from 4.1
   - `YOUR-CRON-SECRET` → the secret from 4.3
3. At the very bottom, uncomment the Super Admin line and put **your own Google email**:
   ```sql
   insert into authorized_emails (email, role) values ('your.name@qcu.edu.ph', 'super_admin');
   ```
4. Supabase → **SQL Editor → New query** → paste the **whole file** → **Run**. It should finish with "Success. No rows returned".
5. **Do not save the edited copy back into the repository.** It now contains your secret.

Notes:
- Run it **once** on an **empty** project. It creates types and tables, so a second run will fail with "already exists". If a run fails half-way, the easiest recovery is to delete the project and start again, or fix the error and run the remaining sections.
- The file is the migration files joined in the correct order (`schema.sql` → `fixup.sql` → `phase3` … `phase16`). The individual files are kept for history; you do not need them for a new setup.
- It seeds the 5 colleges and 9 programs from `QCU Structure.md`. Edit the `insert into colleges` / `insert into programs` blocks in SECTION 01 before running if QCU's list has changed.

### 4.5 Set up Google sign-in
**In Google Cloud Console** (https://console.cloud.google.com):
1. Create a project (e.g. "QCU ITSO").
2. **APIs & Services → OAuth consent screen** (Google Auth Platform → Branding/Audience):
   - App name "QCU ITSO", support email, ITSO logo, authorized domain `supabase.co` (and your site's domain if custom).
   - User type **External**.
   - **Audience:** while in *Testing*, only listed **Test users** (max 100) can sign in. For real use, click **Publish app**. The system only requests basic profile + email, so Google normally does not require verification.
3. **Credentials → Create credentials → OAuth client ID → Web application**:
   - **Authorized redirect URI:** `https://<project-ref>.supabase.co/auth/v1/callback`
   - Copy the **Client ID** and **Client secret**.

**In Supabase:**
1. **Authentication → Sign In / Providers → Google** → enable, paste the Client ID and Client secret → Save.
2. **Authentication → URL Configuration:**
   - **Site URL:** `https://<github-user>.github.io/<repo-name>/`
   - **Redirect URLs:** add both `https://<github-user>.github.io/<repo-name>/**` and `http://localhost:5173/**`.

### 4.6 Deploy the email Edge Function
1. Supabase → **Edge Functions → Deploy a new function → Via editor**.
2. Name it exactly **`send-notifications`**.
3. Paste the full contents of `supabase/functions/send-notifications/index.ts` → **Deploy**.
4. Open the function's **Details / Settings** and turn **Verify JWT OFF**. (The function protects itself with the `x-cron-secret` header instead.)
5. **Edge Functions → Secrets**, add:

| Secret | Value | Required |
|---|---|---|
| `CRON_SECRET` | The secret from 4.3 (must match SECTION 07) | Yes |
| `SITE_URL` | `https://<github-user>.github.io/<repo-name>/`; used for the "Open the ITSO workspace" link and logos in emails | Yes |
| `GMAIL_USER` | Sending address, e.g. `itso.notifications@gmail.com` or an ITSO Workspace address | For Gmail |
| `GMAIL_APP_PASSWORD` | 16-character App Password (see below) | For Gmail |
| `RESEND_API_KEY` | Resend API key (see below) | For Resend only |
| `EMAIL_FROM` | Optional display sender, e.g. `QCU ITSO <itso@qcu.edu.ph>`. With Gmail it must be the Gmail account or one of its verified aliases. With Resend it must be on the verified domain. | Optional |
| `EMAIL_TEST_RECIPIENT` | If set, **all** emails go to this one address (tagged with the real recipient). Use for testing; **delete it for production**. | Optional |

`SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` are provided automatically; do not add them.

**Getting a Gmail App Password (Gmail provider):**
1. Sign in to the sending Google account → https://myaccount.google.com/security → turn on **2-Step Verification**.
2. Go to https://myaccount.google.com/apppasswords → create one named "QCU ITSO" → copy the 16 characters into `GMAIL_APP_PASSWORD`.
3. For a Google Workspace account (e.g. `@qcu.edu.ph`), the Workspace admin must allow App Passwords / 2-Step Verification.

**Using Resend instead:**
1. Create an account at https://resend.com → **API Keys → Create** → copy into `RESEND_API_KEY`.
2. **Domains → Add domain** (e.g. `qcu.edu.ph` or a subdomain like `itso.qcu.edu.ph`) → give the shown DNS records (SPF/DKIM TXT and MX) to **QCU IT** to add → wait for **Verified**.
3. Set `EMAIL_FROM` to an address on that domain, e.g. `QCU ITSO <noreply@itso.qcu.edu.ph>`.
4. Remove `GMAIL_USER` / `GMAIL_APP_PASSWORD` so Resend is used.
5. Until the domain is verified, Resend only delivers to your own signup address. Use `EMAIL_TEST_RECIPIENT` for testing in the meantime.

**Test the function:** Supabase → SQL Editor:
```sql
select * from cron.job;   -- should list itso-daily and itso-email-dispatch
```
Then change any paper's status in the app. Within seconds the email should arrive, and in **Table Editor → notifications_log** the row's `delivery_status` becomes `sent`. (`failed_smtp` = Gmail credentials wrong; `failed_no_provider` = no email secrets; `failed_4xx` = Resend rejected it.)

### 4.7 Set up GitHub hosting
1. Create the repository (or transfer the existing one) and push this code to `main`.
2. Repo → **Settings → Pages → Build and deployment → Source: GitHub Actions**.
3. Repo → **Settings → Secrets and variables → Actions**:
   - **Secrets:** `VITE_SUPABASE_URL` = Project URL, `VITE_SUPABASE_ANON_KEY` = anon public key.
   - **Variables:** `VITE_BASE` = `/<repo-name>/` (with both slashes; must match the repository name exactly, e.g. `/qcu-itso/`).
4. Push any commit (or **Actions → Deploy to GitHub Pages → Run workflow**). When the run turns green, the site is live at `https://<github-user>.github.io/<repo-name>/`.
5. Make sure `SITE_URL` (4.6) and Supabase URL Configuration (4.5) use this exact address.

The anon key is designed to be public. It is safe in the built website because RLS protects the data (see section 5).

**Custom domain (optional):** Settings → Pages → Custom domain (e.g. `itso.qcu.edu.ph`; QCU IT adds a CNAME record). Then set `VITE_BASE` to `/`, and update `SITE_URL`, the Supabase Site URL/Redirect URLs, and the Google consent screen's authorized domain.

### 4.8 First sign-in and adding people
1. Open the live site → **Sign in with Google** with the Super Admin email from 4.4.
2. Complete the legal name screen.
3. **Security** page → add Admin emails (Super Admin only) and applicant emails (any Admin).
4. While Google OAuth is in *Testing*, every person must also be a **Test user** in Google Cloud. Publish the app to remove that limit.

### 4.9 Rotating secrets (do this at every handover)
| What | Where to rotate | Then update |
|---|---|---|
| CRON secret | Generate a new one | Edge Function secret `CRON_SECRET` **and** re-run the `cron.schedule('itso-email-dispatch', …)` block (SECTION 07) with the new value |
| Gmail App Password | Revoke old one at myaccount.google.com/apppasswords, create a new one | `GMAIL_APP_PASSWORD` |
| Resend API key | Resend → API Keys → revoke + create | `RESEND_API_KEY` |
| Google OAuth client secret | Google Cloud → Credentials → reset secret | Supabase → Auth → Google provider |
| Supabase database password | Settings → Database → reset | Nothing else (the app doesn't use it) |
| Supabase anon key / JWT secret | Settings → API (only if leaked) | GitHub secret `VITE_SUPABASE_ANON_KEY`, then redeploy |

Also remove the previous owner from Supabase Team, GitHub collaborators and Google Cloud IAM.

### 4.10 Local development
```bash
npm install
# create .env.local (see .env.example):
#   VITE_SUPABASE_URL=https://<project-ref>.supabase.co
#   VITE_SUPABASE_ANON_KEY=<anon key>
npm run dev        # http://localhost:5173
npm run build      # type-check + production build
```
On Windows PowerShell, if `npm` is blocked by execution policy, use `npm.cmd` instead.

### 4.11 Making future database changes
Never edit an already-applied migration. Add a new file `supabase/phase14_<name>.sql` written to be safe to re-run (`if not exists`, `drop … if exists`, `create or replace`), run it in the SQL Editor, then run `notify pgrst, 'reload schema';`. Then regenerate `ITSO_full_schema.sql` by appending the new file, so the one-file setup stays current.

---

## 5. Security briefing

### 5.1 Summary
The system follows a **"deny by default, enforced in the database"** model. The website is only a user interface. Every permission decision is made by PostgreSQL itself, so even someone who bypasses the website and calls the API directly with the public key gets exactly the same restrictions.

### 5.2 Security features and what each one ensures

| # | Feature | What it does | What it ensures |
|---|---|---|---|
| 1 | **Google OAuth sign-in only** | No usernames/passwords exist in the system; Google verifies the identity and email address. | No password database to leak or brute-force; Google's 2-Step Verification and suspicious-login protection apply automatically. |
| 2 | **Email whitelist (`authorized_emails`)** | A Google account can sign in, but it only gets a role if its email is on the whitelist **and** marked *active*. Role lookup (`my_role()`) checks both. | Only people the ITSO office approved can see or do anything. Unknown accounts see "Not authorized" and the database returns no data to them. |
| 3 | **Instant deactivation** | Setting a whitelist entry to *inactive* removes the role, and read access to the person's own submissions and notifications, on the next request. | A departing staff member or student loses access at once, without deleting their history. |
| 4 | **Role-based access (3 tiers)** | Applicant, Admin, Super Admin. Admins can only add/deactivate *applicant* entries; only a Super Admin can create or change Admin/Super Admin accounts. | No one can promote themselves; an Admin cannot create other Admins or remove the Super Admin. |
| 5 | **Row Level Security on all 17 tables** | Every table has RLS enabled with explicit policies; anything not explicitly allowed is denied. | An applicant can only ever read their **own** submissions, authors, history, remarks, defects, certificates, notifications and registrations, even with direct API calls. |
| 6 | **Identity from the verified token** | `auth_email()` reads the email from the signed Supabase JWT, never from anything the browser sends as data. | A user cannot pretend to be someone else by editing requests. |
| 7 | **Ownership checks on writes** | Submissions can only be inserted for the caller's own profile; co-author edits only on the caller's own, non-archived papers; event registration only for oneself. | Applicants cannot file under, or tamper with, another person's account. |
| 8 | **Admin-only workflow actions** | Status changes, filing dates, remarks, defects, certificates, problem resolution and events are restricted to Admins by RLS. | Applicants cannot approve their own paper, fake a certificate or change deadlines. |
| 9 | **Super-Admin-only deletion** | Only Super Admins can delete a submission. | Records cannot be destroyed by ordinary admins or applicants. |
| 10 | **Hardened database functions** | Privileged functions are `SECURITY DEFINER` with a fixed `search_path = public`, validate the caller (`Not authorized` errors), and validate input (name required, student ID `xx-xxxx`, valid program/college, Drive link must be `https://`). | Server-side validation that cannot be skipped; protection against search-path hijacking. |
| 11 | **Locked-down internal functions** | Internal helpers (`notify`, `submission_payload`, reminders, archiving, `claim_pending_notifications`, `dispatch_emails_now`) have `EXECUTE` revoked from `anon`/`authenticated`. | Users cannot trigger fake notifications, mass emails, archiving or read other people's data through helper functions. |
| 12 | **Append-only, trigger-written audit trails** | `status_history` and `admin_action_log` are written only by database triggers. Every admin action and whitelist change is recorded automatically with the admin's verified email; only Super Admins can read the log. | A trustworthy history of who changed what and when that cannot be skipped, forged or edited, even through the API. |
| 13 | **Notification privacy** | Users can only read and mark-read rows addressed to their own email; the shared `admin` inbox is visible only to admins. | No one can read someone else's alerts. |
| 14 | **Protected email function** | The Edge Function rejects any call without the correct `x-cron-secret` (HTTP 401). It uses the service-role key only on the server; that key is never in the website. | Outsiders cannot use the system to send email or read the outbox. |
| 15 | **No double-sending** | Notifications are atomically "claimed" (`FOR UPDATE SKIP LOCKED`) before being sent. | Recipients don't get duplicate emails even if two dispatch runs overlap. |
| 16 | **Email content escaping** | Every user-supplied value (titles, remarks, names) is HTML-escaped before being put into an email. | Prevents HTML/script injection and phishing-style content inside official ITSO emails. |
| 17 | **Co-author email safety** | Co-author addresses are normalized and format-checked by the database; co-author emails contain no workspace link. | Bad addresses are rejected; non-account holders aren't invited into the system. |
| 18 | **Business-rule enforcement in the database** | Copyright defects are rejected by a trigger; deadlines (18 months, 60 days) and reference numbers are computed by the database. | Deadlines and rules are correct and consistent no matter how data is entered. |
| 19 | **No file uploads** | Documents stay in the applicant's Google Drive; the system stores only the link. | No malware hosting risk and no sensitive document storage on ITSO's side; Drive's own sharing controls apply. |
| 20 | **Secrets kept out of code** | Keys live in GitHub Secrets and Supabase Edge Function Secrets; `.env.local` and `supabase/cron_secret.local.txt` are git-ignored. | The public repository contains no passwords or private keys. |
| 21 | **HTTPS everywhere** | GitHub Pages, Supabase, Google and the email providers are all served over TLS; Gmail SMTP uses TLS on port 465. | Data and sign-in tokens are encrypted in transit. |
| 22 | **Managed infrastructure** | Supabase handles database encryption at rest, backups (daily on paid plans), patching and network security. | Reduced operational risk for a small office. |
| 23 | **10-year retention / auto-archive** | Completed or inactive submissions are archived automatically after 10 years and logged as `system` actions. | Consistent records-retention behaviour without manual work. |

### 5.3 What this ensures overall
- **Confidentiality:** applicants see only their own intellectual property records; unpublished inventions are not exposed to other applicants or the public.
- **Integrity:** only authorized ITSO staff can move a filing forward, record deadlines or issue certificates, and every status change is recorded.
- **Accountability:** status history, the admin action log and the email outbox (`notifications_log.delivery_status`) show who did what and whether each person was notified.
- **Availability of deadlines:** reminders are automatic and server-side, so they still run if no one opens the website.

### 5.4 Known limitations and recommended hardening
These are honest gaps to address as the system matures. None of them lets a non-whitelisted person in.

**Fixed in phase 14 (`phase14_security_hardening.sql`, SECTION 14 of the one-file schema):**
- Applicant-created submissions are forced to start clean (Under Review, no filing date, not archived, database-generated reference number) and their classification fields are validated.
- Applicants can no longer self-approve event registrations; new registrations always start *pending*.
- The admin action log can only be written by the database (admins through a checked function, plus automatic triggers). Whitelist additions, removals, role changes and (de)activations are logged automatically.
- Notifications can only be marked read through a function that touches `read_at` only.
- Drive, certificate and event Drive links must start with `https://` (blocks `javascript:` links); the website also refuses to render non-http(s) links.
- Author roles, remark/comment authors and whitelist "added by" are stamped by the database, not trusted from the browser; whitelist email addresses cannot be rewritten.

**Fixed in phase 15 (`phase15_audit_privacy.sql`, SECTION 15):**
- The admin action log is written **only by database triggers**: status changes, filing dates, archive/unarchive, broken-link reports, edits, deletions, remarks, defects and replies, SER handling, certificates, events, registration decisions, author and name edits. Nobody, including admins, can add or shape log entries.
- A **deactivated** account immediately loses read access to its own submissions and notifications as well (previously only the workspace was blocked).
- **Data Privacy Act consent:** every account must read the privacy notice and click *I have read and agree* once; the time is recorded in `authorized_emails.privacy_consented_at`.

**RLS cross-access test:** `supabase/tests/rls_cross_access_test.sql` signs in as an applicant, another applicant, a deactivated account, an unknown Google account, an anonymous visitor, an admin and a super admin, tries 50+ forbidden actions, and rolls everything back. Run it in the SQL Editor after any database change; it must end with **ALL RLS TESTS PASSED**.

**Remaining (outside the code; owner actions):**
1. **Publish the Google OAuth app** (Testing mode limits sign-in to listed test users).
2. **Backups:** the free plan has no automatic backups. Upgrade to Pro (daily backups), or download a backup regularly (see 6. Day-to-day maintenance).
3. **Drive sharing:** the app tells applicants to share only with itso@qcu.edu.ph (Restricted), but it cannot verify their Drive settings.
4. **Data Protection Officer review:** have QCU's DPO approve the privacy notice wording (in `src/App.tsx`, search "Privacy notice") and decide who may export data. Register the system with QCU's records of processing if required.
5. **Existing links:** the https-only rule applies to new and edited links. Use the query in section 7 to find any older non-https links.

---

## 6. Day-to-day maintenance
- **Add / remove people:** Security page in the app (no database work needed).
- **Deploy a website change:** commit and push to `main`; GitHub Actions publishes in ~1–2 minutes. Users may need **Ctrl+Shift+R**.
- **Change email wording:** edit `supabase/functions/send-notifications/index.ts`, then paste it into the Supabase function editor and **Deploy**.
- **Check emails:** Table Editor → `notifications_log` (`delivery_status`), and Edge Functions → send-notifications → **Logs**.
- **Check scheduled jobs:** `select * from cron.job_run_details order by start_time desc limit 20;`
- **Backups (free plan):** Supabase → **Database → Backups** (Pro plan: daily, restorable). On the free plan, export each week: Table Editor → each table → **Export → CSV**, or run `pg_dump "<connection string>" > itso_backup.sql` (connection string under **Connect**). Store backups in an ITSO-only Google Drive; they contain personal data.
- **Security self-test:** after any database change, run `supabase/tests/rls_cross_access_test.sql`; it must show **ALL RLS TESTS PASSED**.
- **Keep the free project awake:** any sign-in or the 5-minute cron keeps it active; still, upgrading avoids pausing entirely.
- **Status / filing-type lists** are Postgres enums. If one is added, also update the lists in `src/App.tsx`.

---

## 7. Troubleshooting
| Symptom | Likely cause / fix |
|---|---|
| Sign-in returns to the page without logging in | Site URL / Redirect URLs in Supabase don't match the live address (check the trailing `/` and the repo name). |
| "Access blocked: app is in testing" from Google | Add the person as a Test user, or publish the OAuth app. |
| "Not authorized" after signing in | The email isn't on the whitelist or is inactive. |
| `403` / `42501 permission denied` | Table grants missing. Re-run SECTION 02 (`fixup.sql`) of the schema file. |
| `PGRST202` function not found | Schema cache stale: run `notify pgrst, 'reload schema';`. |
| Saves "succeed" but nothing changes | RLS blocked the update (0 rows matched); check the user's role. |
| Emails link to `localhost` | `SITE_URL` secret missing or wrong. |
| Emails never arrive | Check `notifications_log.delivery_status` and the function logs; verify `CRON_SECRET` matches SECTION 07, Verify JWT is OFF, and the Gmail/Resend secrets are correct. Remove `EMAIL_TEST_RECIPIENT` in production. |
| Saving a paper/certificate fails with `submissions_drive_https` / `certificates_link_https` | An old link doesn't start with `https://`. Find them with `select reference_number, drive_folder_link from submissions where drive_folder_link !~* '^https://';` and `select submission_id, file_reference from certificates where file_reference !~* '^https://';`, fix them, then run `alter table submissions validate constraint submissions_drive_https; alter table certificates validate constraint certificates_link_https;` |
| Site shows a blank page after deploy | `VITE_BASE` doesn't match the repository name. |
| Site shows the offline role switcher | GitHub secrets `VITE_SUPABASE_URL` / `VITE_SUPABASE_ANON_KEY` are missing; add them and re-run the workflow. |
