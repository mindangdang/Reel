-- S4-B4 Worker observability, part 2: backlog areas.
--
-- lifecycle_worker_backlog() keeps its exact .033 legacy keys and
-- semantics (the driver and existing tests read them) and gains an
-- additive "areas" object. Each area reports waiting vs overdue
-- counts and oldest ages in seconds. Overdue means a domain
-- deadline that already exists in the contract has passed; where no
-- approved deadline exists (report review, reconciliation, unknown
-- or permanently failed refunds, unprocessed provider events)
-- overdue is null rather than an invented SLA, and the oldest age
-- is the operator's signal. Aggregates only: no account, payment or
-- provider identifiers and no payloads.
--
-- Age bases: overdue age is measured from the missed deadline;
-- waiting age from when the item entered its waiting state
-- (created_at, consent_complete_at, acquired_at, received_at or
-- updated_at as noted per area in the foundation README).
--
-- accountRestrictionExpiry (OD-S4-07): waiting counts active
-- fixed-term restrictions not yet due, overdue counts active
-- restrictions whose expiry has passed and which the lifecycle
-- stage has not lifted yet. Indefinite restrictions are never due
-- and are excluded. Overdue age is measured from expires_at;
-- waiting age from restricted_at.
create function reel_private.worker_backlog_areas()
returns jsonb language plpgsql stable security definer
set search_path = '' as $$
declare
  v_now timestamptz := clock_timestamp();
  v_areas jsonb;
