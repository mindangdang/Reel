-- Transactional, recipient-scoped financial notices. The only payload
-- is the existing opaque navigation anchor and a fixed event type.
create sequence reel_private.financial_notice_revision;
revoke all on sequence reel_private.financial_notice_revision
from public, anon, authenticated, service_role;

create function reel_private.financial_notice()
returns trigger language plpgsql volatile set search_path = '' as $$
declare v_event text;
declare v_kind text := 'settlement';
declare v_reservation uuid;
declare v_recipient uuid;
declare v_anchor uuid;
declare v_revision bigint;
begin
  if tg_table_name = 'payment_obligation' then
    v_kind := 'payment';
    v_recipient := new.account_id;
    v_reservation := new.application_reservation_id;
    if tg_op = 'INSERT' and new.status = 'due' then
      v_event := 'payment.needed';
    elsif tg_op = 'UPDATE' and new.status = 'expired' and old.status = 'due' then
      v_event := 'payment.expired';
    end if;
  elsif tg_table_name = 'payment_intent' then
    v_kind := 'payment';
    v_event := 'payment.failed';
    select application_reservation_id, account_id into v_reservation, v_recipient
    from reel_private.payment_obligation where id = new.obligation_id;
  elsif tg_table_name = 'payment_refund' then
    v_event := 'refund.completed';
    select application_reservation_id, account_id into v_reservation, v_recipient
    from reel_private.payment_obligation where id = new.obligation_id;
  elsif tg_table_name = 'settlement_case' then
    v_reservation := new.application_reservation_id;
    v_event := case when new.status = 'closed' then 'settlement.decided'
                   else 'settlement.updated' end;
  elsif tg_table_name = 'attendance_adjudication' then
    v_recipient := new.account_id;
    select application_reservation_id into v_reservation
    from reel_private.meeting where id = new.meeting_id;
    if new.status = 'disputed' then
      v_event := 'dispute.filed';
    elsif exists (select 1 from reel_private.attendance_adjudication
      where meeting_id = new.meeting_id and account_id = new.account_id
        and version = new.version - 1 and status = 'disputed') then
      v_event := 'dispute.resolved';
    end if;
  end if;
  if v_event is null then return new; end if;
  select coalesce(application_id, reunion_proposal_id) into strict v_anchor
  from reel_private.application_reservation where id = v_reservation;
  v_revision := nextval('reel_private.financial_notice_revision');
  perform reel_private.formation_notify(o.account_id, v_event, v_anchor,
    v_revision, v_kind, v_anchor)
  from reel_private.payment_obligation o
  where o.application_reservation_id = v_reservation and o.status <> 'waived'
    and (v_recipient is null or o.account_id = v_recipient)
  order by o.account_id;
  return new;
end $$;
revoke execute on function reel_private.financial_notice()
from public, anon, authenticated, service_role;

create trigger financial_obligation_notice
after insert or update of status on reel_private.payment_obligation
for each row execute function reel_private.financial_notice();
create trigger financial_failed_notice
after update of status on reel_private.payment_intent
for each row when (new.status = 'failed' and old.status <> new.status)
execute function reel_private.financial_notice();
create trigger financial_refund_notice
after update of status on reel_private.payment_refund
for each row when (new.status = 'succeeded' and old.status <> new.status)
execute function reel_private.financial_notice();
create trigger financial_settlement_open
after insert on reel_private.settlement_case
for each row execute function reel_private.financial_notice();
create trigger financial_settlement_change
after update on reel_private.settlement_case
for each row when (old.status <> new.status or old.adjudication_version <> new.adjudication_version)
execute function reel_private.financial_notice();
create trigger financial_dispute_notice
after insert on reel_private.attendance_adjudication
for each row execute function reel_private.financial_notice();

