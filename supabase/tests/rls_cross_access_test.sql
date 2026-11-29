-- ==========================================================================
-- QCU ITSO — Row Level Security cross-access test
-- Paste the whole file into Supabase SQL Editor and click Run.
--
-- It creates temporary test accounts and data INSIDE A TRANSACTION, signs in
-- as each one (by impersonating the database role + JWT email the website
-- uses), tries things each role must NOT be able to do, and then ROLLS BACK.
-- Nothing is saved and no emails are sent.
--
-- Result:
--   "ALL RLS TESTS PASSED"  → every check passed
--   An error starting "FAIL …" → that protection is not working; send it to
--   your developer. (Run phase14 + phase15 first — older databases fail.)
-- ==========================================================================

begin;

-- ---------- fixtures (as the database owner) ----------
insert into authorized_emails (email, role) values
  ('rls.a@rls-test.invalid', 'student'),
  ('rls.b@rls-test.invalid', 'student'),
  ('rls.off@rls-test.invalid', 'student'),
  ('rls.admin@rls-test.invalid', 'admin'),
  ('rls.super@rls-test.invalid', 'super_admin');
update authorized_emails set status = 'inactive' where email = 'rls.off@rls-test.invalid';

insert into students (email, full_name, college_id, program_id)
select v.email, v.name, p.college_id, p.id
from (values ('rls.a@rls-test.invalid', 'RLS Applicant A'),
             ('rls.b@rls-test.invalid', 'RLS Applicant B'),
             ('rls.off@rls-test.invalid', 'RLS Deactivated')) v(email, name)
cross join (select id, college_id from programs order by id limit 1) p;

insert into admins (email, full_name, role) values
  ('rls.admin@rls-test.invalid', 'RLS Admin', 'admin'),
  ('rls.super@rls-test.invalid', 'RLS Super Admin', 'super_admin');

insert into submissions (student_id, title, program_id, filing_type, drive_folder_link)
select s.id, 'RLS paper of ' || s.full_name, s.program_id, 'Patent', 'https://drive.google.com/rls-test'
from students s where s.email like 'rls.%@rls-test.invalid';

insert into notifications_log (recipient, type, payload) values
  ('rls.b@rls-test.invalid', 'remark', '{"reference":"RLS"}'),
  ('rls.off@rls-test.invalid', 'remark', '{"reference":"RLS"}'),
  ('admin', 'new_submission', '{"reference":"RLS"}');

insert into events (title, activity_type, mode_of_delivery, event_date)
values ('RLS Test Event', 'IP Awareness', 'Online', current_date + 30);

select set_config('rlstest.a_student', (select id::text from students where email = 'rls.a@rls-test.invalid'), true);
select set_config('rlstest.b_student', (select id::text from students where email = 'rls.b@rls-test.invalid'), true);
select set_config('rlstest.a_sub', (select s.id::text from submissions s join students st on st.id = s.student_id where st.email = 'rls.a@rls-test.invalid'), true);
select set_config('rlstest.b_sub', (select s.id::text from submissions s join students st on st.id = s.student_id where st.email = 'rls.b@rls-test.invalid'), true);
select set_config('rlstest.event', (select id::text from events where title = 'RLS Test Event'), true);
select set_config('rlstest.program', (select id::text from programs order by id limit 1), true);
select set_config('rlstest.base_subs', (select count(*)::text from submissions), true);

-- ==========================================================================
-- 1. APPLICANT A
-- ==========================================================================
select set_config('request.jwt.claims', '{"email":"rls.a@rls-test.invalid","role":"authenticated"}', true);
set local role authenticated;

do $$
declare
  c int; ok boolean; r record;
  a_student uuid := current_setting('rlstest.a_student')::uuid;
  b_student uuid := current_setting('rlstest.b_student')::uuid;
  a_sub uuid := current_setting('rlstest.a_sub')::uuid;
  b_sub uuid := current_setting('rlstest.b_sub')::uuid;
  ev uuid := current_setting('rlstest.event')::uuid;
  prog smallint := current_setting('rlstest.program')::smallint;
