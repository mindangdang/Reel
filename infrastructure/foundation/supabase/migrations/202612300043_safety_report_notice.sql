-- S4-B3 (.043): reporter result notice in the inbox.
--
-- The decision writer (.042) emits only a fixed outbox event
-- (safety.report.decided, aggregate = report id) to the reporter.
-- This migration adds the 'report' destination kind, projects that
-- event into local_inbox, and wires its relation branch. The notice
-- carries the result only: no target identity, restriction state or
-- decision reason is exposed, and safety_blocks_reports already
-- shows the reporter the same state and nothing more.
--
-- The projection is recorded even for a restricted reporter, but
-- the formation inbox list keeps its existing eligibility and epoch
-- gates, so a notice decided during restriction may never list
-- there; the reporter confirms the result on the safety surface,
-- which stays available under the restricted contract. A revoked
-- guard (deletion) gets no projection. sprint1_inbox_relation below is the .035 body
-- verbatim plus the 'report' branch at the top; every other kind
-- keeps its existing authorization rule unchanged.

alter table reel_private.local_inbox
  drop constraint local_inbox_destination_kind_check,
  add constraint local_inbox_destination_kind_check
    check (destination_kind in (
      'invitation', 'invitation_batch', 'team',
      'plan', 'application', 'consent', 'reservation', 'meeting',
      'question', 'venue', 'interest', 'after',
      'payment', 'settlement', 'group', 'reunion', 'report'));

create or replace function reel_private.inbox_project(
  p_event uuid, p_recipient uuid, p_kind text, p_destination uuid
) returns boolean language plpgsql volatile set search_path = '' as $$
declare ep bigint;
begin
  if p_kind is null or p_kind not in (
      'invitation','invitation_batch','team',
      'plan','application','consent','reservation','meeting',
      'question','venue','interest','after',
      'payment','settlement','group','reunion','report')
     or p_destination is null then return false; end if;
  select epoch into ep from reel_private.account_guard
    where principal_id = p_recipient and not access_revoked for share;
  if not found then return false; end if;
  -- Report result notices reach a restricted reporter; every other
  -- kind keeps the existing profileAllowed gate.
  if p_kind <> 'report' and not coalesce(
      reel_private.account_capability(p_recipient)->>'profileAllowed'
        = 'true', false) then return false; end if;
  if not exists (select 1 from reel_private.outbox
      where id = p_event and recipient = p_recipient
        and recipient_epoch = ep
        and event_type not in (
          'formation.delivery.sms','formation.delivery.link_share'))
  then return false; end if;
  insert into reel_private.local_inbox(
      event_id, recipient, recipient_epoch, destination_kind, destination_id)
    values (p_event, p_recipient, ep, p_kind, p_destination)
    on conflict do nothing;
  return exists (select 1 from reel_private.local_inbox
    where event_id = p_event and recipient = p_recipient
      and recipient_epoch = ep and destination_kind = p_kind
      and destination_id = p_destination and revoked_at is null);
end $$;

create function reel_private.safety_report_notice_project()
returns trigger language plpgsql volatile set search_path = '' as $$
begin
  perform reel_private.inbox_project(
    new.id, new.recipient, 'report', new.aggregate_id);
  return new;
end $$;

create trigger safety_report_notice
  after insert on reel_private.outbox
  for each row when (new.event_type = 'safety.report.decided')
  execute function reel_private.safety_report_notice_project();

-- Backfill decisions emitted between .042 and .043 (or before this
-- projection existed). Current-epoch, non-revoked recipients only;
-- the relation branch below still gates listing.
insert into reel_private.local_inbox(
    event_id, recipient, recipient_epoch,
    destination_kind, destination_id)
select o.id, o.recipient, g.epoch, 'report', o.aggregate_id
from reel_private.outbox o
join reel_private.account_guard g
  on g.principal_id = o.recipient and not g.access_revoked
  and g.epoch = o.recipient_epoch
where o.event_type = 'safety.report.decided'
on conflict do nothing;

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
  if p_kind = 'report' then
    -- Reporter result notice (S4-B3): result only. The reporter of a
    -- closed report sees the fixed event; no target, restriction or
    -- decision reason is reachable through this destination, and a
    -- block between the parties does not hide the terminal result.
    return exists (
      select 1 from reel_private.outbox o
      join reel_private.safety_report r on r.id = o.aggregate_id
      where o.id = p_event and o.recipient = p_actor
        and o.event_type = 'safety.report.decided'
        and o.aggregate_id = p_destination
        and r.reporter = p_actor
        and r.state in ('resolved', 'rejected'));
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

-- formation_inbox_relation is the .029 body verbatim except that
-- 'report' joins the sprint1 delegation list.
create or replace function reel_private.formation_inbox_relation(
  p_actor uuid, p_kind text, p_destination uuid, p_event uuid
) returns boolean language plpgsql stable set search_path = '' as $$
declare v_i reel_private.invitation%rowtype;
declare v_batch_state text;
declare v_event_type text;
declare v_aggregate uuid;
declare v_a reel_private.invite_acceptance%rowtype;
declare v_t reel_private.team%rowtype;
begin
  if p_actor is null or p_kind is null or p_destination is null then
    return false;
  end if;
  if p_kind = 'invitation' then
    select * into v_i from reel_private.invitation where id = p_destination;
    if not found or v_i.target_account is distinct from p_actor
       or v_i.state <> 'open' or v_i.expires_at <= clock_timestamp() then
      return false;
    end if;
    select state into v_batch_state from reel_private.invite_batch
    where id = v_i.batch_id;
    return v_batch_state = 'open'
      and reel_private.formation_allowed(v_i.inviter)
      and not reel_private.formation_pair_blocked(v_i.inviter, p_actor);
  end if;
  select o.event_type, o.aggregate_id into v_event_type, v_aggregate
  from reel_private.outbox o
  where o.id = p_event and o.recipient = p_actor;
  if not found then return false; end if;
  if p_kind = 'invitation_batch' then
    select * into v_a from reel_private.invite_acceptance
    where id = v_aggregate and batch_id = p_destination;
    if not found
       or (p_actor is distinct from v_a.inviter
           and p_actor is distinct from v_a.accepter) then
      return false;
    end if;
    if v_event_type in (
        'formation.invitation.accepted',
        'formation.invitation.selected')
       and reel_private.formation_pair_blocked(v_a.inviter, v_a.accepter) then
      return false;
    end if;
    if v_event_type = 'formation.invitation.selected'
       and not exists (
         select 1 from reel_private.team t
         where t.id = v_a.selected_team_id and t.state = 'active') then
      return false;
    end if;
    return true;
  elsif p_kind = 'team' then
    select * into v_t from reel_private.team where id = p_destination;
    if not found
       or (p_actor is distinct from v_t.inviter
           and p_actor is distinct from v_t.accepter) then
      return false;
    end if;
    if v_event_type = 'formation.team.disbanded' then
      return true;
    end if;
    return v_t.state = 'active'
      and not reel_private.formation_pair_blocked(v_t.inviter, v_t.accepter);
  end if;
  if p_kind in ('plan','application','consent','reservation',
                'meeting','question','venue','interest','after',
                'payment','settlement','group','reunion','report') then
    return reel_private.sprint1_inbox_relation(
      p_actor, p_kind, p_destination, p_event);
  end if;
  return false;
end $$;


revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