begin
  select jsonb_build_object(
    'reservation', (
      select jsonb_build_object(
        'waiting', count(*) filter (where not due),
        'overdue', count(*) filter (where due),
        'oldestWaitingAgeSeconds', floor(extract(epoch from
          v_now - min(entered_at) filter (where not due)))::bigint,
        'oldestOverdueAgeSeconds', floor(extract(epoch from
          v_now - min(due_at) filter (where due)))::bigint)
      from (
        select
          case
            when a.status in ('applied', 'consenting', 'reconsent_required')
              then v_now > a.consent_deadline
            else v_now > reel_private.reservation_wait_cap(a)
          end as due,
          case
            when a.status in ('applied', 'consenting', 'reconsent_required')
              then a.consent_deadline
            else reel_private.reservation_wait_cap(a)
          end as due_at,
          case when a.status = 'consent_complete'
            then a.consent_complete_at else a.created_at end as entered_at
        from reel_private.application a
        where a.status in ('applied', 'consenting', 'reconsent_required',
                           'consent_complete')
      ) reservation_area),
    'payment', (
      select jsonb_build_object(
        'waiting', count(*) filter (where payment_deadline >= v_now),
        'overdue', count(*) filter (where payment_deadline < v_now),
        'oldestWaitingAgeSeconds', floor(extract(epoch from
          v_now - min(acquired_at) filter (
            where payment_deadline >= v_now)))::bigint,
        'oldestOverdueAgeSeconds', floor(extract(epoch from
          v_now - min(payment_deadline) filter (
            where payment_deadline < v_now)))::bigint,
        'dueObligationsOverdue', (
          select count(*) from reel_private.payment_obligation o
          where o.status = 'due' and o.payment_deadline < v_now))
      from reel_private.application_reservation r
      where r.status = 'tentative'
        and (exists (select 1 from reel_private.application a
              where a.id = r.application_id
                and a.status = 'payment_pending')
          or exists (select 1 from reel_private.reunion_proposal rp
              where rp.id = r.reunion_proposal_id
                and rp.status = 'payment_pending'))),
    'meeting', jsonb_build_object(
      'waiting', null,
      'overdue', (select count(*) from reel_private.meeting
        where application_id is not null and status = 'confirmed'
          and ends_at <= v_now),
      'oldestWaitingAgeSeconds', null,
      'oldestOverdueAgeSeconds', (select floor(extract(epoch from
          v_now - min(ends_at)))::bigint
        from reel_private.meeting
        where application_id is not null and status = 'confirmed'
          and ends_at <= v_now),
      'reunionMeetingsOverdue', (select count(*)
        from reel_private.meeting
        where reunion_proposal_id is not null and status = 'confirmed'
          and ends_at <= v_now),
      'afterRequestsOverdue', (select count(*)
        from reel_private.after_request
        where status = 'requested' and expires_at < v_now),
      'chatPurgeOverdue', (select count(*)
        from reel_private.meeting_chat_message m
        join reel_private.meeting mt on mt.id = m.meeting_id
        where m.status in ('sent', 'deleted')
          and mt.chat_closes_at + interval '90 days' <= v_now
          and not exists (select 1 from reel_private.safety_report r
            where r.context_kind = 'chat_message'
              and r.context_ref_id = m.id
              and r.state in ('submitted', 'under_review')))),
    'groupRetention', (
      select jsonb_build_object(
        'waiting', count(*) filter (where not due),
        'overdue', count(*) filter (where due),
        'oldestWaitingAgeSeconds', floor(extract(epoch from
          v_now - min(created_at) filter (where not due)))::bigint,
        'oldestOverdueAgeSeconds', floor(extract(epoch from
          v_now - min(due_at) filter (where due)))::bigint,
        -- Composite .033 due set (blocked pairs, departed or revoked
        -- members, reunion-driven work) has no single deadline, so
        -- it is reported as a total beside the decomposed counts.
        'dueTotal', (select count(*)
          from reel_private.group_work_due(v_now)))
      from (
        select g.created_at,
          case
            when g.status = 'retention_voting'
              then g.retention_deadline < v_now
            else mt.ends_at <= v_now or mt.status = 'cancelled'
          end as due,
          case when g.status = 'retention_voting'
            then g.retention_deadline else mt.ends_at end as due_at
        from reel_private.meeting_group g
        join reel_private.meeting mt on mt.id = g.retention_meeting_id
        where g.status = 'retention_voting'
           or (g.status in ('formed', 'retained')
               and (mt.status = 'cancelled' or (mt.ends_at <= v_now
                 and not exists (
                   select 1 from reel_private.group_retention_vote v
                   where v.group_id = g.id and v.meeting_id = mt.id))))
      ) group_area),
    'reunion', (
      select jsonb_build_object(
        'waiting', count(*) filter (where not due),
        'overdue', count(*) filter (where due),
        'oldestWaitingAgeSeconds', floor(extract(epoch from
          v_now - min(created_at) filter (where not due)))::bigint,
        'oldestOverdueAgeSeconds', floor(extract(epoch from
          v_now - min(due_at) filter (where due)))::bigint)
      from (
        select rp.created_at,
          v_now > case rp.status
            when 'consent_complete' then least(
              rp.consent_completed_at + interval '24 hours',
              rp.starts_at - interval '15 minutes')
            when 'payment_pending' then r.payment_deadline
            else rp.consent_deadline end as due,
          case rp.status
            when 'consent_complete' then least(
              rp.consent_completed_at + interval '24 hours',
              rp.starts_at - interval '15 minutes')
            when 'payment_pending' then r.payment_deadline
            else rp.consent_deadline end as due_at
        from reel_private.reunion_proposal rp
        left join reel_private.application_reservation r
          on r.id = rp.reservation_id
        where rp.status in ('proposed', 'consenting',
                            'consent_complete', 'payment_pending')
      ) reunion_area),
    'refund', jsonb_build_object(
      'waiting', (select count(*) from reel_private.payment_refund
        where status = 'requested'
           or (status = 'processing' and claimed_until > v_now)),
      'overdue', (select count(*) from reel_private.payment_refund
        where status = 'processing' and claimed_until <= v_now),
      'oldestWaitingAgeSeconds', (select floor(extract(epoch from
          v_now - min(created_at)))::bigint
        from reel_private.payment_refund
        where status = 'requested'
           or (status = 'processing' and claimed_until > v_now)),
      'oldestOverdueAgeSeconds', (select floor(extract(epoch from
          v_now - min(claimed_until)))::bigint
        from reel_private.payment_refund
        where status = 'processing' and claimed_until <= v_now),
      'unknown', (select count(*) from reel_private.payment_refund
        where status = 'unknown'),
      'unknownOldestAgeSeconds', (select floor(extract(epoch from
          v_now - min(updated_at)))::bigint
        from reel_private.payment_refund where status = 'unknown'),
      'permanentFailed', (select count(*)
        from reel_private.payment_refund r
        join reel_private.provider_payment p
          on p.id = r.provider_payment_id
        where r.status = 'failed'
          and r.failure_code in ('account_closed', 'permanent_failure')
          and p.status = 'refund_pending'
          and not exists (select 1 from reel_private.payment_refund newer
            where newer.provider_payment_id = p.id
              and newer.status <> 'failed')),
      'permanentFailedOldestAgeSeconds', (select floor(extract(
          epoch from v_now - min(r.updated_at)))::bigint
        from reel_private.payment_refund r
        join reel_private.provider_payment p
          on p.id = r.provider_payment_id
        where r.status = 'failed'
          and r.failure_code in ('account_closed', 'permanent_failure')
          and p.status = 'refund_pending'
          and not exists (select 1 from reel_private.payment_refund newer
            where newer.provider_payment_id = p.id
              and newer.status <> 'failed'))),
    'reconciliation', jsonb_build_object(
      'waiting', (select count(*) from reel_private.reconciliation_case
        where status = 'open'),
      'overdue', null,
      'oldestWaitingAgeSeconds', (select floor(extract(epoch from
          v_now - min(created_at)))::bigint
        from reel_private.reconciliation_case where status = 'open'),
      'oldestOverdueAgeSeconds', null,
      'byKind', coalesce((select jsonb_object_agg(kind, cases)
        from (select kind, count(*) as cases
              from reel_private.reconciliation_case
              where status = 'open' group by kind) kinds), '{}'::jsonb)),
    'settlementReview', jsonb_build_object(
      'waiting', (select count(*) from reel_private.settlement_case
        where status = 'held_external_review'
          and (review_deadline_at is null or review_deadline_at >= v_now)),
      'overdue', (select count(*) from reel_private.settlement_case
        where status = 'held_external_review'
          and review_deadline_at < v_now),
      'oldestWaitingAgeSeconds', (select floor(extract(epoch from
          v_now - min(created_at)))::bigint
        from reel_private.settlement_case
        where status = 'held_external_review'
          and (review_deadline_at is null or review_deadline_at >= v_now)),
      'oldestOverdueAgeSeconds', (select floor(extract(epoch from
          v_now - min(review_deadline_at)))::bigint
        from reel_private.settlement_case
        where status = 'held_external_review'
          and review_deadline_at < v_now),
      'overdueUnacknowledged', (select count(*)
        from reel_private.settlement_case
        where status = 'held_external_review'
          and review_deadline_at < v_now
          and overdue_acknowledged_at is null),
      'closedOverdueUnacknowledged', (select count(*)
        from reel_private.settlement_case c
        where c.status = 'closed'
          and c.review_deadline_at is not null
          and c.review_deadline_at < v_now
          and c.overdue_acknowledged_at is null
          and exists (select 1 from reel_private.reconciliation_case r
            where r.dedupe_key = 'settlement-review-overdue:' || c.id::text
              and r.status = 'open'))),
    'reportReview', jsonb_build_object(
      'waiting', (select count(*) from reel_private.safety_report
        where state in ('submitted', 'under_review')),
      'overdue', null,
      'oldestWaitingAgeSeconds', (select floor(extract(epoch from
          v_now - min(created_at)))::bigint
        from reel_private.safety_report
        where state in ('submitted', 'under_review')),
      'oldestOverdueAgeSeconds', null,
      'submitted', (select count(*) from reel_private.safety_report
        where state = 'submitted'),
      'underReview', (select count(*) from reel_private.safety_report
        where state = 'under_review')),
    'providerEvents', jsonb_build_object(
      'waiting', (select count(*) from reel_private.provider_event_inbox
        where status = 'received'),
      'overdue', null,
      'oldestWaitingAgeSeconds', (select floor(extract(epoch from
          v_now - min(received_at)))::bigint
        from reel_private.provider_event_inbox where status = 'received'),
      'oldestOverdueAgeSeconds', null),
    'accountRestrictionExpiry', (
      select jsonb_build_object(
        'available', true,
        'waiting', count(*) filter (where expires_at > v_now),
        'overdue', count(*) filter (where expires_at <= v_now),
        'oldestWaitingAgeSeconds', floor(extract(epoch from
          v_now - min(restricted_at) filter (
            where expires_at > v_now)))::bigint,
        'oldestOverdueAgeSeconds', floor(extract(epoch from
          v_now - min(expires_at) filter (
            where expires_at <= v_now)))::bigint)
      from reel_private.account_restriction
      where state = 'active' and expires_at is not null)
  ) into v_areas;
  return v_areas;