begin
  -- reading
  select count(*) into c from submissions;
  if c <> 1 then raise exception 'FAIL A1: applicant can see % submissions (expected only their own 1)', c; end if;
  select count(*) into c from submissions where id = b_sub;
  if c <> 0 then raise exception 'FAIL A2: applicant can see another applicant''s submission'; end if;
  select count(*) into c from submission_authors a join submissions s on s.id = a.submission_id where s.id = b_sub;
  if c <> 0 then raise exception 'FAIL A3: applicant can see another applicant''s authors'; end if;
  select count(*) into c from students;
  if c <> 1 then raise exception 'FAIL A4: applicant can see % student profiles (expected 1)', c; end if;
  select count(*) into c from admins;
  if c <> 0 then raise exception 'FAIL A5: applicant can see admin profiles'; end if;
  select count(*) into c from authorized_emails;
  if c <> 1 then raise exception 'FAIL A6: applicant can see % whitelist rows (expected 1)', c; end if;
  select count(*) into c from notifications_log where recipient <> 'rls.a@rls-test.invalid';
  if c <> 0 then raise exception 'FAIL A7: applicant can see other people''s / admin notifications'; end if;
  select count(*) into c from admin_action_log;
  if c <> 0 then raise exception 'FAIL A8: applicant can read the admin action log'; end if;

  -- changing workflow on their own paper
  update submissions set current_status = 'Approved with Certificate' where id = a_sub;
  get diagnostics c = row_count;
  if c <> 0 then raise exception 'FAIL A9: applicant changed the status of their own paper'; end if;
  update submissions set title = 'hacked' where id = b_sub;
  get diagnostics c = row_count;
  if c <> 0 then raise exception 'FAIL A10: applicant edited another applicant''s paper'; end if;
  delete from submissions where id = a_sub;
  get diagnostics c = row_count;
  if c <> 0 then raise exception 'FAIL A11: applicant deleted a submission'; end if;

  -- filing under someone else
  begin
    insert into submissions (student_id, title, program_id, filing_type) values (b_student, 'x', prog, 'Patent');
    ok := true;
  exception when others then ok := false; end;
  if ok then raise exception 'FAIL A12: applicant filed a paper under another applicant'; end if;

  -- inserting a pre-approved paper is neutralized
  insert into submissions (student_id, title, program_id, filing_type, current_status, filing_date, archived, reference_number, drive_folder_link)
  values (a_student, 'RLS self-approved?', prog, 'Patent', 'Approved with Certificate', '2020-01-01', true, 'FAKE-0001', 'https://drive.google.com/x')
  returning current_status, filing_date, archived, reference_number into r;
  if r.current_status <> 'Under Review' or r.filing_date is not null or r.archived or r.reference_number = 'FAKE-0001' then
    raise exception 'FAIL A13: applicant created a submission with forced workflow values (%, %, %, %)', r.current_status, r.filing_date, r.archived, r.reference_number;
  end if;

  -- dangerous links rejected
  begin
    insert into submissions (student_id, title, program_id, filing_type, drive_folder_link)
    values (a_student, 'RLS bad link', prog, 'Patent', 'javascript:alert(1)');
    ok := true;
  exception when others then ok := false; end;
  if ok then raise exception 'FAIL A14: a javascript: Drive link was accepted'; end if;

  -- admin-only tables
  begin insert into remarks (submission_id, comment_text) values (a_sub, 'x'); ok := true; exception when others then ok := false; end;
  if ok then raise exception 'FAIL A15: applicant wrote an ITSO remark'; end if;
  begin insert into certificates (submission_id, file_reference) values (a_sub, 'https://x'); ok := true; exception when others then ok := false; end;
  if ok then raise exception 'FAIL A16: applicant issued a certificate'; end if;
  begin insert into problems (submission_id, problem_type, deadline_date) values (a_sub, 'Formality Defect', current_date); ok := true; exception when others then ok := false; end;
  if ok then raise exception 'FAIL A17: applicant created a problem/defect'; end if;
  begin insert into events (title, activity_type, mode_of_delivery, event_date) values ('x', 'Others', 'Online', current_date); ok := true; exception when others then ok := false; end;
  if ok then raise exception 'FAIL A18: applicant created an event'; end if;

  -- audit log / notifications cannot be forged
  begin insert into admin_action_log (admin_email, action_type) values ('rls.admin@rls-test.invalid', 'fake'); ok := true; exception when others then ok := false; end;
  if ok then raise exception 'FAIL A19: applicant wrote to the admin action log'; end if;
  begin perform log_admin_action('fake', 'x'); ok := true; exception when others then ok := false; end;
  if ok then raise exception 'FAIL A20: applicant used log_admin_action'; end if;
  begin insert into notifications_log (recipient, type) values ('rls.b@rls-test.invalid', 'fake'); ok := true; exception when others then ok := false; end;
  if ok then raise exception 'FAIL A21: applicant created a notification/email'; end if;
  begin update notifications_log set delivery_status = 'sent'; ok := true; exception when others then ok := false; end;
  if ok then raise exception 'FAIL A22: applicant edited notification rows directly'; end if;
  begin insert into status_history (submission_id, new_status) values (a_sub, 'Passed'); ok := true; exception when others then ok := false; end;
  if ok then raise exception 'FAIL A23: applicant wrote status history'; end if;

  -- whitelist
  begin insert into authorized_emails (email, role) values ('rls.new@rls-test.invalid', 'student'); ok := true; exception when others then ok := false; end;
  if ok then raise exception 'FAIL A24: applicant added a whitelist entry'; end if;
  update authorized_emails set role = 'super_admin' where email = 'rls.a@rls-test.invalid';
  get diagnostics c = row_count;
  if c <> 0 then raise exception 'FAIL A25: applicant promoted themselves'; end if;

  -- events
  insert into event_registrations (event_id, student_id, status) values (ev, a_student, 'approved') returning status into r;
  if r.status <> 'pending' then raise exception 'FAIL A26: applicant self-approved an event registration'; end if;
  begin insert into event_registrations (event_id, student_id) values (ev, b_student); ok := true; exception when others then ok := false; end;
  if ok then raise exception 'FAIL A27: applicant registered someone else for an event'; end if;
  update event_registrations set status = 'approved' where event_id = ev;
  get diagnostics c = row_count;
  if c <> 0 then raise exception 'FAIL A28: applicant approved their own registration'; end if;

  -- privileged helpers
  begin perform claim_pending_notifications(10); ok := true; exception when others then ok := false; end;
  if ok then raise exception 'FAIL A29: applicant can claim the email outbox'; end if;
  begin perform itso_daily_jobs(); ok := true; exception when others then ok := false; end;
  if ok then raise exception 'FAIL A30: applicant can run the daily jobs'; end if;
  begin perform clear_broken_link(b_sub); ok := true; exception when others then ok := false; end;
  if ok then raise exception 'FAIL A31: applicant cleared a broken-link report'; end if;
  begin perform announce_submission(b_sub); ok := true; exception when others then ok := false; end;
  if ok then raise exception 'FAIL A32: applicant announced another applicant''s paper'; end if;
