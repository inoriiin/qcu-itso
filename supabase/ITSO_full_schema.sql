-- ==========================================================================
-- QCU ITSO — COMPLETE DATABASE SCHEMA (single install file)
-- Quezon City University · Innovation and Technology Support Office
--
-- Run this ONCE on a NEW, EMPTY Supabase project:
--   SQL Editor → New query → paste this entire file → Run.
-- It finishes with "Success. No rows returned".
--
-- PREREQUISITE: enable the pg_cron and pg_net extensions first
--   (Database → Extensions). The file also tries to enable them, but
--   enabling them in the dashboard first avoids permission errors.
--
-- BEFORE RUNNING, replace two placeholders in section 07:
--   YOUR-PROJECT-REF  → your project ref (Project Settings → General)
--   YOUR-CRON-SECRET  → the secret you saved as the Edge Function
--                       secret CRON_SECRET
-- AFTER RUNNING, add the first Super Admin (see the bottom of this file).
-- See TECHNICAL.md for the full setup and transfer guide.
--
-- Do not run this file on a database that already has these tables.
-- Do not save an edited copy back into the repository once it contains
-- your real project ref or cron secret.
-- ==========================================================================

-- ==========================================================================
-- 01. Core schema (types, tables, RLS, triggers, seeds)
-- ==========================================================================

-- ============================================================
-- QCU ITSO — Phase 0 Foundation Schema (Supabase / Postgres)
-- Run this entire file once in the Supabase SQL Editor.
-- ============================================================

-- ---------- Enums ----------
create type user_role as enum ('student', 'admin', 'super_admin');
create type account_status as enum ('active', 'inactive');
create type filing_type as enum ('Copyright', 'Patent', 'Utility Model', 'Industrial Design');
create type submission_status as enum (
  'Paper Submitted', 'Under Review', 'Submitted to IPOPHIL', 'Revisions Needed',
  'Passed', 'Received eSOA', 'Paid', 'Approved with Certificate',
  'Withdrawn', 'Disapproved'
);
create type problem_type as enum ('Substantive Examination Request', 'Formality Defect');
create type problem_status as enum ('open', 'resolved');
create type event_activity_type as enum (
  'IP Awareness', 'Patent Search', 'Patent Drafting',
  'IPA and PS', 'IPA and PD', 'PS and PD', 'IPS, PA, and PD', 'Others'
);
create type event_mode as enum ('Onsite', 'Online');
create type registration_status as enum ('pending', 'approved', 'declined');

-- ---------- Reference tables ----------
create table colleges (
  id smallint generated always as identity primary key,
  name text not null unique
);

create table programs (
  id smallint generated always as identity primary key,
  college_id smallint not null references colleges(id),
  name text not null,
  unique (college_id, name)
);

insert into colleges (name) values
  ('College of Business'),
  ('College of Accountancy'),
  ('College of Education'),
  ('College of Engineering'),
  ('College of Computer Studies');

insert into programs (college_id, name)
select c.id, p.name
from colleges c
join (values
  ('College of Business',        'Bachelor of Science in Entrepreneurship (BSentrep)'),
  ('College of Accountancy',     'Bachelor of Science in Accountancy (BSA)'),
  ('College of Education',       'Bachelor of Early Childhood Education (BECEd)'),
  ('College of Engineering',     'BS Industrial Engineering (BSIE)'),
  ('College of Engineering',     'BS Electronics Engineering (BSECE)'),
  ('College of Engineering',     'BS Computer Engineering (BSCpE)'),
  ('College of Computer Studies','BS Information Technology (BSIT)'),
  ('College of Computer Studies','BS Information Systems (BSIS)'),
  ('College of Computer Studies','BS Computer Science (BSCS)')
) as p(college_name, name) on p.college_name = c.name;

-- ---------- Auth / whitelist ----------
create table authorized_emails (
  id uuid primary key default gen_random_uuid(),
  email text not null unique check (email = lower(trim(email))),
  role user_role not null default 'student',
  status account_status not null default 'active',
  added_by uuid,
  date_added timestamptz not null default now()
);

create table students (
  id uuid primary key default gen_random_uuid(),
  email text not null unique references authorized_emails(email),
  full_name text not null,
  student_id_number text not null check (student_id_number ~ '^\d{2}-\d{4}$'),
  college_id smallint references colleges(id),
  program_id smallint references programs(id),
  date_joined timestamptz not null default now()
);

create table admins (
  id uuid primary key default gen_random_uuid(),
  email text not null unique references authorized_emails(email),
  full_name text not null,
  role user_role not null check (role in ('admin', 'super_admin'))
);

-- ---------- Submissions ----------
create sequence if not exists submission_ref_seq;

create table submissions (
  id uuid primary key default gen_random_uuid(),
  reference_number text unique,
  student_id uuid not null references students(id),
  student_submitted_id_number text not null,
  title text not null,
  program_id smallint not null references programs(id),
  college_id smallint not null references colleges(id),
  filing_type filing_type not null,
  current_status submission_status not null default 'Paper Submitted',
  filing_date date,
  drive_folder_link text,
  date_created timestamptz not null default now(),
  completion_date date,
  last_activity_date timestamptz not null default now(),
  archived boolean not null default false,
  archived_date timestamptz,
  archive_reason text
);
create index on submissions (student_id);
create index on submissions (college_id);
create index on submissions (current_status);
create index on submissions (archived);

create or replace function set_reference_number() returns trigger
language plpgsql as $$
begin
  if new.reference_number is null or new.reference_number = '' then
    new.reference_number := 'ITSO-' || to_char(now(), 'YYYY') || '-' ||
      lpad(nextval('submission_ref_seq')::text, 4, '0');
  end if;
  return new;
end $$;

create trigger trg_submission_ref
  before insert on submissions
  for each row execute function set_reference_number();

create table submission_authors (
  id uuid primary key default gen_random_uuid(),
  submission_id uuid not null references submissions(id) on delete cascade,
  author_name text not null,
  order_index smallint not null,
  added_by_role user_role not null
);
create index on submission_authors (submission_id);

create table status_history (
  id uuid primary key default gen_random_uuid(),
  submission_id uuid not null references submissions(id) on delete cascade,
  old_status submission_status,
  new_status submission_status not null,
  changed_by_email text,
  created_at timestamptz not null default now()
);
create index on status_history (submission_id);

create table remarks (
  id uuid primary key default gen_random_uuid(),
  submission_id uuid not null references submissions(id) on delete cascade,
  admin_email text,
  comment_text text not null,
  created_at timestamptz not null default now()
);
create index on remarks (submission_id);

create table certificates (
  id uuid primary key default gen_random_uuid(),
  submission_id uuid not null unique references submissions(id) on delete cascade,
  file_reference text,
  issued_by uuid,
  date_issued timestamptz not null default now()
);

-- ---------- Problems layer (separate from status) ----------
create table problems (
  id uuid primary key default gen_random_uuid(),
  submission_id uuid not null references submissions(id) on delete cascade,
  problem_type problem_type not null,
  date_triggered date not null default current_date,
  deadline_date date not null,
  status problem_status not null default 'open',
  resolved_date date,
  resolved_by uuid,
  resolution_note text
);
create index on problems (submission_id);
create index on problems (status);

create table formality_defects (
  id uuid primary key default gen_random_uuid(),
  problem_id uuid not null references problems(id) on delete cascade,
  submission_id uuid not null references submissions(id) on delete cascade,
  round_number smallint not null,
  notice_date date not null,
  deadline_date date not null,
  status problem_status not null default 'open',
  resolved_date date,
  resolved_by uuid
);
create index on formality_defects (submission_id);

create table formality_defect_comments (
  id uuid primary key default gen_random_uuid(),
  formality_defect_id uuid not null references formality_defects(id) on delete cascade,
  admin_email text,
  comment_text text not null,
  created_at timestamptz not null default now()
);
create index on formality_defect_comments (formality_defect_id);

-- ---------- Notifications / audit ----------
create table notifications_log (
  id uuid primary key default gen_random_uuid(),
  recipient text not null,
  type text not null,
  payload jsonb,
  created_at timestamptz not null default now(),
  delivery_status text not null default 'pending'
);

create table admin_action_log (
  id uuid primary key default gen_random_uuid(),
  admin_email text,
  action_type text not null,
  target_record text,
  details jsonb,
  created_at timestamptz not null default now()
);

-- ---------- Events ----------
create table events (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  activity_type event_activity_type not null,
  activity_type_other text,
  mode_of_delivery event_mode not null,
  event_date date not null,
  duration_days smallint not null default 1,
  duration_hours numeric not null default 8,
  participants_involved text[] not null default '{}',
  sector text[] not null default '{}',
  participants_male integer not null default 0,
  participants_female integer not null default 0,
  participants_total integer not null default 0,
  age_range text[] not null default '{}',
  drive_link text,
  created_by uuid,
  date_created timestamptz not null default now()
);

create table event_registrations (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  student_id uuid not null references students(id) on delete cascade,
  registration_date timestamptz not null default now(),
  status registration_status not null default 'pending',
  unique (event_id, student_id)
);
create index on event_registrations (event_id);

-- ============================================================
-- Auth helpers — resolve the caller's email + whitelist role
-- ============================================================
create or replace function auth_email() returns text
language sql stable security definer set search_path = public as $$
  select lower(coalesce(
    current_setting('request.jwt.claims', true)::jsonb ->> 'email',
    ''
  ))
$$;

create or replace function my_role() returns user_role
language sql stable security definer set search_path = public as $$
  select role from authorized_emails
  where email = auth_email() and status = 'active'
$$;

create or replace function is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(my_role() in ('admin', 'super_admin'), false)
$$;

create or replace function is_super_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(my_role() = 'super_admin', false)
$$;

create or replace function my_student_id() returns uuid
language sql stable security definer set search_path = public as $$
  select id from students where email = auth_email()
$$;

