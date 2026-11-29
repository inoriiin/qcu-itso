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
