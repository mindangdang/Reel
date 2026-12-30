-- S4-B2. A revision covers the evidence and financial state used for a
-- decision, including updates made by the existing user and worker paths.
-- Historical cases start at 1. No principal, permission or disposition is seeded.
alter table reel_private.reconciliation_case
  add column revision bigint not null default 1 check (revision > 0);
alter table reel_private.settlement_case
  add column revision bigint not null default 1 check (revision > 0);

create index reconciliation_open_obligation_idx
  on reel_private.reconciliation_case(obligation_id) where status = 'open';
create index reconciliation_open_payment_idx
  on reel_private.reconciliation_case(provider_payment_id) where status = 'open';
create index settlement_review_queue_idx
  on reel_private.settlement_case(created_at, id) where status = 'held_external_review';

create function reel_private.advance_financial_case_revision()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.revision := old.revision + 1;
  return new;
end;
$$;

create trigger settlement_case_revision before update on reel_private.settlement_case
  for each row execute function reel_private.advance_financial_case_revision();
create trigger reconciliation_case_revision before update on reel_private.reconciliation_case
  for each row execute function reel_private.advance_financial_case_revision();

-- An overdue alert is a projection of its settlement case. The worker
-- links it by dedupe key, including for reunions without an application.
create function reel_private.touch_overdue_review()
returns trigger language plpgsql set search_path = '' as $$
begin
  update reel_private.reconciliation_case set revision = revision + 1
    where status = 'open' and dedupe_key = 'settlement-review-overdue:' || new.id::text;
  return new;
end;
$$;

create trigger overdue_review_revision after update on reel_private.settlement_case
  for each row execute function reel_private.touch_overdue_review();

-- .034 locks the meeting anchor before inserting the verdict. A fault
-- verdict leaves the obligation held, so that status alone cannot prevent
-- a second decision. Preserve historical rows, including pre-.038 reviews.
create function reel_private.prevent_duplicate_review()
returns trigger language plpgsql set search_path = '' as $$
begin
  if exists (select from reel_private.attendance_adjudication
      where meeting_id = new.meeting_id and account_id = new.account_id
        and basis = 'operator_review') then
    raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
  end if;
  return new;
end;
$$;

create trigger operator_review_once before insert on reel_private.attendance_adjudication
  for each row when (new.basis = 'operator_review')
  execute function reel_private.prevent_duplicate_review();

-- The private case rows are the serialization points. A concurrent writer
-- either commits before the review's CAS or waits for the decision to finish.
create function reel_private.touch_financial_cases()
returns trigger language plpgsql set search_path = '' as $$
declare
  v_reservation uuid;
  v_obligation uuid;
  v_payment uuid;
  v_application uuid;
  v_refund uuid;
begin
  if tg_table_name in ('attendance_evidence', 'attendance_adjudication') then
    select application_reservation_id into strict v_reservation
      from reel_private.meeting where id = new.meeting_id;
  elsif tg_table_name = 'settlement_line' then
    select application_reservation_id into strict v_reservation
      from reel_private.settlement_case where id = new.settlement_case_id;
  else
    if tg_table_name = 'payment_obligation' then
      v_obligation := new.id;
    else
      v_obligation := new.obligation_id;
      if tg_table_name = 'payment_refund' then
        v_payment := new.provider_payment_id;
        v_refund := new.id;
      elsif tg_table_name = 'provider_payment' then
        v_payment := new.id;
      end if;
    end if;
    select application_reservation_id, application_id into v_reservation, v_application
      from reel_private.payment_obligation where id = v_obligation;
  end if;

  update reel_private.settlement_case set revision = revision + 1
    where application_reservation_id = v_reservation;
  if v_obligation is not null then
    -- Older unknown-refund and start-time cases use a dedupe key as their
    -- only link to the specific refund or application. Never parse detail.
    update reel_private.reconciliation_case set revision = revision + 1
      where status = 'open' and (obligation_id = v_obligation
        or provider_payment_id = v_payment
        or dedupe_key = 'refund-unknown:' || v_refund::text
        or dedupe_key = 'confirm-after-start:' || v_application::text);
  end if;
  return new;
end;
$$;

create trigger settlement_evidence_revision after insert on reel_private.attendance_evidence
  for each row execute function reel_private.touch_financial_cases();
create trigger settlement_adjudication_revision after insert on reel_private.attendance_adjudication
  for each row execute function reel_private.touch_financial_cases();
create trigger settlement_line_revision after insert on reel_private.settlement_line
  for each row execute function reel_private.touch_financial_cases();
create trigger obligation_case_revision after insert or update on reel_private.payment_obligation
  for each row execute function reel_private.touch_financial_cases();
create trigger intent_case_revision after insert or update on reel_private.payment_intent
  for each row execute function reel_private.touch_financial_cases();
create trigger charge_case_revision after insert or update on reel_private.provider_payment
  for each row execute function reel_private.touch_financial_cases();
create trigger refund_case_revision after insert or update on reel_private.payment_refund
  for each row execute function reel_private.touch_financial_cases();

revoke execute on function reel_private.advance_financial_case_revision(),
  reel_private.touch_financial_cases(), reel_private.touch_overdue_review(),
  reel_private.prevent_duplicate_review()
  from public, anon, authenticated, service_role;