create or replace function reel_private.sprint1_inbox_relation(
  p_actor uuid, p_kind text, p_destination uuid, p_event uuid
) returns boolean language plpgsql stable set search_path = '' as $$
declare v_event_type text;
declare v_aggregate uuid;
declare v_app reel_private.application%rowtype;
declare v_question reel_private.meeting_question%rowtype;
declare v_meeting reel_private.meeting%rowtype;
declare v_group reel_private.meeting_group%rowtype;
declare v_proposal reel_private.reunion_proposal%rowtype;
begin
  if p_actor is null or p_destination is null then
    return false;
  end if;
  if p_kind = 'plan' then
    select o.event_type, o.aggregate_id into v_event_type, v_aggregate
    from reel_private.outbox o
    where o.id = p_event and o.recipient = p_actor;
    if not found or v_aggregate is distinct from p_destination
       or v_event_type not in (
         'plan.created', 'plan.updated', 'plan.publish_requested',
         'plan.approved', 'plan.published', 'plan.paused',
         'plan.closed') then
      return false;
    end if;
    return exists (
      select 1 from reel_private.plan p
      join reel_private.team t on t.id = p.team_id
      where p.id = p_destination and t.state = 'active'
        and (p_actor = t.inviter or p_actor = t.accepter)
        and not reel_private.formation_pair_blocked(
          t.inviter, t.accepter));
  end if;

  -- S3-E kinds: aggregate carries the specific row, the
  -- destination is the navigation target (application id, or
  -- proposal id for a reunion meeting; group/proposal id for
  -- group/reunion).
  if p_kind in ('question', 'venue', 'interest', 'after',
                'payment', 'settlement', 'group', 'reunion') then
    select o.event_type, o.aggregate_id into v_event_type, v_aggregate
    from reel_private.outbox o
    where o.id = p_event and o.recipient = p_actor;
    if not found then
      return false;
    end if;

    if p_kind = 'question' then
      if v_event_type not in ('question.received',
                              'answer.received') then
        return false;
      end if;
      select * into v_question from reel_private.meeting_question
        where id = v_aggregate;
      if not found
         or p_actor not in (v_question.asker_id,
                            v_question.recipient_id) then
        return false;
      end if;
      if v_event_type = 'question.received'
         and p_actor <> v_question.recipient_id then
        return false;
      end if;
      if v_event_type = 'answer.received'
         and p_actor <> v_question.asker_id then
        return false;
      end if;
      select * into v_meeting from reel_private.meeting
        where id = v_question.meeting_id;
      if not found
         or p_destination is distinct from
              coalesce(v_meeting.application_id, v_meeting.reunion_proposal_id)
         or v_meeting.status = 'cancelled'
         or v_question.status = 'deleted'
         or reel_private.formation_pair_blocked(
              v_question.asker_id, v_question.recipient_id) then
        return false;
      end if;
      return true;
    end if;

    if p_kind = 'venue' then
      if v_event_type not in ('venue.change_requested',
                              'venue.changed') then
        return false;
      end if;
      select m.* into v_meeting
      from reel_private.meeting_venue v
      join reel_private.meeting m on m.id = v.meeting_id
      where v.id = v_aggregate
        and ((v_event_type = 'venue.change_requested'
              and v.status in ('pending_consent', 'active',
                               'rejected', 'superseded'))
             or (v_event_type = 'venue.changed'
                 and v.status in ('active', 'superseded')));
      if not found
         or p_destination is distinct from
              coalesce(v_meeting.application_id, v_meeting.reunion_proposal_id)
         or v_meeting.status = 'cancelled'
         or not exists (
              select 1 from reel_private.meeting_participant mp
              where mp.meeting_id = v_meeting.id
                and mp.account_id = p_actor)
         or reel_private.meeting_any_pair_blocked(v_meeting.id) then
        return false;
      end if;
      return true;
    end if;

    if p_kind = 'interest' then
      if v_event_type <> 'interest.received' then
        return false;
      end if;
      select m.* into v_meeting
      from reel_private.meeting_interest i
      join reel_private.meeting m on m.id = i.meeting_id
      where i.id = v_aggregate and i.recipient_id = p_actor
        and i.status = 'sent'
        and not reel_private.formation_pair_blocked(
              i.sender_id, i.recipient_id);
      if not found
         or p_destination is distinct from
              coalesce(v_meeting.application_id, v_meeting.reunion_proposal_id) then
        return false;
      end if;
      return true;
    end if;

    if p_kind = 'after' then
      if v_event_type not in ('after.requested', 'after.decided') then
        return false;
      end if;
      select m.* into v_meeting
      from reel_private.after_request r
      join reel_private.meeting m on m.id = r.meeting_id
      where r.id = v_aggregate
        and ((v_event_type = 'after.requested'
              and r.recipient_id = p_actor
              and r.status = 'requested'
              and not reel_private.formation_pair_blocked(
                    r.requester_id, r.recipient_id))
             or (v_event_type = 'after.decided'
                 and r.requester_id = p_actor
                 and r.status in ('accepted', 'declined',
                                  'expired')));
      if not found
         or p_destination is distinct from
              coalesce(v_meeting.application_id, v_meeting.reunion_proposal_id) then
        return false;
      end if;
      return true;
    end if;

    if p_kind in ('payment', 'settlement') then
      -- The destination is the application or proposal, never a processor reference.
      if v_aggregate is distinct from p_destination then
        return false;
      end if;
      if p_kind = 'payment' and v_event_type not in (
           'payment.needed', 'payment.expired',
           'payment.failed') then
        return false;
      end if;
      if p_kind = 'settlement' and v_event_type not in (
           'settlement.updated', 'settlement.decided',
           'dispute.filed', 'dispute.resolved',
           'refund.completed') then
        return false;
      end if;
      -- Recheck the viewer's own obligation and the immutable anchor.
      -- Confirmed settlement rights survive Group dissolution.
      return exists (
        select 1 from reel_private.payment_obligation o
        join reel_private.application_reservation r on r.id = o.application_reservation_id
        where o.account_id = p_actor and o.status <> 'waived'
          and coalesce(r.application_id, r.reunion_proposal_id) = p_destination
          and (r.application_id = o.application_id or r.reunion_proposal_id = o.reunion_proposal_id)
          and (v_event_type not in ('payment.needed','payment.failed')
            or (o.status = 'due' and r.status = 'tentative' and o.payment_deadline >= statement_timestamp()))
          and (v_event_type <> 'payment.expired' or o.status = 'expired')
          and (v_event_type <> 'refund.completed' or exists (
            select 1 from reel_private.payment_refund f
            where f.obligation_id = o.id and f.status = 'succeeded'))
          and (v_event_type not in ('settlement.updated','settlement.decided','dispute.filed','dispute.resolved')
            or exists (select 1 from reel_private.settlement_case c
                       where c.application_reservation_id = r.id))
      );
    end if;

    if p_kind = 'group' then
      if v_event_type not in (
           'group.retention_opened', 'group.retention_vote',
           'group.retained', 'group.dissolved')
         or v_aggregate is distinct from p_destination then
        return false;
      end if;
      select * into v_group from reel_private.meeting_group
        where id = p_destination;
      if not found or not exists (
           select 1 from reel_private.meeting_group_member gm
           where gm.group_id = v_group.id
             and gm.account_id = p_actor and gm.left_at is null) then
        return false;
      end if;
      if v_event_type = 'group.dissolved' then
        return v_group.status = 'dissolved';
      end if;
      if v_group.status = 'dissolved'
         or reel_private.group_any_pair_blocked(v_group.id) then
        return false;
      end if;
      if v_event_type = 'group.retention_opened'
         and v_group.status not in ('retention_voting',
                                    'retained') then
        return false;
      end if;
      if v_event_type = 'group.retained'
         and v_group.status <> 'retained' then
        return false;
      end if;
      return true;
    end if;

    if p_kind = 'reunion' then
      if v_event_type not in (
           'reunion.proposed', 'reunion.consent',
           'reunion.consent_complete', 'reunion.payment_pending',
           'reunion.confirmed', 'reunion.decided')
         or v_aggregate is distinct from p_destination then
        return false;
      end if;
      select * into v_proposal from reel_private.reunion_proposal
        where id = p_destination;
      if not found or not exists (
           select 1 from reel_private.meeting_group_member gm
           where gm.group_id = v_proposal.group_id
             and gm.account_id = p_actor and gm.left_at is null) then
        return false;
      end if;
      if v_event_type = 'reunion.decided' then
        return v_proposal.status in (
          'declined', 'expired', 'withdrawn', 'invalidated',
          'payment_failed', 'confirmed', 'cancelled');
      end if;
      if reel_private.group_any_pair_blocked(v_proposal.group_id) then
        return false;
      end if;
      if v_event_type = 'reunion.confirmed' then
        return v_proposal.status = 'confirmed';
      end if;
      if v_event_type = 'reunion.payment_pending' then
        return v_proposal.status in ('payment_pending',
                                     'confirmed');
      end if;
      return v_proposal.status in (
        'proposed', 'consenting', 'consent_complete',
        'payment_pending', 'confirmed');
    end if;

    return false;
  end if;

  if p_kind not in ('application', 'consent', 'reservation',
                    'meeting') then
    return false;
  end if;
  select o.event_type, o.aggregate_id into v_event_type, v_aggregate
  from reel_private.outbox o
  where o.id = p_event and o.recipient = p_actor;
  if not found or v_aggregate is distinct from p_destination then
    return false;
  end if;
  if p_kind = 'application' and v_event_type not in (
       'application.received', 'application.created',
       'application.decided') then
    return false;
  end if;
  if p_kind = 'consent' and v_event_type not in (
       'application.consent_complete',
       'application.reconsent_required') then
    return false;
  end if;
  if p_kind = 'reservation'
     and v_event_type <> 'reservation.acquired' then
    return false;
  end if;
  if p_kind = 'meeting' and v_event_type not in (
       'meeting.confirmed', 'meeting.cancelled') then
    return false;
  end if;
  select * into v_app from reel_private.application
    where id = p_destination;
  if not found
     or reel_private.application_viewer_team(v_app, p_actor)
          is null then
    return false;
  end if;
  if v_event_type in ('application.decided',
                      'meeting.cancelled') then
    return true;
  end if;
  if v_event_type = 'reservation.acquired'
     and v_app.status <> 'payment_pending' then
    return false;
  end if;
  if v_event_type = 'meeting.confirmed'
     and v_app.status not in ('confirmed', 'completed') then
    return false;
  end if;
  return (reel_private.application_is_active(v_app.status)
          or v_app.status in ('confirmed', 'completed'))
    and not exists (select 1 from reel_private.team t
      where t.id in (v_app.applicant_team_id, v_app.target_team_id)
        and t.state <> 'active')
    and not exists (
      select 1
      from unnest(reel_private.application_parties(v_app)) x
      join unnest(reel_private.application_parties(v_app)) y
        on x < y
      where reel_private.formation_pair_blocked(x, y));