end $$;

reset role;

-- ==========================================================================
-- 2. DEACTIVATED ACCOUNT
-- ==========================================================================
select set_config('request.jwt.claims', '{"email":"rls.off@rls-test.invalid","role":"authenticated"}', true);
set local role authenticated;
do $$
declare c int;
begin
  if my_role() is not null then raise exception 'FAIL D1: deactivated account still has a role'; end if;
  select count(*) into c from submissions;
  if c <> 0 then raise exception 'FAIL D2: deactivated account can still read % submissions', c; end if;
  select count(*) into c from notifications_log;
  if c <> 0 then raise exception 'FAIL D3: deactivated account can still read notifications'; end if;
end $$;
reset role;

-- ==========================================================================
-- 3. NOT WHITELISTED (any Google account)
-- ==========================================================================
select set_config('request.jwt.claims', '{"email":"stranger@rls-test.invalid","role":"authenticated"}', true);
set local role authenticated;
do $$
declare c int; ok boolean;
begin
  if my_role() is not null then raise exception 'FAIL N1: unknown account has a role'; end if;
  select (select count(*) from submissions) + (select count(*) from students) + (select count(*) from authorized_emails)
       + (select count(*) from notifications_log) + (select count(*) from submission_authors) into c;
  if c <> 0 then raise exception 'FAIL N2: unknown account can read % rows', c; end if;
  begin perform complete_my_profile('X', null, 'Y', null, 'student', null, current_setting('rlstest.program')::smallint, null, null); ok := true; exception when others then ok := false; end;
  if ok then raise exception 'FAIL N3: unknown account created a profile'; end if;
