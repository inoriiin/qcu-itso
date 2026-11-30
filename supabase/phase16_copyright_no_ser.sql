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
