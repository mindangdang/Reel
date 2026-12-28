alter table reel_private.meeting_group add column last_worker_failure_at timestamptz;

-- Group work lives in one transaction. The transaction-scoped lease
-- releases on commit, disconnect or rollback. No persistent claim can strand work.
create function reel_private.group_work_due(p_now timestamptz)
returns setof uuid language sql stable set search_path = '' as $$
  select g.id from reel_private.meeting_group g
  join reel_private.meeting mt on mt.id = g.retention_meeting_id
  where g.status <> 'dissolved' and (
    reel_private.group_any_pair_blocked(g.id)
    or exists (select 1 from reel_private.meeting_group_member m
      join reel_private.account_guard a on a.principal_id = m.account_id
      where m.group_id = g.id and (m.left_at is not null or a.access_revoked))
    or (g.status = 'retention_voting' and (g.retention_deadline < p_now
      or (reel_private.group_all_retain(g.id, mt.id)
          and reel_private.group_meeting_held(mt.id))))
    or (g.status in ('formed','retained') and
        (mt.status = 'cancelled' or (mt.ends_at <= p_now and not exists (
          select 1 from reel_private.group_retention_vote v
          where v.group_id = g.id and v.meeting_id = mt.id))))
    or exists (
      select 1 from reel_private.reunion_proposal rp
      left join reel_private.application_reservation r on r.id = rp.reservation_id
      where rp.group_id = g.id and rp.status in
        ('proposed','consenting','consent_complete','payment_pending')
      and (
        exists (select 1 from reel_private.meeting_group_member m
          join reel_private.user_account u on u.id = m.account_id
          where m.group_id = g.id and u.account_state <> 'normal')
        or (rp.status in ('proposed','consenting') and rp.consent_deadline < p_now)
        or (rp.status = 'payment_pending' and (r.payment_deadline < p_now or
          (select count(*) from reel_private.payment_obligation o
           where o.application_reservation_id = r.id and o.status = 'paid') = 4))
        or (rp.status = 'consent_complete' and (
          least(rp.consent_completed_at + interval '24 hours',
                rp.starts_at - interval '15 minutes') < p_now
          or (g.status = 'retained' and not exists (
            select 1 from reel_private.participant_reservation pr
            join reel_private.meeting_group_member m on m.account_id = pr.account_id
            where m.group_id = g.id and pr.status in ('tentative','confirmed')
              and pr.during && tstzrange(rp.starts_at, rp.ends_at, '[)')))))
    )))
  order by g.last_worker_failure_at nulls first, g.created_at, g.id;
$$;
revoke execute on function reel_private.group_work_due(timestamptz)
from public, anon, authenticated, service_role;

create or replace function public.group_worker_run(p_limit integer)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_now timestamptz := clock_timestamp();
declare v_meeting_id uuid;
declare v_group_id uuid;
declare v_members uuid[];
declare v_meeting_ids uuid[];
declare v_group_ids uuid[];
declare v_failed integer := 0;
declare v_meeting reel_private.meeting%rowtype;
declare v_ensured integer := 0;
declare v_completed integer := 0;
declare v_refreshed integer := 0;
begin
  if p_limit is null or p_limit < 1 or p_limit > 500 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  if not pg_try_advisory_xact_lock(hashtextextended('reel:group-worker', 0)) then
    return jsonb_build_object('data', jsonb_build_object(
      'ensured', 0, 'reunionCompleted', 0, 'refreshed', 0, 'failed', 0, 'busy', true));
  end if;
  for v_meeting_id in
    select m.id from reel_private.meeting m
    where m.application_id is not null
      and (m.ends_at <= v_now or m.status = 'cancelled')
      and not exists (select 1
        from reel_private.meeting_group g
        where g.origin_meeting_id = m.id)
    order by m.created_at, m.id
    limit p_limit
  loop
    perform reel_private.group_ensure_for_meeting(v_meeting_id);
    v_ensured := v_ensured + 1;
  end loop;
  v_meeting_ids := array(
    select id from reel_private.meeting
    where reunion_proposal_id is not null
      and status = 'confirmed' and ends_at <= v_now
    order by last_worker_failure_at nulls first, ends_at, id limit p_limit);
  v_group_ids := array(select reel_private.group_work_due(v_now) limit p_limit);
  -- Lock the union across both batches, rather than taking a second,
  -- potentially lower-ranked guard after locking a meeting.
  select array_agg(distinct account_id order by account_id) into v_members
  from reel_private.meeting_group_member
  where group_id = any(v_group_ids) or group_id in (
    select group_id from reel_private.meeting where id = any(v_meeting_ids));
  if v_members is not null then
    perform reel_private.formation_lock_guards(v_members, true);
  end if;
  foreach v_meeting_id in array v_meeting_ids loop
    begin
      select * into v_meeting from reel_private.meeting
        where id = v_meeting_id for update;
      if v_meeting.status <> 'confirmed'
         or v_meeting.ends_at > clock_timestamp() then
        continue;
      end if;
      update reel_private.meeting
        set status = 'completed', revision = revision + 1,
            updated_at = clock_timestamp()
        where id = v_meeting_id
        returning * into v_meeting;
      update reel_private.meeting_question
        set status = 'expired'
        where meeting_id = v_meeting_id and status = 'sent';
      perform reel_private.settlement_open(v_meeting);
      v_completed := v_completed + 1;
    exception when others then
      update reel_private.meeting set last_worker_failure_at = clock_timestamp()
      where id = v_meeting_id and status = 'confirmed';
      v_failed := v_failed + 1;
    end;
  end loop;
  foreach v_group_id in array v_group_ids loop
    begin
      perform reel_private.group_refresh(v_group_id);
      v_refreshed := v_refreshed + 1;
    exception when others then
      update reel_private.meeting_group set last_worker_failure_at = clock_timestamp()
      where id = v_group_id;
      v_failed := v_failed + 1;
    end;
  end loop;
  return jsonb_build_object('data', jsonb_build_object(
    'ensured', v_ensured, 'reunionCompleted', v_completed,
    'refreshed', v_refreshed, 'failed', v_failed, 'busy', false));
end $$;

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
      where status = 'held_external_review' and review_deadline_at < statement_timestamp())
  ));
$$;