end $$;

-- Legacy .033 keys verbatim; "areas" and "generatedAt" are additive.
create or replace function public.lifecycle_worker_backlog()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('data', jsonb_build_object(
    'groups', (select count(*) from reel_private.group_work_due(statement_timestamp())),
    'reunionMeetings', (select count(*) from reel_private.meeting
      where reunion_proposal_id is not null and status = 'confirmed'
        and ends_at <= statement_timestamp()),
    'reservations', (select count(*) from reel_private.application a
      where a.status in ('applied', 'consenting', 'reconsent_required',
                         'consent_complete', 'payment_pending')
        and reel_private.reservation_worker_due_kind(a) is not null),
    'meetings', (select count(*) from reel_private.meeting
      where application_id is not null and status = 'confirmed' and ends_at <= statement_timestamp()),
    'refunds', (select count(*) from reel_private.payment_refund
      where status in ('requested', 'processing')),
    'unknownRefunds', (select count(*) from reel_private.payment_refund
      where status = 'unknown'),
    'failedRefunds', (select count(*) from reel_private.payment_refund r
      join reel_private.provider_payment p on p.id = r.provider_payment_id
      where r.status = 'failed' and p.status = 'refund_pending'
        and not exists (select 1 from reel_private.payment_refund next
          where next.provider_payment_id = p.id and next.status <> 'failed')),
    'overdueReviews', (select count(*) from reel_private.settlement_case
      where status = 'held_external_review' and review_deadline_at < statement_timestamp()),
    'areas', reel_private.worker_backlog_areas(),
    'generatedAt', statement_timestamp()
  ));
$$;

revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function public.lifecycle_worker_backlog()
  from public, anon, authenticated, service_role;
grant execute on function public.lifecycle_worker_backlog() to service_role;
notify pgrst, 'reload schema';