end $$;

create or replace function reel_private.inbox_notify_question()
returns trigger language plpgsql volatile set search_path = '' as $$
declare v_destination uuid;
begin
  select coalesce(m.application_id, m.reunion_proposal_id) into v_destination
  from reel_private.meeting m where m.id = new.meeting_id;
  perform reel_private.formation_notify(
    new.recipient_id, 'question.received', new.id, 1,
    'question', v_destination);
  return new;
end $$;

create or replace function reel_private.inbox_notify_answer()
returns trigger language plpgsql volatile set search_path = '' as $$
declare v_asker uuid;
declare v_destination uuid;
begin
  select q.asker_id, coalesce(m.application_id, m.reunion_proposal_id)
    into v_asker, v_destination
  from reel_private.meeting_question q
  join reel_private.meeting m on m.id = q.meeting_id
  where q.id = new.question_id;
  perform reel_private.formation_notify(
    v_asker, 'answer.received', new.question_id, 1,
    'question', v_destination);
  return new;
end $$;

create or replace function reel_private.inbox_notify_venue()
returns trigger language plpgsql volatile set search_path = '' as $$
declare v_destination uuid;
declare v_recipient uuid;
declare v_event text;
begin
  if tg_op = 'INSERT' and new.status = 'pending_consent' then
    v_event := 'venue.change_requested';
  elsif tg_op = 'UPDATE' and old.status = 'pending_consent'
        and new.status = 'active' then
    v_event := 'venue.changed';
  else
    return new;
  end if;
  select coalesce(m.application_id, m.reunion_proposal_id) into v_destination
  from reel_private.meeting m where m.id = new.meeting_id;
  for v_recipient in
    select mp.account_id from reel_private.meeting_participant mp
    where mp.meeting_id = new.meeting_id
      and mp.account_id <> new.proposed_by
    order by mp.account_id
  loop
    perform reel_private.formation_notify(
      v_recipient, v_event, new.id, new.version,
      'venue', v_destination);
  end loop;
  return new;