create or replace function log_admin_action(p_action text, p_target text, p_details jsonb default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  insert into admin_action_log (admin_email, action_type, target_record, details)
  values (auth_email(), p_action, p_target, p_details);
end $$;

-- ============================================================
-- Triggers
-- ============================================================

-- Status changes: append to status_history + bump last_activity_date;
-- terminal states stamp completion_date (drives the 10-year archive rule)
create or replace function log_status_change() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.current_status is distinct from old.current_status then
    insert into status_history (submission_id, old_status, new_status, changed_by_email)
    values (new.id, old.current_status, new.current_status, auth_email());
    new.last_activity_date := now();
    if new.current_status in ('Approved with Certificate', 'Withdrawn', 'Disapproved')
       and old.current_status not in ('Approved with Certificate', 'Withdrawn', 'Disapproved') then
      new.completion_date := current_date;
    end if;
  end if;
  return new;
end $$;

create trigger trg_status_change
  before update on submissions
  for each row execute function log_status_change();

-- SER problem auto-created the moment filing_date is recorded (18-month clock)
create or replace function maybe_create_ser() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.filing_date is not null and old.filing_date is null then
    insert into problems (submission_id, problem_type, date_triggered, deadline_date)
    values (new.id, 'Substantive Examination Request', new.filing_date,
            (new.filing_date + interval '18 months')::date);
  end if;
  return new;
end $$;

create trigger trg_ser_on_filing
  after update of filing_date on submissions
  for each row execute function maybe_create_ser();

-- Formality defect deadline = notice_date + 2 months (always recomputed)
create or replace function set_defect_deadline() returns trigger
language plpgsql as $$
begin
  new.deadline_date := (new.notice_date + interval '2 months')::date;
  return new;
end $$;

create trigger trg_defect_deadline
  before insert or update of notice_date on formality_defects
  for each row execute function set_defect_deadline();

-- ============================================================
-- Row Level Security
-- ============================================================
alter table authorized_emails enable row level security;
alter table students enable row level security;
alter table admins enable row level security;
alter table colleges enable row level security;
alter table programs enable row level security;
alter table submissions enable row level security;
alter table submission_authors enable row level security;
alter table status_history enable row level security;
alter table remarks enable row level security;
alter table certificates enable row level security;
alter table problems enable row level security;
alter table formality_defects enable row level security;
alter table formality_defect_comments enable row level security;
alter table notifications_log enable row level security;
alter table admin_action_log enable row level security;
alter table events enable row level security;
alter table event_registrations enable row level security;

-- Reference data: readable by any authenticated user
create policy "ref read" on colleges for select to authenticated using (true);
create policy "ref read" on programs for select to authenticated using (true);

-- Whitelist: members read own row, admins read all; only super_admin writes
create policy "whitelist select" on authorized_emails for select to authenticated
  using (email = auth_email() or is_admin());
create policy "whitelist superadmin write" on authorized_emails for all to authenticated
  using (is_super_admin()) with check (is_super_admin());

-- Students: own profile for self, all for admins
create policy "students select" on students for select to authenticated
  using (email = auth_email() or is_admin());
create policy "students admin write" on students for all to authenticated
  using (is_admin()) with check (is_admin());

-- Admin profiles: self + admins read; super_admin manages
create policy "admins select" on admins for select to authenticated
  using (email = auth_email() or is_admin());
create policy "admins superadmin write" on admins for all to authenticated
  using (is_super_admin()) with check (is_super_admin());

-- Submissions: students own rows only; admins everything
create policy "submissions select" on submissions for select to authenticated
  using (student_id = my_student_id() or is_admin());
create policy "submissions student insert" on submissions for insert to authenticated
  with check (student_id = my_student_id());
create policy "submissions admin update" on submissions for update to authenticated
  using (is_admin()) with check (is_admin());
create policy "submissions superadmin delete" on submissions for delete to authenticated
  using (is_super_admin());

-- Authors: owner student can add/delete; admins can only edit text
create policy "authors select" on submission_authors for select to authenticated
  using (is_admin() or exists (
    select 1 from submissions s where s.id = submission_id and s.student_id = my_student_id()));
create policy "authors student insert" on submission_authors for insert to authenticated
  with check (exists (
    select 1 from submissions s where s.id = submission_id and s.student_id = my_student_id()));
create policy "authors student delete" on submission_authors for delete to authenticated
  using (exists (
    select 1 from submissions s where s.id = submission_id and s.student_id = my_student_id()));
create policy "authors admin update" on submission_authors for update to authenticated
  using (is_admin()) with check (is_admin());

-- Status history: append-only via trigger; readable by owner/admin
create policy "status_history select" on status_history for select to authenticated
  using (is_admin() or exists (
    select 1 from submissions s where s.id = submission_id and s.student_id = my_student_id()));

-- Remarks: admins write; owner/admin read
create policy "remarks select" on remarks for select to authenticated
  using (is_admin() or exists (
    select 1 from submissions s where s.id = submission_id and s.student_id = my_student_id()));
create policy "remarks admin insert" on remarks for insert to authenticated
  with check (is_admin());

-- Certificates: admins issue; owner/admin read
create policy "certificates select" on certificates for select to authenticated
  using (is_admin() or exists (
    select 1 from submissions s where s.id = submission_id and s.student_id = my_student_id()));
create policy "certificates admin insert" on certificates for insert to authenticated
  with check (is_admin());

-- Problems + defects: owner/admin read; admins manage
create policy "problems select" on problems for select to authenticated
  using (is_admin() or exists (
    select 1 from submissions s where s.id = submission_id and s.student_id = my_student_id()));
create policy "problems admin write" on problems for all to authenticated
  using (is_admin()) with check (is_admin());

create policy "defects select" on formality_defects for select to authenticated
  using (is_admin() or exists (
    select 1 from submissions s where s.id = submission_id and s.student_id = my_student_id()));
create policy "defects admin write" on formality_defects for all to authenticated
  using (is_admin()) with check (is_admin());

create policy "defect comments select" on formality_defect_comments for select to authenticated
  using (is_admin() or exists (
    select 1 from formality_defects d join submissions s on s.id = d.submission_id
    where d.id = formality_defect_id and s.student_id = my_student_id()));
create policy "defect comments admin insert" on formality_defect_comments for insert to authenticated
  with check (is_admin());

-- Notification log: admins read all; students read rows addressed to them
create policy "notifications select" on notifications_log for select to authenticated
  using (is_admin() or recipient = auth_email());

-- Admin action log: super_admin reads; admins may write their own actions
create policy "action log select" on admin_action_log for select to authenticated
  using (is_super_admin());
create policy "action log insert" on admin_action_log for insert to authenticated
  with check (is_admin());

-- Events: any authenticated user reads; admins manage
create policy "events select" on events for select to authenticated using (true);
create policy "events admin write" on events for all to authenticated
  using (is_admin()) with check (is_admin());

-- Registrations: students manage own rows; admins read all + approve/decline
create policy "registrations select" on event_registrations for select to authenticated
  using (student_id = my_student_id() or is_admin());
create policy "registrations student insert" on event_registrations for insert to authenticated
  with check (student_id = my_student_id());
create policy "registrations student cancel" on event_registrations for delete to authenticated
  using (student_id = my_student_id());
create policy "registrations admin update" on event_registrations for update to authenticated
  using (is_admin()) with check (is_admin());

-- ============================================================
-- Grants
-- ============================================================
grant execute on function auth_email() to authenticated;
grant execute on function my_role() to authenticated;
grant execute on function is_admin() to authenticated;
grant execute on function is_super_admin() to authenticated;
grant execute on function my_student_id() to authenticated;
grant execute on function log_admin_action(text, text, jsonb) to authenticated;


-- ============================================================
-- TODO later (Phase 5/6 — needs pg_cron + Edge Functions):
--   SER deadline reminders (monthly from month 17 until handled)
--   Formality defect deadline reminders (monthly from final month)
--   Notification emails via Resend edge function
--   Automatic 10-year archiving job
-- ============================================================

-- Table privileges (RLS still filters rows)
grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage, select on all sequences in schema public to authenticated;
grant execute on all functions in schema public to authenticated;

-- ==========================================================================
-- 02. Table grants and permission fixes
-- ==========================================================================

-- ============================================================
-- QCU ITSO — Schema fixups (run once after schema.sql)
-- ============================================================

-- Events need a venue (onsite location or online meeting link) + start time
alter table events add column if not exists venue text;
alter table events add column if not exists start_time time;

-- Table privileges: RLS only filters rows the role can already reach.
-- Some Supabase projects don't auto-grant on SQL-created tables.
grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage, select on all sequences in schema public to authenticated;
grant execute on all functions in schema public to authenticated;
alter default privileges in schema public grant select, insert, update, delete on tables to authenticated;
alter default privileges in schema public grant usage, select on sequences to authenticated;
alter default privileges in schema public grant execute on functions to authenticated;
grant usage on schema public to service_role;
grant select, insert, update, delete on all tables in schema public to service_role;
grant usage, select on all sequences in schema public to service_role;
grant execute on all functions in schema public to service_role;
alter default privileges in schema public grant select, insert, update, delete on tables to service_role;
alter default privileges in schema public grant usage, select on sequences to service_role;
alter default privileges in schema public grant execute on functions to service_role;

-- Phase 4 permission split: regular admins can manage STUDENT whitelist
-- entries; only super_admin can touch admin/super_admin rows.
create policy "whitelist admin write students" on authorized_emails
  for all to authenticated
  using (is_admin() and role = 'student')
  with check (is_admin() and role = 'student');

-- ==========================================================================
-- 03. Notifications outbox (notifications_log)
-- ==========================================================================

-- ============================================================
-- QCU ITSO — Phase 5 notifications (run once after fixup.sql)
-- In-app notification rows are created by triggers. delivery_status
-- stays 'pending' until the email Edge Function (Resend) is added.
-- recipient = student email, or 'admin' for the shared admin inbox.
-- ============================================================

alter table notifications_log add column if not exists read_at timestamptz;
create index if not exists notifications_log_recipient_idx on notifications_log (recipient, created_at desc);

create or replace function notify(p_recipient text, p_type text, p_payload jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_recipient is null or p_recipient = '' then return; end if;
  insert into notifications_log (recipient, type, payload) values (p_recipient, p_type, p_payload);
end $$;

create or replace function submission_owner_email(p_submission uuid) returns text
language sql stable security definer set search_path = public as $$
  select st.email from submissions s join students st on st.id = s.student_id where s.id = p_submission
$$;

create or replace function submission_payload(p_submission uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('reference', reference_number, 'title', title) from submissions where id = p_submission
$$;

-- New submission -> admin inbox
create or replace function notify_new_submission() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform notify('admin', 'new_submission', jsonb_build_object('reference', new.reference_number, 'title', new.title));
  return new;
end $$;
drop trigger if exists trg_notify_new_submission on submissions;
create trigger trg_notify_new_submission after insert on submissions
  for each row execute function notify_new_submission();

-- Status change -> student
create or replace function notify_status_change() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform notify(submission_owner_email(new.submission_id), 'status_change',
    submission_payload(new.submission_id) || jsonb_build_object('old', new.old_status, 'new', new.new_status));
  return new;
end $$;
drop trigger if exists trg_notify_status_change on status_history;
create trigger trg_notify_status_change after insert on status_history
  for each row execute function notify_status_change();

-- Remark -> student
create or replace function notify_remark() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform notify(submission_owner_email(new.submission_id), 'remark',
    submission_payload(new.submission_id) || jsonb_build_object('text', left(new.comment_text, 200)));
  return new;
end $$;
drop trigger if exists trg_notify_remark on remarks;
create trigger trg_notify_remark after insert on remarks
  for each row execute function notify_remark();

-- Certificate issued -> student
create or replace function notify_certificate() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform notify(submission_owner_email(new.submission_id), 'certificate', submission_payload(new.submission_id));
  return new;
end $$;
drop trigger if exists trg_notify_certificate on certificates;
create trigger trg_notify_certificate after insert on certificates
  for each row execute function notify_certificate();

-- Formality defect logged -> student
create or replace function notify_defect() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform notify(submission_owner_email(new.submission_id), 'formality_defect',
    submission_payload(new.submission_id) || jsonb_build_object('round', new.round_number, 'deadline', new.deadline_date));
  return new;
end $$;
drop trigger if exists trg_notify_defect on formality_defects;
create trigger trg_notify_defect after insert on formality_defects
  for each row execute function notify_defect();

-- Event registration -> student confirmation + admin inbox; decision -> student
create or replace function notify_registration() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_email text;
  v_name text;
  v_title text;
begin
  select email, full_name into v_email, v_name from students where id = new.student_id;
  select title into v_title from events where id = new.event_id;
  if tg_op = 'INSERT' then
    perform notify(v_email, 'registration_received', jsonb_build_object('event', v_title));
    perform notify('admin', 'registration_request', jsonb_build_object('event', v_title, 'student', v_name));
  elsif new.status is distinct from old.status then
    perform notify(v_email, 'registration_' || new.status::text, jsonb_build_object('event', v_title));
  end if;
  return new;
end $$;
drop trigger if exists trg_notify_registration on event_registrations;
create trigger trg_notify_registration after insert or update of status on event_registrations
  for each row execute function notify_registration();

-- Read access: own inbox only (admins: the shared 'admin' inbox)
drop policy if exists "notifications select" on notifications_log;
create policy "notifications select" on notifications_log for select to authenticated
  using (recipient = auth_email() or (recipient = 'admin' and is_admin()));
create policy "notifications mark read" on notifications_log for update to authenticated
  using (recipient = auth_email() or (recipient = 'admin' and is_admin()))
  with check (recipient = auth_email() or (recipient = 'admin' and is_admin()));

revoke execute on function notify(text, text, jsonb) from public, anon, authenticated;
revoke execute on function submission_owner_email(uuid) from public, anon, authenticated;
revoke execute on function submission_payload(uuid) from public, anon, authenticated;

-- ==========================================================================
-- 04. User profiles and onboarding
-- ==========================================================================

-- ============================================================
-- QCU ITSO — Profiles / legal names (run once after phase3_notifications.sql)
-- First sign-in asks every user for their legal government name.
-- Students also provide student ID + program (creates their profile row
-- when an admin only whitelisted their email).
-- ============================================================

alter table students
  add column if not exists given_name text,
  add column if not exists middle_name text,
  add column if not exists family_name text,
  add column if not exists suffix text,
  add column if not exists profile_completed boolean not null default false;

alter table admins
  add column if not exists given_name text,
  add column if not exists middle_name text,
  add column if not exists family_name text,
  add column if not exists suffix text,
  add column if not exists profile_completed boolean not null default false;

-- Current user's profile (null fields when no profile row yet)
create or replace function my_profile() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select jsonb_build_object('full_name', full_name, 'given_name', given_name, 'middle_name', middle_name,
       'family_name', family_name, 'suffix', suffix, 'profile_completed', profile_completed,
       'student_id_number', student_id_number, 'program_id', program_id)
     from students where email = auth_email()),
    (select jsonb_build_object('full_name', full_name, 'given_name', given_name, 'middle_name', middle_name,
       'family_name', family_name, 'suffix', suffix, 'profile_completed', profile_completed)
     from admins where email = auth_email()),
    jsonb_build_object('profile_completed', false)
  )
$$;

-- One-time onboarding. Students: name + student ID + program. Admins: name only.
create or replace function complete_my_profile(
  p_given text, p_middle text, p_family text, p_suffix text,
  p_student_id_number text default null, p_program_id smallint default null
) returns void language plpgsql security definer set search_path = public as $$
declare
  v_role user_role := my_role();
  v_email text := auth_email();
  v_full text;
  v_college smallint;
begin
  if v_role is null then raise exception 'Not authorized'; end if;
  p_given := nullif(trim(p_given), '');
  p_middle := nullif(trim(p_middle), '');
  p_family := nullif(trim(p_family), '');
  p_suffix := nullif(trim(p_suffix), '');
  if p_given is null or p_family is null then
    raise exception 'Given name and family name are required';
  end if;
  v_full := concat_ws(' ', p_given, p_middle, p_family, p_suffix);

  if v_role = 'student' then
    if exists (select 1 from students where email = v_email and profile_completed) then
      raise exception 'Profile already completed — contact ITSO to change it';
    end if;
    if p_student_id_number is null or p_student_id_number !~ '^\d{2}-\d{4}$' then
      raise exception 'Student ID must be in xx-xxxx format';
    end if;
    select college_id into v_college from programs where id = p_program_id;
    if v_college is null then raise exception 'Select a valid program'; end if;
    insert into students (email, full_name, given_name, middle_name, family_name, suffix,
                          student_id_number, college_id, program_id, profile_completed)
    values (v_email, v_full, p_given, p_middle, p_family, p_suffix,
            p_student_id_number, v_college, p_program_id, true)
    on conflict (email) do update set
      full_name = excluded.full_name, given_name = excluded.given_name,
      middle_name = excluded.middle_name, family_name = excluded.family_name,
      suffix = excluded.suffix, student_id_number = excluded.student_id_number,
      college_id = excluded.college_id, program_id = excluded.program_id,
      profile_completed = true;
  else
    if exists (select 1 from admins where email = v_email and profile_completed) then
      raise exception 'Profile already completed';
    end if;
    insert into admins (email, full_name, given_name, middle_name, family_name, suffix, role, profile_completed)
    values (v_email, v_full, p_given, p_middle, p_family, p_suffix, v_role, true)
    on conflict (email) do update set
      full_name = excluded.full_name, given_name = excluded.given_name,
      middle_name = excluded.middle_name, family_name = excluded.family_name,
      suffix = excluded.suffix, profile_completed = true;
  end if;
end $$;

grant execute on function my_profile() to authenticated;
grant execute on function complete_my_profile(text, text, text, text, text, smallint) to authenticated;
revoke execute on function complete_my_profile(text, text, text, text, text, smallint) from anon;

-- ==========================================================================
-- 05. Scheduled jobs: reminders and auto-archive (pg_cron)
-- ==========================================================================

-- ============================================================
-- QCU ITSO — Phase 6 + 3.7 scheduled jobs (run once after phase4_profiles.sql)
-- Requires the pg_cron extension (Database → Extensions → pg_cron → enable),
-- or the create extension line below.
--
-- Daily at 01:00 UTC (09:00 Philippine time):
--   • SER reminders: once a submission is within 1 month of its 18-month
--     deadline, remind admins monthly until the SER is marked handled
--   • Formality defect reminders: within 1 month of the 2-month deadline,
--     remind admins monthly until the round is resolved
--   • Auto-archive: 10 years after completion_date, or 10 years of no activity
-- ============================================================

create extension if not exists pg_cron;

-- last_activity_date must move on remarks + defect actions, not only status changes
create or replace function bump_submission_activity() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_sub uuid;
begin
  if tg_table_name = 'formality_defect_comments' then
    select submission_id into v_sub from formality_defects where id = new.formality_defect_id;
  else
    v_sub := new.submission_id;
  end if;
  update submissions set last_activity_date = now() where id = v_sub;
  return new;
end $$;

drop trigger if exists trg_activity_remarks on remarks;
create trigger trg_activity_remarks after insert on remarks
  for each row execute function bump_submission_activity();
drop trigger if exists trg_activity_defects on formality_defects;
create trigger trg_activity_defects after insert or update of status on formality_defects
  for each row execute function bump_submission_activity();
drop trigger if exists trg_activity_defect_comments on formality_defect_comments;
create trigger trg_activity_defect_comments after insert on formality_defect_comments
  for each row execute function bump_submission_activity();

-- Reminders. "Monthly" = no reminder for this record in the last month.
create or replace function send_deadline_reminders() returns integer
language plpgsql security definer set search_path = public as $$
declare
  r record;
  v_count integer := 0;
begin
  for r in
    select p.id, p.deadline_date, s.reference_number, s.title
    from problems p join submissions s on s.id = p.submission_id
    where p.problem_type = 'Substantive Examination Request'
      and p.status = 'open' and not s.archived
      and current_date >= (p.deadline_date - interval '1 month')::date
      and not exists (
        select 1 from notifications_log n
        where n.type = 'ser_reminder' and n.payload ->> 'problem_id' = p.id::text
          and n.created_at > now() - interval '1 month')
  loop
    insert into notifications_log (recipient, type, payload) values ('admin', 'ser_reminder',
      jsonb_build_object('problem_id', r.id, 'reference', r.reference_number, 'title', r.title,
        'deadline', r.deadline_date, 'overdue', current_date > r.deadline_date));
    v_count := v_count + 1;
  end loop;

  for r in
    select d.id, d.deadline_date, d.round_number, s.reference_number, s.title
    from formality_defects d join submissions s on s.id = d.submission_id
    where d.status = 'open' and not s.archived
      and current_date >= (d.deadline_date - interval '1 month')::date
      and not exists (
        select 1 from notifications_log n
        where n.type = 'defect_reminder' and n.payload ->> 'defect_id' = d.id::text
          and n.created_at > now() - interval '1 month')
  loop
    insert into notifications_log (recipient, type, payload) values ('admin', 'defect_reminder',
      jsonb_build_object('defect_id', r.id, 'reference', r.reference_number, 'title', r.title,
        'round', r.round_number, 'deadline', r.deadline_date, 'overdue', current_date > r.deadline_date));
    v_count := v_count + 1;
  end loop;

  return v_count;
end $$;

-- Automatic 10-year archiving (no admin review step, per spec 3.7)
create or replace function auto_archive_submissions() returns integer
language plpgsql security definer set search_path = public as $$
declare
  v_count integer;
begin
  with moved as (
    update submissions set
      archived = true,
      archived_date = now(),
      archive_reason = case
        when completion_date is not null and completion_date <= (current_date - interval '10 years')::date
          then 'Completion-based (10 years after completion)'
        else 'Inactivity-based (10 years without activity)'
      end
    where not archived
      and ((completion_date is not null and completion_date <= (current_date - interval '10 years')::date)
        or last_activity_date <= now() - interval '10 years')
    returning id, reference_number, archive_reason
  )
  insert into admin_action_log (admin_email, action_type, target_record, details)
  select 'system', 'auto_archive', reference_number, jsonb_build_object('reason', archive_reason)
  from moved;
  get diagnostics v_count = row_count;
  return v_count;
end $$;

create or replace function itso_daily_jobs() returns void
language plpgsql security definer set search_path = public as $$
begin
  perform send_deadline_reminders();
  perform auto_archive_submissions();
end $$;

revoke execute on function bump_submission_activity() from public, anon, authenticated;
revoke execute on function send_deadline_reminders() from public, anon, authenticated;
revoke execute on function auto_archive_submissions() from public, anon, authenticated;
revoke execute on function itso_daily_jobs() from public, anon, authenticated;

select cron.unschedule(jobid) from cron.job where jobname = 'itso-daily';
select cron.schedule('itso-daily', '0 1 * * *', 'select public.itso_daily_jobs()');

-- ==========================================================================
-- 06. Broken-link reports, events and registrations
-- ==========================================================================

-- ============================================================
-- QCU ITSO — Broken Drive link reporting + new-event announcements
-- (run once after phase5_scheduled_jobs.sql)
-- ============================================================

alter table submissions
  add column if not exists drive_link_reported_at timestamptz,
  add column if not exists drive_link_report_note text,
  add column if not exists drive_link_reported_by text;

-- Owner student or any admin can flag a submission's Drive link as broken/inaccessible.
-- Admins are notified; if an admin reports it, the owner student is notified too.
create or replace function report_broken_link(p_submission uuid, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_owner text := submission_owner_email(p_submission);
begin
  if not (is_admin() or v_owner = auth_email()) then raise exception 'Not authorized'; end if;
  update submissions set
    drive_link_reported_at = now(),
    drive_link_report_note = nullif(left(trim(coalesce(p_note, '')), 300), ''),
    drive_link_reported_by = auth_email(),
    last_activity_date = now()
  where id = p_submission;
  perform notify('admin', 'broken_link',
    submission_payload(p_submission) || jsonb_build_object('note', p_note, 'by', auth_email()));
  if is_admin() then
    perform notify(v_owner, 'broken_link',
      submission_payload(p_submission) || jsonb_build_object('note', p_note, 'by', 'ITSO'));
  end if;
end $$;

-- Owner student replaces the Drive folder link; clears any broken-link flag.
create or replace function update_my_drive_link(p_submission uuid, p_link text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if submission_owner_email(p_submission) is distinct from auth_email() then
    raise exception 'Not authorized';
  end if;
  if p_link is null or trim(p_link) !~ '^https://' then
    raise exception 'Drive link must start with https://';
  end if;
  update submissions set
    drive_folder_link = trim(p_link),
    drive_link_reported_at = null, drive_link_report_note = null, drive_link_reported_by = null,
    last_activity_date = now()
  where id = p_submission and not archived;
  perform notify('admin', 'drive_link_updated', submission_payload(p_submission));
end $$;

-- Admins clear a report after confirming access works.
create or replace function clear_broken_link(p_submission uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'Not authorized'; end if;
  update submissions set drive_link_reported_at = null, drive_link_report_note = null, drive_link_reported_by = null
  where id = p_submission;
end $$;

-- New event -> announcement to every active student
create or replace function notify_new_event() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into notifications_log (recipient, type, payload)
  select st.email, 'new_event',
    jsonb_build_object('event', new.title, 'date', new.event_date, 'mode', new.mode_of_delivery)
  from students st join authorized_emails a on a.email = st.email
  where a.status = 'active';
  return new;
end $$;
drop trigger if exists trg_notify_new_event on events;
create trigger trg_notify_new_event after insert on events
  for each row execute function notify_new_event();

grant execute on function report_broken_link(uuid, text) to authenticated;
grant execute on function update_my_drive_link(uuid, text) to authenticated;
grant execute on function clear_broken_link(uuid) to authenticated;
revoke execute on function report_broken_link(uuid, text) from anon;
revoke execute on function update_my_drive_link(uuid, text) from anon;
revoke execute on function clear_broken_link(uuid) from anon;
revoke execute on function notify_new_event() from public, anon, authenticated;

-- ==========================================================================
-- 07. Email dispatch schedule (pg_net)
-- ==========================================================================

-- ============================================================
-- QCU ITSO — schedule the send-notifications Edge Function
-- (run once after phase6_links_events.sql)
--
-- Requires: pg_net extension (Database → Extensions → pg_net → enable)
-- Before running, replace YOUR-CRON-SECRET below with the value in
-- supabase/cron_secret.local.txt (the same value saved as the
-- CRON_SECRET Edge Function secret). Keep it private.
-- ============================================================

create extension if not exists pg_net;

select cron.unschedule(jobid) from cron.job where jobname = 'itso-email-dispatch';
select cron.schedule(
  'itso-email-dispatch',
  '*/5 * * * *',  -- every 5 minutes
  $$
  select net.http_post(
    url := 'https://YOUR-PROJECT-REF.supabase.co/functions/v1/send-notifications',
    headers := '{"x-cron-secret": "YOUR-CRON-SECRET", "Content-Type": "application/json"}'::jsonb,
    body := '{}'::jsonb
  );
  $$
);

-- ==========================================================================
-- 08. Instant email dispatch trigger
-- ==========================================================================

-- ============================================================
-- QCU ITSO — instant email delivery (run once after phase7_email_cron.sql)
-- A trigger calls the send-notifications Edge Function as soon as
-- notifications are inserted. The 5-minute cron job stays as a backup.
-- Reuses the itso-email-dispatch cron command, so no secret is pasted here.
-- ============================================================

-- Atomically claim pending rows so concurrent runs never send the same email twice.
-- Rows stuck in 'sending' for 10+ minutes (crashed run) are reclaimed.
alter table notifications_log add column if not exists claimed_at timestamptz;

create or replace function claim_pending_notifications(p_limit integer default 50)
returns table (id uuid, recipient text, type text, payload jsonb)
language plpgsql security definer set search_path = public as $$
begin
  return query
  update notifications_log n set delivery_status = 'sending', claimed_at = now()
  where n.id in (
    select x.id from notifications_log x
    where x.delivery_status = 'pending'
       or (x.delivery_status = 'sending' and x.claimed_at < now() - interval '10 minutes')
    order by x.created_at
    limit p_limit
    for update skip locked
  )
  returning n.id, n.recipient, n.type, n.payload;
end $$;

revoke execute on function claim_pending_notifications(integer) from public, anon, authenticated;
grant execute on function claim_pending_notifications(integer) to service_role;

-- Fire the dispatcher once per INSERT statement (a new event notifying every
-- student is one statement -> one call). pg_net is async, so this never slows writes.
create or replace function dispatch_emails_now() returns trigger
language plpgsql security definer set search_path = public, cron as $$
declare
  v_cmd text;
begin
  select command into v_cmd from cron.job where jobname = 'itso-email-dispatch';
  if v_cmd is not null then execute v_cmd; end if;
  return null;
exception when others then
  return null; -- never block the insert; the 5-minute cron will pick it up
end $$;

revoke execute on function dispatch_emails_now() from public, anon, authenticated;

drop trigger if exists trg_dispatch_emails_now on notifications_log;
create trigger trg_dispatch_emails_now after insert on notifications_log
  for each statement execute function dispatch_emails_now();

-- ==========================================================================
-- 09. Self-service profile updates
-- ==========================================================================

-- ============================================================
-- QCU ITSO — Self-service profile update (run once after phase6_links_events.sql)
-- Lets a signed-in user correct their legal name; students can also fix
-- student ID + program. Unlike complete_my_profile this can be re-run.
-- ============================================================

create or replace function update_my_profile(
  p_given text, p_middle text, p_family text, p_suffix text,
  p_student_id_number text default null, p_program_id smallint default null
) returns void language plpgsql security definer set search_path = public as $$
declare
  v_role user_role := my_role();
  v_email text := auth_email();
  v_full text;
  v_college smallint;
begin
  if v_role is null then raise exception 'Not authorized'; end if;
  p_given := nullif(trim(p_given), '');
  p_middle := nullif(trim(p_middle), '');
  p_family := nullif(trim(p_family), '');
  p_suffix := nullif(trim(p_suffix), '');
  if p_given is null or p_family is null then
    raise exception 'Given name and family name are required';
  end if;
  v_full := concat_ws(' ', p_given, p_middle, p_family, p_suffix);

  if v_role = 'student' then
    if p_student_id_number is null or p_student_id_number !~ '^\d{2}-\d{4}$' then
      raise exception 'Student ID must be in xx-xxxx format';
    end if;
    select college_id into v_college from programs where id = p_program_id;
    if v_college is null then raise exception 'Select a valid program'; end if;
    begin
      update students set
        full_name = v_full, given_name = p_given, middle_name = p_middle,
        family_name = p_family, suffix = p_suffix,
        student_id_number = p_student_id_number,
        college_id = v_college, program_id = p_program_id
      where email = v_email;
    exception when unique_violation then
      raise exception 'That student ID is already used by another account';
    end;
    if not found then raise exception 'Profile not found'; end if;
  else
    update admins set
      full_name = v_full, given_name = p_given, middle_name = p_middle,
      family_name = p_family, suffix = p_suffix
    where email = v_email;
    if not found then raise exception 'Profile not found'; end if;
  end if;
end $$;

grant execute on function update_my_profile(text, text, text, text, text, smallint) to authenticated;
revoke execute on function update_my_profile(text, text, text, text, text, smallint) from anon;

notify pgrst, 'reload schema';

-- ==========================================================================
-- 10. Co-author email notifications
-- ==========================================================================

-- ============================================================
-- QCU ITSO — Phase 10 co-author emails
-- Optional email on submission_authors; status/remark/certificate/
-- defect notifications fan out to co-author emails via
-- notify_submission(). Recipients may not have accounts — the
-- email is informational only (no workspace link).
-- ============================================================

alter table submission_authors add column if not exists email text;

-- Normalize before write, then enforce the format on what remains.
create or replace function submission_author_email_normalize() returns trigger
language plpgsql as $$
begin
  new.email := nullif(lower(trim(new.email)), '');
  return new;
end $$;
drop trigger if exists trg_authors_email_norm on submission_authors;
create trigger trg_authors_email_norm before insert or update on submission_authors
  for each row execute function submission_author_email_normalize();

alter table submission_authors drop constraint if exists submission_authors_email_check;
alter table submission_authors add constraint submission_authors_email_check
  check (email is null or email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$');

-- Owner students may update authors (name/email) on their own active submissions.
drop policy if exists "authors student update" on submission_authors;
create policy "authors student update" on submission_authors for update to authenticated
  using (exists (select 1 from submissions s where s.id = submission_id and s.student_id = my_student_id() and not s.archived))
  with check (exists (select 1 from submissions s where s.id = submission_id and s.student_id = my_student_id() and not s.archived));

-- Notify owner + every distinct co-author email on a submission.
create or replace function notify_submission(p_submission uuid, p_type text, p_payload jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_owner text;
  v_email text;
begin
  v_owner := submission_owner_email(p_submission);
  perform notify(v_owner, p_type, p_payload);
  for v_email in
    select distinct a.email from submission_authors a
    where a.submission_id = p_submission and a.email is not null
      and (v_owner is null or lower(a.email) <> lower(v_owner))
  loop
    perform notify(v_email, p_type, p_payload || jsonb_build_object('coauthor', true));
  end loop;
end $$;
revoke execute on function notify_submission(uuid, text, jsonb) from public, anon, authenticated;

-- Re-create the per-event triggers to fan out to co-authors (payloads unchanged).
create or replace function notify_status_change() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform notify_submission(new.submission_id, 'status_change',
    submission_payload(new.submission_id) || jsonb_build_object('old', new.old_status, 'new', new.new_status));
  return new;
end $$;

create or replace function notify_remark() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform notify_submission(new.submission_id, 'remark',
    submission_payload(new.submission_id) || jsonb_build_object('text', left(new.comment_text, 200)));
  return new;
end $$;

create or replace function notify_certificate() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform notify_submission(new.submission_id, 'certificate', submission_payload(new.submission_id));
  return new;
end $$;

create or replace function notify_defect() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform notify_submission(new.submission_id, 'formality_defect',
    submission_payload(new.submission_id) || jsonb_build_object('round', new.round_number, 'deadline', new.deadline_date));
  return new;
end $$;

notify pgrst, 'reload schema';

-- ==========================================================================
-- 11. Filing dates and deadlines
-- ==========================================================================

-- ============================================================
-- QCU ITSO — Phase 11 filing deadlines (run after phase10 —
-- uses notify_submission for co-author fan-out)
-- "Paper Submitted" enum value is deprecated (kept for history);
-- new submissions start at 'Under Review'. Filing date defaults
-- when status hits 'Submitted to IPOPHIL'; SER recomputes on any
-- filing_date change; defects get labels, details and 60 days.
-- ============================================================

alter table submissions alter column current_status set default 'Under Review';
alter table submissions disable trigger trg_status_change;
update submissions set current_status = 'Under Review' where current_status = 'Paper Submitted';
alter table submissions enable trigger trg_status_change;

-- Default filing date the moment status becomes 'Submitted to IPOPHIL'
create or replace function default_filing_date() returns trigger
language plpgsql as $$
begin
  if new.current_status = 'Submitted to IPOPHIL'
     and old.current_status is distinct from new.current_status
     and new.filing_date is null then
    new.filing_date := (now() at time zone 'Asia/Manila')::date;
  end if;
  return new;
end $$;
drop trigger if exists trg_default_filing_date on submissions;
create trigger trg_default_filing_date before update on submissions
  for each row execute function default_filing_date();

-- SER clock follows any filing_date change (must be AFTER UPDATE,
-- not UPDATE OF filing_date — the column is also set by a BEFORE trigger)
drop trigger if exists trg_ser_on_filing on submissions;
create or replace function maybe_create_ser() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_deadline date;
begin
  if new.filing_date is distinct from old.filing_date and new.filing_date is not null then
    v_deadline := (new.filing_date + interval '18 months')::date;
    update problems set date_triggered = new.filing_date, deadline_date = v_deadline
      where submission_id = new.id and problem_type = 'Substantive Examination Request' and status = 'open';
    if not found and not exists (select 1 from problems
        where submission_id = new.id and problem_type = 'Substantive Examination Request') then
      insert into problems (submission_id, problem_type, date_triggered, deadline_date)
      values (new.id, 'Substantive Examination Request', new.filing_date, v_deadline);
    end if;
    perform notify_submission(new.id, 'ser_started',
      submission_payload(new.id) || jsonb_build_object('filing_date', new.filing_date, 'deadline', v_deadline, 'updated', old.filing_date is not null));
    perform notify('admin', 'ser_started',
      submission_payload(new.id) || jsonb_build_object('filing_date', new.filing_date, 'deadline', v_deadline, 'updated', old.filing_date is not null));
  end if;
  return new;
end $$;
create trigger trg_ser_on_filing
  after update on submissions
  for each row execute function maybe_create_ser();

-- Formality defects never apply to Copyright filings
create or replace function reject_copyright_defect() returns trigger
language plpgsql as $$
begin
  if tg_table_name = 'problems' then
    if (to_jsonb(new) ->> 'problem_type') is distinct from 'Formality Defect' then
      return new;
    end if;
  end if;
  if (select filing_type from submissions where id = new.submission_id) = 'Copyright' then
    raise exception 'Formality defects do not apply to Copyright submissions';
  end if;
  return new;
end $$;
drop trigger if exists trg_no_copyright_defect on formality_defects;
create trigger trg_no_copyright_defect before insert on formality_defects
  for each row execute function reject_copyright_defect();
drop trigger if exists trg_no_copyright_defect_prob on problems;
create trigger trg_no_copyright_defect_prob before insert on problems
  for each row execute function reject_copyright_defect();

-- Defect deadline = notice_date + 60 days (was 2 months); fix open rows too
create or replace function set_defect_deadline() returns trigger
language plpgsql as $$
begin
  new.deadline_date := new.notice_date + 60;
  return new;
end $$;
update formality_defects set deadline_date = notice_date + 60 where status = 'open';
update problems p set deadline_date = d.notice_date + 60
  from formality_defects d
  where d.problem_id = p.id and p.problem_type = 'Formality Defect' and p.status = 'open' and d.status = 'open';

alter table formality_defects add column if not exists details text;

-- "1st Formality Defect", "2nd …", "11th/12th/13th" handled
create or replace function defect_label(p_round int) returns text
language sql immutable as $$
  select case
    when p_round % 100 between 11 and 13 then p_round || 'th'
    when p_round % 10 = 1 then p_round || 'st'
    when p_round % 10 = 2 then p_round || 'nd'
    when p_round % 10 = 3 then p_round || 'rd'
    else p_round || 'th' end || ' Formality Defect'
$$;
revoke execute on function defect_label(int) from public, anon, authenticated;

-- Defect notification now carries label/notice/details/60-day window
create or replace function notify_defect() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform notify_submission(new.submission_id, 'formality_defect',
    submission_payload(new.submission_id) || jsonb_build_object(
      'round', new.round_number,
      'label', defect_label(new.round_number),
      'notice_date', new.notice_date,
      'details', left(coalesce(new.details, ''), 1500),
      'days', 60,
      'deadline', new.deadline_date));
  return new;
end $$;

-- Reminders: SER monthly to admin + owner/co-authors; defects at
-- 30d / 7d / due stages (each stage once, most urgent only per run)
create or replace function send_deadline_reminders() returns integer
language plpgsql security definer set search_path = public as $$
declare
  r record;
  v_count integer := 0;
  v_days integer;
  v_stage text;
  v_payload jsonb;
begin
  for r in
    select p.id, p.submission_id, p.deadline_date, s.reference_number, s.title
    from problems p join submissions s on s.id = p.submission_id
    where p.problem_type = 'Substantive Examination Request'
      and p.status = 'open' and not s.archived
      and current_date >= (p.deadline_date - interval '1 month')::date
      and not exists (
        select 1 from notifications_log n
        where n.type = 'ser_reminder' and n.payload ->> 'problem_id' = p.id::text
          and n.created_at > now() - interval '1 month')
  loop
    v_payload := jsonb_build_object('problem_id', r.id, 'reference', r.reference_number, 'title', r.title,
      'deadline', r.deadline_date, 'overdue', current_date > r.deadline_date);
    insert into notifications_log (recipient, type, payload) values ('admin', 'ser_reminder', v_payload);
    perform notify_submission(r.submission_id, 'ser_reminder', v_payload);
    v_count := v_count + 1;
  end loop;

  for r in
    select d.id, d.submission_id, d.deadline_date, d.round_number, s.reference_number, s.title
    from formality_defects d join submissions s on s.id = d.submission_id
    where d.status = 'open' and not s.archived
      and d.deadline_date - current_date <= 30
  loop
    v_days := r.deadline_date - current_date;
    v_stage := case when v_days <= 0 then 'due' when v_days <= 7 then '7d' else '30d' end;
    if not exists (
      select 1 from notifications_log n
      where n.type = 'defect_reminder' and n.payload ->> 'defect_id' = r.id::text
        and n.payload ->> 'stage' = v_stage) then
      v_payload := jsonb_build_object('defect_id', r.id, 'reference', r.reference_number, 'title', r.title,
        'round', r.round_number, 'label', defect_label(r.round_number), 'stage', v_stage,
        'days_left', v_days, 'deadline', r.deadline_date, 'overdue', v_days < 0);
      insert into notifications_log (recipient, type, payload) values ('admin', 'defect_reminder', v_payload);
      perform notify_submission(r.submission_id, 'defect_reminder', v_payload);
      v_count := v_count + 1;
    end if;
  end loop;

  return v_count;
end $$;

notify pgrst, 'reload schema';

-- ==========================================================================
-- 12. Detailed email payloads and status triggers
-- ==========================================================================

-- ============================================================
-- QCU ITSO — Phase 12 detailed emails (run after phase11 —
-- uses notify_submission + defect_label)
-- submission_payload() now carries full filing details so every
-- notification email can render a details table. Status emails
-- move to an AFTER UPDATE trigger on submissions (final row
-- visible); the SER trigger is renamed so it fires first.
-- ============================================================

create or replace function submission_payload(p_submission uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'reference', s.reference_number,
    'title', s.title,
    'type', s.filing_type,
    'status', s.current_status,
    'student', st.full_name,
    'student_id', s.student_submitted_id_number,
    'college', c.name,
    'program', pr.name,
    'authors', (select string_agg(a.author_name, ', ' order by a.order_index)
                from submission_authors a where a.submission_id = s.id),
    'submitted', s.date_created::date,
    'filing_date', s.filing_date,
    'ser_deadline', (select p.deadline_date from problems p
                     where p.submission_id = s.id
                       and p.problem_type = 'Substantive Examination Request'
                       and p.status = 'open' limit 1)
  )
  from submissions s
  join students st on st.id = s.student_id
  join colleges c on c.id = s.college_id
  join programs pr on pr.id = s.program_id
  where s.id = p_submission
$$;

-- Status-change emails: AFTER UPDATE on submissions so the payload
-- reflects the final row. The SER trigger is renamed (a_ prefix) so
-- it runs first and ser_deadline is present in the payload.
drop trigger if exists trg_notify_status_change on status_history;
drop function if exists notify_status_change;
create or replace function notify_submission_status() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.current_status is distinct from old.current_status then
    if new.current_status = 'Approved with Certificate'
       and exists (select 1 from certificates c where c.submission_id = new.id) then
      return new;
    end if;
    perform notify_submission(new.id, 'status_change',
      submission_payload(new.id) || jsonb_build_object(
        'old', old.current_status,
        'new', new.current_status,
        'remark', (select r.comment_text from remarks r
                   where r.submission_id = new.id and r.with_status
                     and r.created_at > now() - interval '5 minutes'
                   order by r.created_at desc limit 1)));
  end if;
  return new;
end $$;
drop trigger if exists trg_notify_submission_status on submissions;
create trigger trg_notify_submission_status after update on submissions
  for each row execute function notify_submission_status();

-- SER recompute (phase11 body; ser_started suppressed when the same
-- update also changed the status — that email already carries it)
drop trigger if exists trg_ser_on_filing on submissions;
create or replace function maybe_create_ser() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_deadline date;
begin
  if new.filing_date is distinct from old.filing_date and new.filing_date is not null then
    v_deadline := (new.filing_date + interval '18 months')::date;
    update problems set date_triggered = new.filing_date, deadline_date = v_deadline
      where submission_id = new.id and problem_type = 'Substantive Examination Request' and status = 'open';
    if not found and not exists (select 1 from problems
        where submission_id = new.id and problem_type = 'Substantive Examination Request') then
      insert into problems (submission_id, problem_type, date_triggered, deadline_date)
      values (new.id, 'Substantive Examination Request', new.filing_date, v_deadline);
    end if;
    if old.current_status is not distinct from new.current_status then
      perform notify_submission(new.id, 'ser_started',
        submission_payload(new.id) || jsonb_build_object('deadline', v_deadline, 'updated', old.filing_date is not null));
      perform notify('admin', 'ser_started',
        submission_payload(new.id) || jsonb_build_object('deadline', v_deadline, 'updated', old.filing_date is not null));
    end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_a_ser_on_filing on submissions;
create trigger trg_a_ser_on_filing after update on submissions
  for each row execute function maybe_create_ser();

-- Remarks written together with a status change ride along in the
-- status email instead of sending a second one.
alter table remarks add column if not exists with_status boolean not null default false;
create or replace function notify_remark() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.with_status then return new; end if;
  perform notify_submission(new.submission_id, 'remark',
    submission_payload(new.submission_id) || jsonb_build_object('text', left(new.comment_text, 1500)));
  return new;
end $$;

-- Certificate email carries the download link
create or replace function notify_certificate() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform notify_submission(new.submission_id, 'certificate',
    submission_payload(new.submission_id) || jsonb_build_object('certificate_link', new.file_reference, 'date_issued', new.date_issued));
  return new;
end $$;

-- Announcement RPC: the app calls this AFTER inserting authors so
-- the payload (and co-author recipients) are complete.
drop trigger if exists trg_notify_new_submission on submissions;
drop function if exists notify_new_submission;
create or replace function announce_submission(p_submission uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if submission_owner_email(p_submission) is distinct from auth_email() then
    raise exception 'Not authorized';
  end if;
  if exists (select 1 from notifications_log n
             where n.type = 'new_submission'
               and n.payload ->> 'reference' =
                   (select reference_number from submissions where id = p_submission)) then
    return;
  end if;
  perform notify('admin', 'new_submission', submission_payload(p_submission));
  perform notify_submission(p_submission, 'submission_received', submission_payload(p_submission));
end $$;
revoke execute on function announce_submission(uuid) from public, anon;
grant execute on function announce_submission(uuid) to authenticated;

-- Event notifications carry the full event details
create or replace function notify_new_event() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into notifications_log (recipient, type, payload)
  select st.email, 'new_event',
    jsonb_build_object('event', new.title, 'activity_type', new.activity_type,
      'activity_other', new.activity_type_other, 'date', new.event_date, 'mode', new.mode_of_delivery,
      'duration_days', new.duration_days, 'duration_hours', new.duration_hours)
  from students st join authorized_emails a on a.email = st.email
  where a.status = 'active';
  return new;
end $$;

create or replace function notify_registration() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_email text;
  v_name text;
  v_sid text;
  v_event jsonb;
begin
  select st.email, st.full_name, st.student_id_number into v_email, v_name, v_sid
    from students st where st.id = new.student_id;
  select jsonb_build_object('event', e.title, 'activity_type', e.activity_type,
      'activity_other', e.activity_type_other, 'date', e.event_date, 'mode', e.mode_of_delivery,
      'duration_days', e.duration_days, 'duration_hours', e.duration_hours,
      'student', v_name, 'student_id', v_sid)
    into v_event from events e where e.id = new.event_id;
  if tg_op = 'INSERT' then
    perform notify(v_email, 'registration_received', v_event);
    perform notify('admin', 'registration_request', v_event);
  elsif new.status is distinct from old.status then
    perform notify(v_email, 'registration_' || new.status::text, v_event);
  end if;
  return new;
end $$;

-- Deadline reminders with full payloads (dedupe keys unchanged)
create or replace function send_deadline_reminders() returns integer
language plpgsql security definer set search_path = public as $$
declare
  r record;
  v_count integer := 0;
  v_days integer;
  v_stage text;
  v_payload jsonb;
begin
  for r in
    select p.id, p.submission_id, p.deadline_date, s.reference_number, s.title
    from problems p join submissions s on s.id = p.submission_id
    where p.problem_type = 'Substantive Examination Request'
      and p.status = 'open' and not s.archived
      and current_date >= (p.deadline_date - interval '1 month')::date
      and not exists (
        select 1 from notifications_log n
        where n.type = 'ser_reminder' and n.payload ->> 'problem_id' = p.id::text
          and n.created_at > now() - interval '1 month')
  loop
    v_payload := submission_payload(r.submission_id) || jsonb_build_object(
      'problem_id', r.id, 'deadline', r.deadline_date, 'overdue', current_date > r.deadline_date);
    insert into notifications_log (recipient, type, payload) values ('admin', 'ser_reminder', v_payload);
    perform notify_submission(r.submission_id, 'ser_reminder', v_payload);
    v_count := v_count + 1;
  end loop;

  for r in
    select d.id, d.submission_id, d.deadline_date, d.round_number, s.reference_number, s.title
    from formality_defects d join submissions s on s.id = d.submission_id
    where d.status = 'open' and not s.archived
      and d.deadline_date - current_date <= 30
  loop
    v_days := r.deadline_date - current_date;
    v_stage := case when v_days <= 0 then 'due' when v_days <= 7 then '7d' else '30d' end;
    if not exists (
      select 1 from notifications_log n
      where n.type = 'defect_reminder' and n.payload ->> 'defect_id' = r.id::text
        and n.payload ->> 'stage' = v_stage) then
      v_payload := submission_payload(r.submission_id) || jsonb_build_object(
        'defect_id', r.id, 'round', r.round_number, 'label', defect_label(r.round_number),
        'stage', v_stage, 'days_left', v_days, 'deadline', r.deadline_date, 'overdue', v_days < 0);
      insert into notifications_log (recipient, type, payload) values ('admin', 'defect_reminder', v_payload);
      perform notify_submission(r.submission_id, 'defect_reminder', v_payload);
      v_count := v_count + 1;
    end if;
  end loop;

  return v_count;
end $$;

notify pgrst, 'reload schema';

-- ==========================================================================
-- 13. Applicant classifications (student / staff / external)
-- ==========================================================================

-- ============================================================
-- QCU ITSO — Phase 13 applicant types (run after phase12)
-- Non-QCU applicants and QCU faculty/staff can file. The whitelist
-- 'student' role stays the generic "applicant" account; students.applicant_type
-- is 'student' | 'staff' | 'external'. Student ID is now optional.
-- ============================================================

do $$ begin
  create type applicant_type as enum ('student', 'staff', 'external');
exception when duplicate_object then null;
end $$;

alter table students
  add column if not exists applicant_type applicant_type not null default 'student',
  add column if not exists affiliation text;

alter table students alter column student_id_number drop not null;
alter table students drop constraint if exists students_student_id_number_check;
alter table students add constraint students_student_id_number_check
  check (student_id_number is null or student_id_number ~ '^\d{2}-\d{4}$');

alter table submissions
  add column if not exists applicant_type applicant_type not null default 'student',
  add column if not exists affiliation text;
alter table submissions alter column college_id drop not null;
alter table submissions alter column program_id drop not null;
alter table submissions alter column student_submitted_id_number drop not null;

-- Current user's profile (null fields when no profile row yet)
create or replace function my_profile() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select jsonb_build_object('full_name', full_name, 'given_name', given_name, 'middle_name', middle_name,
       'family_name', family_name, 'suffix', suffix, 'profile_completed', profile_completed,
       'student_id_number', student_id_number, 'program_id', program_id, 'college_id', college_id,
       'applicant_type', applicant_type, 'affiliation', affiliation)
     from students where email = auth_email()),
    (select jsonb_build_object('full_name', full_name, 'given_name', given_name, 'middle_name', middle_name,
       'family_name', family_name, 'suffix', suffix, 'profile_completed', profile_completed)
     from admins where email = auth_email()),
    jsonb_build_object('profile_completed', false)
  )
$$;

-- One-time onboarding. Applicant-role users: name + classification fields.
-- Admins: name only.
drop function if exists complete_my_profile(text, text, text, text, text, smallint);
create or replace function complete_my_profile(
  p_given text, p_middle text, p_family text, p_suffix text,
  p_applicant_type text default 'student',
  p_student_id_number text default null,
  p_program_id smallint default null,
  p_college_id smallint default null,
  p_affiliation text default null
) returns void language plpgsql security definer set search_path = public as $$
declare
  v_role user_role := my_role();
  v_email text := auth_email();
  v_full text;
  v_college smallint;
begin
  if v_role is null then raise exception 'Not authorized'; end if;
  p_given := nullif(trim(p_given), '');
  p_middle := nullif(trim(p_middle), '');
  p_family := nullif(trim(p_family), '');
  p_suffix := nullif(trim(p_suffix), '');
  p_student_id_number := nullif(trim(p_student_id_number), '');
  p_affiliation := nullif(trim(p_affiliation), '');
  if p_given is null or p_family is null then
    raise exception 'Given name and family name are required';
  end if;
  v_full := concat_ws(' ', p_given, p_middle, p_family, p_suffix);

  if v_role = 'student' then
    if exists (select 1 from students where email = v_email and profile_completed) then
      raise exception 'Profile already completed — contact ITSO to change it';
    end if;
    if p_applicant_type not in ('student', 'staff', 'external') then
      raise exception 'Invalid classification';
    end if;
    if p_applicant_type = 'student' then
      select college_id into v_college from programs where id = p_program_id;
      if v_college is null then raise exception 'Select a valid program'; end if;
      if p_student_id_number is not null and p_student_id_number !~ '^\d{2}-\d{4}$' then
        raise exception 'Student ID must be in xx-xxxx format';
      end if;
      p_college_id := v_college;
      p_affiliation := null;
    elsif p_applicant_type = 'staff' then
      if p_affiliation is null then raise exception 'Office / department is required'; end if;
      if p_college_id is not null and not exists (select 1 from colleges where id = p_college_id) then
        raise exception 'Select a valid college';
      end if;
      p_program_id := null;
      p_student_id_number := null;
    else
      if p_affiliation is null then raise exception 'Organization / institution is required'; end if;
      p_college_id := null;
      p_program_id := null;
      p_student_id_number := null;
    end if;
    insert into students (email, full_name, given_name, middle_name, family_name, suffix,
                          applicant_type, affiliation, student_id_number, college_id, program_id, profile_completed)
    values (v_email, v_full, p_given, p_middle, p_family, p_suffix,
            p_applicant_type::applicant_type, p_affiliation, p_student_id_number, p_college_id, p_program_id, true)
    on conflict (email) do update set
      full_name = excluded.full_name, given_name = excluded.given_name,
      middle_name = excluded.middle_name, family_name = excluded.family_name,
      suffix = excluded.suffix, applicant_type = excluded.applicant_type,
      affiliation = excluded.affiliation, student_id_number = excluded.student_id_number,
      college_id = excluded.college_id, program_id = excluded.program_id,
      profile_completed = true;
  else
    if exists (select 1 from admins where email = v_email and profile_completed) then
      raise exception 'Profile already completed';
    end if;
    insert into admins (email, full_name, given_name, middle_name, family_name, suffix, role, profile_completed)
    values (v_email, v_full, p_given, p_middle, p_family, p_suffix, v_role, true)
    on conflict (email) do update set
      full_name = excluded.full_name, given_name = excluded.given_name,
      middle_name = excluded.middle_name, family_name = excluded.family_name,
      suffix = excluded.suffix, profile_completed = true;
  end if;
end $$;

-- Self-service profile update (re-runnable, unlike complete_my_profile).
drop function if exists update_my_profile(text, text, text, text, text, smallint);
create or replace function update_my_profile(
  p_given text, p_middle text, p_family text, p_suffix text,
  p_applicant_type text default 'student',
  p_student_id_number text default null,
  p_program_id smallint default null,
  p_college_id smallint default null,
  p_affiliation text default null
) returns void language plpgsql security definer set search_path = public as $$
declare
  v_role user_role := my_role();
  v_email text := auth_email();
  v_full text;
  v_college smallint;
begin
  if v_role is null then raise exception 'Not authorized'; end if;
  p_given := nullif(trim(p_given), '');
  p_middle := nullif(trim(p_middle), '');
  p_family := nullif(trim(p_family), '');
  p_suffix := nullif(trim(p_suffix), '');
  p_student_id_number := nullif(trim(p_student_id_number), '');
  p_affiliation := nullif(trim(p_affiliation), '');
  if p_given is null or p_family is null then
    raise exception 'Given name and family name are required';
  end if;
  v_full := concat_ws(' ', p_given, p_middle, p_family, p_suffix);

  if v_role = 'student' then
    if p_applicant_type not in ('student', 'staff', 'external') then
      raise exception 'Invalid classification';
    end if;
    if p_applicant_type = 'student' then
      select college_id into v_college from programs where id = p_program_id;
      if v_college is null then raise exception 'Select a valid program'; end if;
      if p_student_id_number is not null and p_student_id_number !~ '^\d{2}-\d{4}$' then
        raise exception 'Student ID must be in xx-xxxx format';
      end if;
      p_college_id := v_college;
      p_affiliation := null;
    elsif p_applicant_type = 'staff' then
      if p_affiliation is null then raise exception 'Office / department is required'; end if;
      if p_college_id is not null and not exists (select 1 from colleges where id = p_college_id) then
        raise exception 'Select a valid college';
      end if;
      p_program_id := null;
      p_student_id_number := null;
    else
      if p_affiliation is null then raise exception 'Organization / institution is required'; end if;
      p_college_id := null;
      p_program_id := null;
      p_student_id_number := null;
    end if;
    begin
      update students set
        full_name = v_full, given_name = p_given, middle_name = p_middle,
        family_name = p_family, suffix = p_suffix,
        applicant_type = p_applicant_type::applicant_type,
        affiliation = p_affiliation,
        student_id_number = p_student_id_number,
        college_id = p_college_id, program_id = p_program_id
      where email = v_email;
    exception when unique_violation then
      raise exception 'That student ID is already used by another account';
    end;
    if not found then raise exception 'Profile not found'; end if;
  else
    update admins set
      full_name = v_full, given_name = p_given, middle_name = p_middle,
      family_name = p_family, suffix = p_suffix
    where email = v_email;
    if not found then raise exception 'Profile not found'; end if;
  end if;
end $$;

grant execute on function my_profile() to authenticated;
grant execute on function complete_my_profile(text, text, text, text, text, text, smallint, smallint, text) to authenticated;
revoke execute on function complete_my_profile(text, text, text, text, text, text, smallint, smallint, text) from anon;
grant execute on function update_my_profile(text, text, text, text, text, text, smallint, smallint, text) to authenticated;
revoke execute on function update_my_profile(text, text, text, text, text, text, smallint, smallint, text) from anon;

-- Submission payload: LEFT JOINs so staff/external rows (no
-- college/program) still produce emails; adds classification + affiliation.
create or replace function submission_payload(p_submission uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'reference', s.reference_number,
    'title', s.title,
    'type', s.filing_type,
    'status', s.current_status,
    'student', st.full_name,
    'student_id', s.student_submitted_id_number,
    'college', c.name,
    'program', pr.name,
    'classification', case s.applicant_type
      when 'staff' then 'QCU Faculty / Staff'
      when 'external' then 'External (Non-QCU)'
      else 'QCU Student' end,
    'affiliation', s.affiliation,
    'authors', (select string_agg(a.author_name, ', ' order by a.order_index)
                from submission_authors a where a.submission_id = s.id),
    'submitted', s.date_created::date,
    'filing_date', s.filing_date,
    'ser_deadline', (select p.deadline_date from problems p
                     where p.submission_id = s.id
                       and p.problem_type = 'Substantive Examination Request'
                       and p.status = 'open' limit 1)
  )
  from submissions s
  join students st on st.id = s.student_id
  left join colleges c on c.id = s.college_id
  left join programs pr on pr.id = s.program_id
  where s.id = p_submission
$$;

-- Registration notifications: include the registrant's classification
-- so admin emails can show it (student_id is null for staff/external).
create or replace function notify_registration() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_email text;
  v_name text;
  v_sid text;
  v_class text;
  v_event jsonb;
begin
  select st.email, st.full_name, st.student_id_number,
         case st.applicant_type
           when 'staff' then 'QCU Faculty / Staff'
           when 'external' then 'External (Non-QCU)'
           else 'QCU Student' end
    into v_email, v_name, v_sid, v_class
    from students st where st.id = new.student_id;
  select jsonb_build_object('event', e.title, 'activity_type', e.activity_type,
      'activity_other', e.activity_type_other, 'date', e.event_date, 'mode', e.mode_of_delivery,
      'duration_days', e.duration_days, 'duration_hours', e.duration_hours,
      'student', v_name, 'student_id', v_sid, 'classification', v_class)
    into v_event from events e where e.id = new.event_id;
  if tg_op = 'INSERT' then
    perform notify(v_email, 'registration_received', v_event);
    perform notify('admin', 'registration_request', v_event);
  elsif new.status is distinct from old.status then
    perform notify(v_email, 'registration_' || new.status::text, v_event);
  end if;
  return new;
end $$;

notify pgrst, 'reload schema';

-- ==========================================================================
-- 14. Security hardening
-- ==========================================================================

-- ============================================================
-- QCU ITSO — Phase 14 security hardening (run after phase13)
-- Closes gaps found in the security review:
--  1. Applicants could set workflow fields (status, filing date,
--     archive flags…) when inserting their own submission.
--  2. Applicants could self-approve event registrations on insert.
--  3. admin_action_log could be written directly / by non-admins,
--     and whitelist changes were not logged.
--  4. Notification "mark read" allowed editing other columns.
--  5. Links (Drive folder, certificate) accepted non-https values
--     such as javascript: URLs.
--  6. Author/remark attribution fields could be spoofed.
-- Safe to re-run.
-- ============================================================

-- ---------- 1. Submission insert guard ----------
-- Runs before trg_submission_ref (alphabetical) so the reference
-- number is always generated by the database.
create or replace function guard_submission_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_college smallint;
begin
  if is_admin() then return new; end if;
  new.reference_number := null;
  new.current_status := 'Under Review';
  new.filing_date := null;
  new.completion_date := null;
  new.date_created := now();
  new.last_activity_date := now();
  new.archived := false;
  new.archived_date := null;
  new.archive_reason := null;
  new.drive_link_reported_at := null;
  new.drive_link_report_note := null;
  new.drive_link_reported_by := null;
  new.title := nullif(trim(new.title), '');
  if new.title is null then raise exception 'Title is required'; end if;
  new.affiliation := nullif(trim(new.affiliation), '');
  new.student_submitted_id_number := nullif(trim(new.student_submitted_id_number), '');
  if new.student_submitted_id_number is not null and new.student_submitted_id_number !~ '^\d{2}-\d{4}$' then
    raise exception 'Student ID must be in xx-xxxx format';
  end if;
  if new.program_id is not null then
    select college_id into v_college from programs where id = new.program_id;
    if v_college is null then raise exception 'Select a valid program'; end if;
    new.college_id := v_college;
  end if;
  if new.applicant_type = 'student' and new.program_id is null then
    raise exception 'QCU students must select a program';
  end if;
  if new.applicant_type in ('staff', 'external') and new.affiliation is null then
    raise exception 'Office / organization is required';
  end if;
  if new.applicant_type = 'external' then
    new.college_id := null; new.program_id := null; new.student_submitted_id_number := null;
  elsif new.applicant_type = 'staff' then
    new.program_id := null; new.student_submitted_id_number := null;
  end if;
  return new;
end $$;
drop trigger if exists trg_0_guard_submission_insert on submissions;
create trigger trg_0_guard_submission_insert before insert on submissions
  for each row execute function guard_submission_insert();
revoke execute on function guard_submission_insert() from public, anon, authenticated;

-- ---------- 5. https-only links (NOT VALID = existing rows untouched) ----------
alter table submissions drop constraint if exists submissions_drive_https;
alter table submissions add constraint submissions_drive_https
  check (drive_folder_link is null or drive_folder_link ~* '^https://') not valid;
alter table certificates drop constraint if exists certificates_link_https;
alter table certificates add constraint certificates_link_https
  check (file_reference is null or file_reference ~* '^https://') not valid;
alter table events drop constraint if exists events_drive_https;
alter table events add constraint events_drive_https
  check (drive_link is null or drive_link ~* '^https://') not valid;

-- ---------- 2. Event registrations always start pending ----------
create or replace function guard_registration_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then
    new.status := 'pending';
    new.registration_date := now();
  end if;
  return new;
end $$;
drop trigger if exists trg_guard_registration_insert on event_registrations;
create trigger trg_guard_registration_insert before insert on event_registrations
  for each row execute function guard_registration_insert();
revoke execute on function guard_registration_insert() from public, anon, authenticated;

-- ---------- 6. Attribution cannot be spoofed ----------
create or replace function stamp_author_role() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.added_by_role := coalesce(my_role(), new.added_by_role);
  else
    new.added_by_role := old.added_by_role;
    new.submission_id := old.submission_id;
  end if;
  return new;
end $$;
drop trigger if exists trg_stamp_author_role on submission_authors;
create trigger trg_stamp_author_role before insert or update on submission_authors
  for each row execute function stamp_author_role();
revoke execute on function stamp_author_role() from public, anon, authenticated;

create or replace function stamp_admin_email() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if nullif(auth_email(), '') is not null then new.admin_email := auth_email(); end if;
  return new;
end $$;
drop trigger if exists trg_stamp_admin_email on remarks;
create trigger trg_stamp_admin_email before insert on remarks
  for each row execute function stamp_admin_email();
drop trigger if exists trg_stamp_admin_email on formality_defect_comments;
create trigger trg_stamp_admin_email before insert on formality_defect_comments
  for each row execute function stamp_admin_email();
revoke execute on function stamp_admin_email() from public, anon, authenticated;

-- ---------- 3. Admin action log: server-written only ----------
create or replace function log_admin_action(p_action text, p_target text, p_details jsonb default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'Not authorized'; end if;
  insert into admin_action_log (admin_email, action_type, target_record, details)
  values (auth_email(), left(p_action, 80), left(p_target, 300), p_details);
end $$;
revoke execute on function log_admin_action(text, text, jsonb) from public, anon;
grant execute on function log_admin_action(text, text, jsonb) to authenticated;

drop policy if exists "action log insert" on admin_action_log;
revoke insert, update, delete on admin_action_log from authenticated, anon;
revoke insert, update, delete on status_history from authenticated, anon;

-- Whitelist changes are logged by the database (covers direct API use too)
create or replace function audit_whitelist() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_by text := coalesce(nullif(auth_email(), ''), 'system');
begin
  if tg_op = 'INSERT' then
    insert into admin_action_log (admin_email, action_type, target_record, details)
    values (v_by, 'whitelist_add', new.email, jsonb_build_object('role', new.role, 'status', new.status));
    return new;
  elsif tg_op = 'DELETE' then
    insert into admin_action_log (admin_email, action_type, target_record, details)
    values (v_by, 'whitelist_remove', old.email, jsonb_build_object('role', old.role));
    return old;
  end if;
  if new.status is distinct from old.status then
    insert into admin_action_log (admin_email, action_type, target_record, details)
    values (v_by, case when new.status = 'active' then 'reactivate_account' else 'deactivate_account' end,
            new.email, jsonb_build_object('role', new.role));
  end if;
  if new.role is distinct from old.role then
    insert into admin_action_log (admin_email, action_type, target_record, details)
    values (v_by, 'whitelist_role_change', new.email, jsonb_build_object('from', old.role, 'to', new.role));
  end if;
  return new;
end $$;
drop trigger if exists trg_audit_whitelist on authorized_emails;
create trigger trg_audit_whitelist after insert or update or delete on authorized_emails
  for each row execute function audit_whitelist();
revoke execute on function audit_whitelist() from public, anon, authenticated;

-- The whitelist email itself must never be rewritten (profiles reference it)
create or replace function freeze_whitelist_email() returns trigger
language plpgsql as $$
begin
  if new.email is distinct from old.email then
    raise exception 'Email addresses cannot be changed; add a new entry instead';
  end if;
  new.added_by := old.added_by;
  new.date_added := old.date_added;
  return new;
end $$;
drop trigger if exists trg_freeze_whitelist_email on authorized_emails;
create trigger trg_freeze_whitelist_email before update on authorized_emails
  for each row execute function freeze_whitelist_email();

create or replace function stamp_whitelist_added_by() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.email := lower(trim(new.email));
  new.added_by := (select id from admins where email = auth_email());
  new.date_added := now();
  return new;
end $$;
drop trigger if exists trg_stamp_whitelist_added_by on authorized_emails;
create trigger trg_stamp_whitelist_added_by before insert on authorized_emails
  for each row execute function stamp_whitelist_added_by();
revoke execute on function stamp_whitelist_added_by() from public, anon, authenticated;

-- ---------- 4. Notifications: mark-read through an RPC only ----------
create or replace function mark_notifications_read(p_ids uuid[]) returns void
language plpgsql security definer set search_path = public as $$
begin
  update notifications_log set read_at = coalesce(read_at, now())
  where id = any(p_ids)
    and (recipient = auth_email() or (recipient = 'admin' and is_admin()));
end $$;
revoke execute on function mark_notifications_read(uuid[]) from public, anon;
grant execute on function mark_notifications_read(uuid[]) to authenticated;

drop policy if exists "notifications mark read" on notifications_log;
revoke insert, update, delete on notifications_log from authenticated, anon;

notify pgrst, 'reload schema';

-- ==========================================================================
-- 15. Audit log and privacy consent
-- ==========================================================================

-- ============================================================
-- QCU ITSO — Phase 15 audit + privacy (run after phase14)
--  1. Admin action log is written ONLY by database triggers, so
--     entries (and their details) cannot be forged or skipped.
--  2. Deactivated accounts immediately lose read access to their
--     own submissions and notifications too.
--  3. Data Privacy Act consent is recorded per account.
-- Safe to re-run.
-- ============================================================

-- ---------- 2. Deactivation also blocks own-data reads ----------
create or replace function my_student_id() returns uuid
language sql stable security definer set search_path = public as $$
  select s.id from students s
  join authorized_emails a on a.email = s.email and a.status = 'active'
  where s.email = auth_email()
$$;

drop policy if exists "notifications select" on notifications_log;
create policy "notifications select" on notifications_log for select to authenticated
  using ((recipient = auth_email() and my_role() is not null) or (recipient = 'admin' and is_admin()));

create or replace function mark_notifications_read(p_ids uuid[]) returns void
language plpgsql security definer set search_path = public as $$
begin
  if my_role() is null then raise exception 'Not authorized'; end if;
  update notifications_log set read_at = coalesce(read_at, now())
  where id = any(p_ids)
    and (recipient = auth_email() or (recipient = 'admin' and is_admin()));
end $$;

-- ---------- 1. Trigger-based admin audit ----------
create or replace function write_audit(p_action text, p_target text, p_details jsonb default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  insert into admin_action_log (admin_email, action_type, target_record, details)
  values (coalesce(nullif(auth_email(), ''), 'system'), p_action, p_target, nullif(jsonb_strip_nulls(coalesce(p_details, '{}'::jsonb)), '{}'::jsonb));
end $$;
revoke execute on function write_audit(text, text, jsonb) from public, anon, authenticated;

-- Only actions performed by a signed-in admin are logged here
-- (system jobs log themselves; applicants' own actions live in status_history / the timeline).
create or replace function acting_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select nullif(auth_email(), '') is not null and is_admin()
$$;
revoke execute on function acting_admin() from public, anon, authenticated;

create or replace function submission_ref(p_submission uuid) returns text
language sql stable security definer set search_path = public as $$
  select reference_number from submissions where id = p_submission
$$;
revoke execute on function submission_ref(uuid) from public, anon, authenticated;

-- Submissions: status, filing date, archive, broken link, edits, deletion
create or replace function audit_submission() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not acting_admin() then return coalesce(new, old); end if;
  if tg_op = 'DELETE' then
    perform write_audit('delete_submission', old.reference_number, jsonb_build_object('title', old.title, 'status', old.current_status));
    return old;
  end if;
  if new.current_status is distinct from old.current_status then
    perform write_audit('status_change', new.reference_number, jsonb_build_object(
      'from', old.current_status, 'to', new.current_status,
      'filing_date', case when new.filing_date is distinct from old.filing_date then new.filing_date end));
  elsif new.filing_date is distinct from old.filing_date then
    perform write_audit('record_filing_date', new.reference_number, jsonb_build_object('from', old.filing_date, 'to', new.filing_date));
  end if;
  if new.archived and not old.archived then
    perform write_audit('archive', new.reference_number, jsonb_build_object('reason', new.archive_reason));
  elsif old.archived and not new.archived then
    perform write_audit('unarchive', new.reference_number);
  end if;
  if new.drive_link_reported_at is not null and old.drive_link_reported_at is null then
    perform write_audit('report_broken_link', new.reference_number, jsonb_build_object('note', new.drive_link_report_note));
  elsif new.drive_link_reported_at is null and old.drive_link_reported_at is not null then
    perform write_audit('clear_broken_link', new.reference_number);
  end if;
  if new.title is distinct from old.title or new.filing_type is distinct from old.filing_type
     or new.drive_folder_link is distinct from old.drive_folder_link then
    perform write_audit('edit_submission', new.reference_number, jsonb_build_object(
      'title', case when new.title is distinct from old.title then old.title || ' → ' || new.title end,
      'filing_type', case when new.filing_type is distinct from old.filing_type then old.filing_type::text || ' → ' || new.filing_type::text end,
      'drive_link', case when new.drive_folder_link is distinct from old.drive_folder_link then 'changed' end));
  end if;
  return new;
end $$;
drop trigger if exists trg_z_audit_submission on submissions;
create trigger trg_z_audit_submission after update or delete on submissions
  for each row execute function audit_submission();

-- Remarks
create or replace function audit_remark() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if acting_admin() then
    perform write_audit('add_remark', submission_ref(new.submission_id),
      jsonb_build_object('text', left(new.comment_text, 300), 'with_status_change', case when new.with_status then true end));
  end if;
  return new;
end $$;
drop trigger if exists trg_z_audit_remark on remarks;
create trigger trg_z_audit_remark after insert on remarks
  for each row execute function audit_remark();

-- Formality defects (log + resolve) and defect replies
create or replace function audit_defect() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not acting_admin() then return new; end if;
  if tg_op = 'INSERT' then
    perform write_audit('log_defect', submission_ref(new.submission_id), jsonb_build_object(
      'label', defect_label(new.round_number), 'notice_date', new.notice_date, 'deadline', new.deadline_date));
  elsif new.status is distinct from old.status then
    perform write_audit(case when new.status = 'resolved' then 'resolve_defect' else 'reopen_defect' end,
      submission_ref(new.submission_id), jsonb_build_object('label', defect_label(new.round_number)));
  end if;
  return new;
end $$;
drop trigger if exists trg_z_audit_defect on formality_defects;
create trigger trg_z_audit_defect after insert or update on formality_defects
  for each row execute function audit_defect();

create or replace function audit_defect_comment() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_sub uuid; v_round smallint;
begin
  if acting_admin() then
    select submission_id, round_number into v_sub, v_round from formality_defects where id = new.formality_defect_id;
    perform write_audit('reply_defect', submission_ref(v_sub),
      jsonb_build_object('label', defect_label(v_round), 'text', left(new.comment_text, 300)));
  end if;
  return new;
end $$;
drop trigger if exists trg_z_audit_defect_comment on formality_defect_comments;
create trigger trg_z_audit_defect_comment after insert on formality_defect_comments
  for each row execute function audit_defect_comment();

-- SER handled
create or replace function audit_problem() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if acting_admin() and new.problem_type = 'Substantive Examination Request'
     and new.status is distinct from old.status then
    perform write_audit(case when new.status = 'resolved' then 'resolve_ser' else 'reopen_ser' end,
      submission_ref(new.submission_id), jsonb_build_object('note', new.resolution_note, 'deadline', new.deadline_date));
  end if;
  return new;
end $$;
drop trigger if exists trg_z_audit_problem on problems;
create trigger trg_z_audit_problem after update on problems
  for each row execute function audit_problem();

-- Certificates
create or replace function audit_certificate() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if acting_admin() then
    perform write_audit('issue_certificate', submission_ref(new.submission_id), jsonb_build_object('link', new.file_reference));
  end if;
  return new;
end $$;
drop trigger if exists trg_z_audit_certificate on certificates;
create trigger trg_z_audit_certificate after insert on certificates
  for each row execute function audit_certificate();

-- Events
create or replace function audit_event() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not acting_admin() then return coalesce(new, old); end if;
  if tg_op = 'INSERT' then
    perform write_audit('create_event', new.title, jsonb_build_object('date', new.event_date, 'mode', new.mode_of_delivery));
  elsif tg_op = 'UPDATE' then
    perform write_audit('update_event', new.title, jsonb_build_object('date', new.event_date, 'mode', new.mode_of_delivery));
  else
    perform write_audit('delete_event', old.title, jsonb_build_object('date', old.event_date));
    return old;
  end if;
  return new;
end $$;
drop trigger if exists trg_z_audit_event on events;
create trigger trg_z_audit_event after insert or update or delete on events
  for each row execute function audit_event();

-- Registration decisions
create or replace function audit_registration() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if acting_admin() and new.status is distinct from old.status then
    perform write_audit('registration_' || new.status::text,
      (select title from events where id = new.event_id),
      jsonb_build_object('applicant', (select coalesce(full_name, email) from students where id = new.student_id)));
  end if;
  return new;
end $$;
drop trigger if exists trg_z_audit_registration on event_registrations;
create trigger trg_z_audit_registration after update on event_registrations
  for each row execute function audit_registration();

-- Authors edited by an admin (cascade deletes from a deleted submission are skipped)
create or replace function audit_author() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not acting_admin() then return coalesce(new, old); end if;
  if tg_op = 'INSERT' then
    perform write_audit('add_author', submission_ref(new.submission_id), jsonb_build_object('name', new.author_name, 'email', new.email));
  elsif tg_op = 'UPDATE' then
    if new.author_name is distinct from old.author_name or new.email is distinct from old.email then
      perform write_audit('edit_author', submission_ref(new.submission_id), jsonb_build_object(
        'from', old.author_name, 'to', case when new.author_name is distinct from old.author_name then new.author_name end,
        'email', case when new.email is distinct from old.email then coalesce(old.email, '—') || ' → ' || coalesce(new.email, '—') end));
    end if;
  else
    if exists (select 1 from submissions where id = old.submission_id) then
      perform write_audit('remove_author', submission_ref(old.submission_id), jsonb_build_object('name', old.author_name));
    end if;
    return old;
  end if;
  return new;
end $$;
drop trigger if exists trg_z_audit_author on submission_authors;
create trigger trg_z_audit_author after insert or update or delete on submission_authors
  for each row execute function audit_author();

-- Names / profiles changed by an admin on someone else's account
create or replace function audit_profile() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if acting_admin() and new.email is distinct from auth_email()
     and new.full_name is distinct from old.full_name then
    perform write_audit('edit_name', new.email, jsonb_build_object('from', old.full_name, 'to', new.full_name));
  end if;
  return new;
end $$;
drop trigger if exists trg_z_audit_profile on students;
create trigger trg_z_audit_profile after update on students
  for each row execute function audit_profile();
drop trigger if exists trg_z_audit_profile on admins;
create trigger trg_z_audit_profile after update on admins
  for each row execute function audit_profile();

-- Revoke every other way of writing log entries: the app no longer
-- logs actions itself, so nobody (not even admins) can add or shape entries.
revoke execute on function log_admin_action(text, text, jsonb) from public, anon, authenticated;
-- auto_archive / whitelist triggers keep inserting directly as the table owner.

-- ---------- 3. Data Privacy Act consent ----------
alter table authorized_emails add column if not exists privacy_consented_at timestamptz;

create or replace function my_privacy_consent() returns timestamptz
language sql stable security definer set search_path = public as $$
  select privacy_consented_at from authorized_emails where email = auth_email() and status = 'active'
$$;

create or replace function record_privacy_consent() returns void
language plpgsql security definer set search_path = public as $$
begin
  if my_role() is null then raise exception 'Not authorized'; end if;
  update authorized_emails set privacy_consented_at = coalesce(privacy_consented_at, now())
  where email = auth_email();
end $$;

revoke execute on function my_privacy_consent() from public, anon;
grant execute on function my_privacy_consent() to authenticated;
revoke execute on function record_privacy_consent() from public, anon;
grant execute on function record_privacy_consent() to authenticated;

notify pgrst, 'reload schema';

-- ==========================================================================
-- 16. Copyright filings exempt from SER
-- ==========================================================================

-- ============================================================
-- QCU ITSO — Phase 16: Copyright filings skip the SER (run after
-- phase15). Copyright works have no Substantive Examination
-- Request, so the filing-date trigger must not create one.
-- ============================================================

-- maybe_create_ser(): same body as phase12, plus a Copyright early
-- return. The trigger (trg_a_ser_on_filing) already points at this
-- function, so only the function is replaced.
create or replace function maybe_create_ser() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_deadline date;
begin
  if new.filing_type = 'Copyright' then return new; end if;
  if new.filing_date is distinct from old.filing_date and new.filing_date is not null then
    v_deadline := (new.filing_date + interval '18 months')::date;
    update problems set date_triggered = new.filing_date, deadline_date = v_deadline
      where submission_id = new.id and problem_type = 'Substantive Examination Request' and status = 'open';
    if not found and not exists (select 1 from problems
        where submission_id = new.id and problem_type = 'Substantive Examination Request') then
      insert into problems (submission_id, problem_type, date_triggered, deadline_date)
      values (new.id, 'Substantive Examination Request', new.filing_date, v_deadline);
    end if;
    if old.current_status is not distinct from new.current_status then
      perform notify_submission(new.id, 'ser_started',
        submission_payload(new.id) || jsonb_build_object('deadline', v_deadline, 'updated', old.filing_date is not null));
      perform notify('admin', 'ser_started',
        submission_payload(new.id) || jsonb_build_object('deadline', v_deadline, 'updated', old.filing_date is not null));
    end if;
  end if;
  return new;
end $$;

-- Resolve (not delete) any open SER problems already created for
-- Copyright submissions. Resolved rows are excluded from
-- send_deadline_reminders (it filters status = 'open').
update problems set status = 'resolved', resolved_date = current_date,
  resolution_note = 'Not applicable: Copyright filings have no Substantive Examination Request'
  where problem_type = 'Substantive Examination Request' and status = 'open'
    and submission_id in (select id from submissions where filing_type = 'Copyright');

notify pgrst, 'reload schema';

-- ==========================================================================
-- First Super Admin (required) — uncomment and edit before running
-- ==========================================================================

-- The whitelist is empty after this file runs, so nobody can sign in until
-- at least one account exists. Replace the email below with your own Google
-- account email, uncomment the two statements, and run them (either here or
-- separately in the SQL Editor).

-- ============================================================
-- insert the first Super Admin account:
-- ============================================================
-- insert into authorized_emails (email, role)
-- values ('YOUR-EMAIL@gmail.com', 'super_admin');
--
-- insert into admins (email, full_name, role)
-- select email, 'ITSO Administrator', 'super_admin'
-- from authorized_emails where email = 'YOUR-EMAIL@gmail.com';
--
-- Test student (optional):
-- insert into authorized_emails (email, role) values ('you+student@gmail.com', 'student');
-- insert into students (email, full_name, student_id_number, college_id, program_id)
-- select 'you+student@gmail.com', 'Test Student', '22-0145', c.id, p.id
-- from colleges c, programs p
-- where c.name = 'College of Computer Studies' and p.name = 'BS Information Technology (BSIT)';

notify pgrst, 'reload schema';