end $$;
reset role;

-- ==========================================================================
-- 4. ANONYMOUS (no sign-in, public API key only)
-- ==========================================================================
select set_config('request.jwt.claims', '{"role":"anon"}', true);
set local role anon;
do $$
declare c int := 0; ok boolean;
begin
  begin select count(*) into c from submissions; exception when others then c := 0; end;
  if c <> 0 then raise exception 'FAIL P1: anonymous visitor can read submissions'; end if;
  begin select count(*) into c from authorized_emails; exception when others then c := 0; end;
  if c <> 0 then raise exception 'FAIL P2: anonymous visitor can read the whitelist'; end if;
  begin insert into authorized_emails (email) values ('anon@rls-test.invalid'); ok := true; exception when others then ok := false; end;
  if ok then raise exception 'FAIL P3: anonymous visitor wrote to the whitelist'; end if;
end $$;
reset role;

-- ==========================================================================
-- 5. ADMIN (regular)
-- ==========================================================================
select set_config('request.jwt.claims', '{"email":"rls.admin@rls-test.invalid","role":"authenticated"}', true);
set local role authenticated;
do $$
declare c int; ok boolean;
  b_sub uuid := current_setting('rlstest.b_sub')::uuid;
begin
  select count(*) into c from submissions;
  if c < current_setting('rlstest.base_subs')::int then raise exception 'FAIL M1: admin cannot see all submissions'; end if;
  update submissions set current_status = 'Submitted to IPOPHIL' where id = b_sub;
  get diagnostics c = row_count;
  if c <> 1 then raise exception 'FAIL M2: admin could not update a status'; end if;
  begin insert into authorized_emails (email, role) values ('rls.newadmin@rls-test.invalid', 'admin'); ok := true; exception when others then ok := false; end;
  if ok then raise exception 'FAIL M3: regular admin created an admin account'; end if;
  update authorized_emails set role = 'super_admin' where email = 'rls.admin@rls-test.invalid';
  get diagnostics c = row_count;
  if c <> 0 then raise exception 'FAIL M4: regular admin promoted themselves'; end if;
  update authorized_emails set status = 'inactive' where email = 'rls.super@rls-test.invalid';
  get diagnostics c = row_count;
  if c <> 0 then raise exception 'FAIL M5: regular admin deactivated the super admin'; end if;
  insert into authorized_emails (email, role) values ('rls.newapplicant@rls-test.invalid', 'student');
  delete from submissions where id = b_sub;
  get diagnostics c = row_count;
  if c <> 0 then raise exception 'FAIL M6: regular admin deleted a submission'; end if;
  select count(*) into c from admin_action_log;
  if c <> 0 then raise exception 'FAIL M7: regular admin can read the admin action log'; end if;
  begin insert into admin_action_log (admin_email, action_type) values ('someone.else@qcu.edu.ph', 'fake'); ok := true; exception when others then ok := false; end;
  if ok then raise exception 'FAIL M8: admin forged an admin action log entry'; end if;
  begin perform log_admin_action('fake', 'x'); ok := true; exception when others then ok := false; end;
  if ok then raise exception 'FAIL M9: admin can still write custom log entries'; end if;
end $$;
reset role;

-- ==========================================================================
-- 6. SUPER ADMIN
-- ==========================================================================
select set_config('request.jwt.claims', '{"email":"rls.super@rls-test.invalid","role":"authenticated"}', true);
set local role authenticated;
do $$
declare c int;
begin
  select count(*) into c from admin_action_log
  where action_type = 'status_change' and admin_email = 'rls.admin@rls-test.invalid';
  if c <> 1 then raise exception 'FAIL S1: the admin''s status change was not recorded in the audit log (found %)', c; end if;
  select count(*) into c from admin_action_log
  where action_type = 'whitelist_add' and target_record = 'rls.newapplicant@rls-test.invalid';
  if c <> 1 then raise exception 'FAIL S2: whitelist addition was not recorded in the audit log'; end if;
  insert into authorized_emails (email, role) values ('rls.newadmin2@rls-test.invalid', 'admin');
end $$;
reset role;

rollback;

select 'ALL RLS TESTS PASSED' as result;