end $$;

create or replace function reel_private.inbox_notify_interest()
returns trigger language plpgsql volatile set search_path = '' as $$
declare v_destination uuid;
begin
  select coalesce(m.application_id, m.reunion_proposal_id) into v_destination
  from reel_private.meeting m where m.id = new.meeting_id;
  perform reel_private.formation_notify(
    new.recipient_id, 'interest.received', new.id, 1,
    'interest', v_destination);
  return new;
end $$;

create or replace function reel_private.inbox_notify_after()
returns trigger language plpgsql volatile set search_path = '' as $$
declare v_destination uuid;
begin
  select coalesce(m.application_id, m.reunion_proposal_id) into v_destination
  from reel_private.meeting m where m.id = new.meeting_id;
  if tg_op = 'INSERT' then
    perform reel_private.formation_notify(
      new.recipient_id, 'after.requested', new.id, 1,
      'after', v_destination);
  elsif old.status = 'requested'
        and new.status in ('accepted', 'declined', 'expired') then
    perform reel_private.formation_notify(
      new.requester_id, 'after.decided', new.id, 2,
      'after', v_destination);
  end if;
  return new;
end $$;


-- Bring existing reunion navigation targets forward without changing event identity.
update reel_private.local_inbox i set destination_id = m.reunion_proposal_id
from reel_private.meeting m
where i.destination_kind in ('question','venue','interest','after')
  and i.destination_id = m.id and m.reunion_proposal_id is not null;
