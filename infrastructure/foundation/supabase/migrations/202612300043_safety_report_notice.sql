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
-- OD-S4-06: a restricted recipient keeps inbox projection and
-- listing for existing-appointment, finance and report notices
-- (see the capability-alignment section at the end of this file);
-- new-formation kinds (invitation/team/plan/interest/after/group)
-- are not projected while restricted. A revoked guard (deletion)
-- gets no projection. sprint1_inbox_relation below is the .035 body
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
  -- OD-S4-06: report notices reach a restricted reporter, and
  -- existing-appointment/finance notices keep projecting while
  -- restricted so the confirmed Meeting, payment, refund and
  -- settlement surfaces stay reachable from the inbox. New-
  -- formation kinds keep the profileAllowed gate, so restriction
  -- still stops new matching notices. Relation revalidation at
  -- list/mark-read time remains authoritative for every kind.
  if p_kind <> 'report' and not coalesce(
      reel_private.account_capability(p_recipient)->>'profileAllowed'
        = 'true', false)
     and not (
       p_kind in ('application', 'consent', 'reservation', 'meeting',
                  'question', 'venue', 'payment', 'settlement',
                  'reunion')
       and exists (select 1 from reel_private.user_account u
                   where u.id = p_recipient
                     and u.account_state = 'restricted'
                     and u.registration_complete))
  then return false; end if;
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

-- ---------------------------------------------------------------------
-- OD-S4-06 capability alignment (S4-B3 P1): restriction blocks new
-- matching formation but preserves fulfillment of an already
-- confirmed appointment and its finance/safety exits.
--
-- Root cause of the mismatch: the pre-existing restricted contract
-- reused two formation-era gates on confirmed-Meeting surfaces.
-- meeting_require_sender (.025) rejects every non-normal account on
-- question/answer/chat/venue/checkin/attendance/payment-cancel, and
-- formation_require_formation rejects restricted accounts on the
-- inbox list/mark-read, even though a Meeting row only exists after
-- confirmation. inbox_project additionally dropped every non-report
-- notice for a restricted recipient, and the guard-epoch advance on
-- restrict/lift/expire (.042) hid previously projected notices.
--
-- The redefinitions below are the current bodies verbatim with only
-- the actor gate swapped to existing_appointment_require_actor
-- (normal or restricted, registration complete, guard not revoked;
-- underage/deletion_pending keep their existing denial). New
-- formation stays closed: discovery, plan create/update/publish/
-- approve, application_create, consent acceptance, payment intent
-- creation (general and reunion), reunion propose/consent
-- acceptance, interest/after, friendship chat/contact consent,
-- group retention vote and team/invite formation keep their
-- existing normal-only gates, so no new appointment can be formed
-- or confirmed while restricted (INV-PP-12 preserved).
-- ---------------------------------------------------------------------

create function reel_private.existing_appointment_require_actor(
  p_account uuid
) returns void language plpgsql volatile set search_path = '' as $$
declare v_capability jsonb := reel_private.account_capability(p_account);
declare v_revoked boolean;
begin
  select g.access_revoked into v_revoked
  from reel_private.account_guard g where g.principal_id = p_account;
  if not found or v_capability is null or v_revoked then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_capability->>'accountState' not in ('normal', 'restricted') then
    raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
  end if;
  if v_capability->>'registrationComplete' <> 'true' then
    raise sqlstate 'PT403' using message = 'REGISTRATION_INCOMPLETE';
  end if;
end $$;

-- account_capability: 202612250017_sprint1_foundation_adapter.sql body plus additive OD-S4-06 fields.
create or replace function reel_private.account_capability(p_account uuid)
returns jsonb language plpgsql stable set search_path = '' as $$
declare
  v_eligibility jsonb := reel_private.discovery_eligibility(p_account);
  v_result jsonb;
begin
  select jsonb_build_object(
    'accountId', a.id,
    'authTier', case when a.registration_complete then 'user' else 'authenticated' end,
    'registrationComplete', a.registration_complete,
    'passStatus', a.pass_status,
    'faceStatus', a.face_status,
    'accountState', a.account_state,
    'profileAllowed', a.account_state = 'normal' and not g.access_revoked,
    'formationAllowed', a.registration_complete and a.account_state = 'normal' and not g.access_revoked,
    'existingAppointmentAllowed', a.registration_complete
      and a.account_state in ('normal', 'restricted')
      and not g.access_revoked,
    'inboxAllowed', a.registration_complete
      and a.account_state in ('normal', 'restricted')
      and not g.access_revoked,
    'matchingEligible', a.registration_complete and a.pass_status = 'verified'
      and a.face_status = 'verified' and reel_private.candidate_photo_on(a.id)
      and reel_private.has_valid_real_profile_photo(a.id) and reel_private.required_consents_current(a.id) and a.account_state = 'normal' and not g.access_revoked,
    'discoveryEligible', (v_eligibility->>'eligible')::boolean,
    'discoveryMissingItems', v_eligibility->'reasons',
    'missingItems', to_jsonb(array_remove(array[
      case when not a.registration_complete then 'REGISTRATION_INCOMPLETE' end,
      case when a.pass_status <> 'verified' then 'PASS_REQUIRED' end,
      case when a.face_status <> 'verified' then 'FACE_VERIFICATION_REQUIRED' end,
      case when not reel_private.candidate_photo_on(a.id) then 'CANDIDATE_PHOTO_DISCLOSURE_REQUIRED' end,
      case when a.registration_complete and not reel_private.has_valid_real_profile_photo(a.id) then 'PHOTO_REQUIRED' end,
      case when a.registration_complete and not reel_private.required_consents_current(a.id) then 'CONSENT_REQUIRED' end,
      case when a.account_state <> 'normal' or g.access_revoked then 'ACCOUNT_RESTRICTED' end
    ], null))
  ) into v_result
  from reel_private.user_account a
    join reel_private.account_guard g on g.principal_id = a.id
    where a.id = p_account;
  return v_result;
end $$;

-- plan_lock_team_existing: 202612250018_sprint1_plan.sql plan_lock_team with the OD-S4-06 gate;
-- used only for plan read, never create/publish/pause/close
-- (pause/close cascade into unconfirmed applications, so they
-- keep the formation gate pending a separate decision).
create or replace function reel_private.plan_lock_team_existing(
  p_actor uuid, p_team uuid
) returns reel_private.team language plpgsql volatile
set search_path = '' as $$
declare v_t reel_private.team%rowtype;
begin
  select * into v_t from reel_private.team where id = p_team;
  if not found
     or (p_actor is distinct from v_t.inviter
         and p_actor is distinct from v_t.accepter) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  perform reel_private.formation_advisory_inviter(v_t.inviter);
  perform reel_private.formation_lock_guards(
    array[v_t.inviter, v_t.accepter], true);
  perform reel_private.existing_appointment_require_actor(p_actor);
  select * into v_t from reel_private.team where id = p_team for update;
  if v_t.state <> 'active'
     or reel_private.formation_pair_blocked(v_t.inviter, v_t.accepter) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  return v_t;
end $$;

-- meeting_question_send: 202612260026_sprint2_payment_worker_hardening.sql body, actor gate only.
create or replace function public.meeting_question_send(
  p_application_id uuid, p_recipient_slot text, p_body text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_recipient uuid;
declare v_quota reel_private.meeting_question_quota%rowtype;
declare v_question reel_private.meeting_question%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_idempotency_key is null
     or not reel_private.meeting_body_valid(p_body) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  if reel_private.meeting_contact_blocked(p_body) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  perform reel_private.existing_appointment_require_actor(v_actor);
  v_recipient := reel_private.meeting_opponent_slot_account(
    v_meeting, v_actor, p_recipient_slot);
  if reel_private.formation_pair_blocked(v_actor, v_recipient) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_canonical := jsonb_build_array('meeting_question_send',
    p_recipient_slot,
    encode(extensions.digest(convert_to(
      p_body || p_idempotency_key::text, 'UTF8'), 'sha256'),
      'hex'))::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_question_send', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_meeting.status <> 'confirmed'
     or clock_timestamp() >= v_meeting.ends_at then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  select * into v_quota
  from reel_private.meeting_question_quota
  where meeting_id = v_meeting.id and asker_id = v_actor
  for update;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_quota.used_count >= 3 then
    raise sqlstate 'PT409'
      using message = 'QUESTION_QUOTA_EXCEEDED';
  end if;
  update reel_private.meeting_question_quota
    set used_count = used_count + 1
  where meeting_id = v_meeting.id and asker_id = v_actor;
  insert into reel_private.meeting_question(
      meeting_id, asker_id, recipient_id, body, status,
      idempotency_key)
    values (v_meeting.id, v_actor, v_recipient, p_body,
            'sent', p_idempotency_key)
    returning * into v_question;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'question', reel_private.meeting_question_dto(
      v_question, v_actor, v_meeting),
    'quotaUsed', v_quota.used_count + 1, 'quotaLimit', 3));
  perform reel_private.receipt_store(
    v_actor, 'meeting_question_send', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- meeting_answer_send: 202612270031_receipt_replay_reauthorization_group_media.sql body, actor gate only.
create or replace function public.meeting_answer_send(
  p_application_id uuid, p_question_id uuid,
  p_answer_kind text, p_body text, p_media_ref text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_question reel_private.meeting_question%rowtype;
declare v_media reel_private.answer_media%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_question_id is null
     or p_idempotency_key is null
     or p_answer_kind is null
     or p_answer_kind not in ('text', 'daily_share')
     or (p_answer_kind = 'text'
         and not reel_private.meeting_body_valid(p_body))
     or (p_body is not null
         and not reel_private.meeting_body_valid(p_body))
     or (p_answer_kind = 'daily_share'
         and (p_media_ref is null
              or p_media_ref !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'))
     or (p_answer_kind = 'text' and p_media_ref is not null) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  if p_body is not null
     and reel_private.meeting_contact_blocked(p_body) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  -- .031: current authorization before receipt_lookup.
  perform reel_private.existing_appointment_require_actor(v_actor);
  select * into v_question from reel_private.meeting_question
    where id = p_question_id and meeting_id = v_meeting.id
    for update;
  -- Existence hiding: only the recipient can answer, and a
  -- third party cannot distinguish missing from not-theirs.
  if not found or v_question.recipient_id <> v_actor then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if reel_private.formation_pair_blocked(
       v_question.asker_id, v_actor) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_canonical := jsonb_build_array('meeting_answer_send',
    p_question_id, p_answer_kind,
    case when p_body is null then null
      else encode(extensions.digest(convert_to(
        p_body || p_idempotency_key::text, 'UTF8'), 'sha256'),
        'hex') end,
    p_media_ref)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_answer_send', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_meeting.status <> 'confirmed'
     or clock_timestamp() >= v_meeting.ends_at
     or v_question.status = 'deleted' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if exists (select 1 from reel_private.meeting_answer
      where question_id = v_question.id) then
    raise sqlstate 'PT409'
      using message = 'ANSWER_ALREADY_EXISTS';
  end if;
  if p_answer_kind = 'daily_share' then
    select * into v_media from reel_private.answer_media
      where id = p_media_ref::uuid
        and question_id = v_question.id
        and owner_id = v_actor
        and state = 'uploaded'
      for update;
    if not found then
      raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
    end if;
  end if;
  insert into reel_private.meeting_answer(
      question_id, answerer_id, answer_kind, body, media_ref,
      status, idempotency_key)
    values (v_question.id, v_actor, p_answer_kind, p_body,
            p_media_ref, 'sent', p_idempotency_key);
  if p_answer_kind = 'daily_share' then
    update reel_private.answer_media
      set state = 'committed', committed_at = clock_timestamp()
      where id = v_media.id;
  end if;
  update reel_private.meeting_question
    set status = 'answered'
  where id = v_question.id and status = 'sent'
  returning * into v_question;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'question', reel_private.meeting_question_dto(
      v_question, v_actor, v_meeting)));
  perform reel_private.receipt_store(
    v_actor, 'meeting_answer_send', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- meeting_chat_send: 202612260026_sprint2_payment_worker_hardening.sql body, actor gate only.
create or replace function public.meeting_chat_send(
  p_application_id uuid, p_body text, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_message reel_private.meeting_chat_message%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_now timestamptz;
begin
  if p_application_id is null or p_idempotency_key is null
     or not reel_private.meeting_body_valid(p_body) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  if reel_private.meeting_contact_blocked(p_body) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  perform reel_private.existing_appointment_require_actor(v_actor);
  if reel_private.meeting_any_pair_blocked(v_meeting.id) then
    raise sqlstate 'PT409' using message = 'CHAT_NOT_OPEN';
  end if;
  v_canonical := jsonb_build_array('meeting_chat_send',
    encode(extensions.digest(convert_to(
      p_body || p_idempotency_key::text, 'UTF8'), 'sha256'),
      'hex'))::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_chat_send', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  v_now := clock_timestamp();
  if v_meeting.status = 'cancelled'
     or v_now < v_meeting.chat_opens_at
     or v_now >= v_meeting.chat_closes_at then
    raise sqlstate 'PT409' using message = 'CHAT_NOT_OPEN';
  end if;
  insert into reel_private.meeting_chat_message(
      meeting_id, sender_id, body, status, idempotency_key)
    values (v_meeting.id, v_actor, p_body, 'sent',
            p_idempotency_key)
    returning * into v_message;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'message', jsonb_build_object(
      'messageId', v_message.id, 'senderRef', 'me',
      'body', v_message.body, 'status', v_message.status,
      'createdAt', v_message.created_at)));
  perform reel_private.receipt_store(
    v_actor, 'meeting_chat_send', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- meeting_venue_set: 202612260026_sprint2_payment_worker_hardening.sql body, actor gate only.
create or replace function public.meeting_venue_set(
  p_application_id uuid, p_label text,
  p_latitude double precision, p_longitude double precision,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_active reel_private.meeting_venue%rowtype;
declare v_version integer;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_idempotency_key is null
     or p_label is null
     or char_length(p_label) not between 1 and 200
     or p_latitude is null or p_latitude not between -90 and 90
     or p_longitude is null
     or p_longitude not between -180 and 180 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  perform reel_private.existing_appointment_require_actor(v_actor);
  if reel_private.meeting_any_pair_blocked(v_meeting.id) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_canonical := jsonb_build_array('meeting_venue_set',
    p_label, p_latitude, p_longitude)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_venue_set', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_meeting.status <> 'confirmed'
     or clock_timestamp() >= v_meeting.starts_at then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  select coalesce(max(version), 0) + 1 into v_version
  from reel_private.meeting_venue
  where meeting_id = v_meeting.id;
  select * into v_active from reel_private.meeting_venue
    where meeting_id = v_meeting.id and status = 'active'
    for update;
  if not found then
    insert into reel_private.meeting_venue(
        meeting_id, version, label, latitude, longitude,
        proposed_by, status, activated_at)
      values (v_meeting.id, v_version, p_label, p_latitude,
              p_longitude, v_actor, 'active',
              clock_timestamp());
  else
    if exists (select 1 from reel_private.meeting_venue
        where meeting_id = v_meeting.id
          and status = 'pending_consent') then
      raise sqlstate 'PT409'
        using message = 'VENUE_CHANGE_CONSENT_REQUIRED';
    end if;
    insert into reel_private.meeting_venue(
        meeting_id, version, label, latitude, longitude,
        proposed_by, status)
      values (v_meeting.id, v_version, p_label, p_latitude,
              p_longitude, v_actor, 'pending_consent');
  end if;
  update reel_private.meeting set
    revision = revision + 1, updated_at = clock_timestamp()
  where id = v_meeting.id returning * into v_meeting;
  v_replay := jsonb_build_object('data',
    reel_private.meeting_dto(v_meeting, v_actor));
  perform reel_private.receipt_store(
    v_actor, 'meeting_venue_set', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- meeting_venue_decide: 202612260026_sprint2_payment_worker_hardening.sql body, actor gate only.
create or replace function public.meeting_venue_decide(
  p_application_id uuid, p_venue_id uuid, p_decision text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_venue reel_private.meeting_venue%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_venue_id is null
     or p_idempotency_key is null
     or p_decision is null
     or p_decision not in ('consent', 'reject') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  perform reel_private.existing_appointment_require_actor(v_actor);
  if reel_private.meeting_any_pair_blocked(v_meeting.id) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_canonical := jsonb_build_array('meeting_venue_decide',
    p_venue_id, p_decision)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_venue_decide', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  select * into v_venue from reel_private.meeting_venue
    where id = p_venue_id and meeting_id = v_meeting.id
    for update;
  if not found or v_venue.status <> 'pending_consent'
     or v_meeting.status <> 'confirmed'
     or clock_timestamp() >= v_meeting.starts_at then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  insert into reel_private.meeting_venue_consent(
      venue_id, account_id, decision)
    values (v_venue.id, v_actor, p_decision)
    on conflict (venue_id, account_id) do update
      set decision = excluded.decision,
          decided_at = clock_timestamp();
  if p_decision = 'reject' then
    update reel_private.meeting_venue
      set status = 'rejected' where id = v_venue.id;
  elsif (select count(*) from reel_private.meeting_venue_consent c
          where c.venue_id = v_venue.id
            and c.decision = 'consent') >= 4 then
    update reel_private.meeting_venue
      set status = 'superseded'
    where meeting_id = v_meeting.id and status = 'active';
    update reel_private.meeting_venue
      set status = 'active', activated_at = clock_timestamp()
    where id = v_venue.id;
  end if;
  update reel_private.meeting set
    revision = revision + 1, updated_at = clock_timestamp()
  where id = v_meeting.id returning * into v_meeting;
  v_replay := jsonb_build_object('data',
    reel_private.meeting_dto(v_meeting, v_actor));
  perform reel_private.receipt_store(
    v_actor, 'meeting_venue_decide', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- meeting_checkin: 202612260026_sprint2_payment_worker_hardening.sql body, actor gate only.
create or replace function public.meeting_checkin(
  p_application_id uuid,
  p_latitude double precision, p_longitude double precision,
  p_accuracy_m integer, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_venue reel_private.meeting_venue%rowtype;
declare v_now timestamptz;
declare v_result text;
declare v_bucket text;
declare v_distance double precision;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_idempotency_key is null
     or p_latitude is null or p_latitude not between -90 and 90
     or p_longitude is null
     or p_longitude not between -180 and 180
     or p_accuracy_m is null
     or p_accuracy_m not between 0 and 100000 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  perform reel_private.existing_appointment_require_actor(v_actor);
  v_now := clock_timestamp();
  -- Coordinates never enter the receipt canonical either.
  v_canonical := jsonb_build_array('meeting_checkin')::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_checkin', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_meeting.status = 'cancelled' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if v_now < v_meeting.starts_at - interval '30 minutes'
     or v_now > v_meeting.starts_at + interval '30 minutes' then
    raise sqlstate 'PT409'
      using message = 'CHECKIN_WINDOW_CLOSED';
  end if;
  select * into v_venue from reel_private.meeting_venue
    where meeting_id = v_meeting.id and status = 'active';
  if not found or p_accuracy_m > 100 then
    v_result := 'inconclusive';
    v_bucket := 'unknown';
  else
    -- Haversine distance in metres; coordinates discarded
    -- after this computation.
    v_distance := 6371000 * 2 * asin(sqrt(
      power(sin(radians(p_latitude - v_venue.latitude) / 2), 2)
      + cos(radians(v_venue.latitude))
        * cos(radians(p_latitude))
        * power(sin(radians(
            p_longitude - v_venue.longitude) / 2), 2)));
    if v_distance <= 200 then
      v_result := 'within_radius';
      v_bucket := 'within_200m';
    else
      v_result := 'outside_radius';
      v_bucket := 'over_200m';
    end if;
  end if;
  insert into reel_private.attendance_evidence(
      meeting_id, account_id, kind, reporter_id, result,
      accuracy_m, distance_bucket, idempotency_key)
    values (v_meeting.id, v_actor, 'gps_checkin', v_actor,
            v_result, p_accuracy_m, v_bucket,
            p_idempotency_key)
    on conflict (reporter_id, idempotency_key) do nothing;
  perform reel_private.attendance_adjudicate(v_meeting, v_actor);
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'checkinResult', v_result,
    'distanceBucket', v_bucket,
    'attendance', reel_private.attendance_dto(
      v_meeting, v_actor)));
  perform reel_private.receipt_store(
    v_actor, 'meeting_checkin', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- meeting_attendance_confirm: 202612260026_sprint2_payment_worker_hardening.sql body, actor gate only.
create or replace function public.meeting_attendance_confirm(
  p_application_id uuid, p_target_slot text, p_result text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_target uuid;
declare v_now timestamptz;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_idempotency_key is null
     or p_result is null
     or p_result not in ('attended', 'absent') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  perform reel_private.existing_appointment_require_actor(v_actor);
  v_now := clock_timestamp();
  v_target := reel_private.meeting_opponent_slot_account(
    v_meeting, v_actor, p_target_slot);
  v_canonical := jsonb_build_array(
    'meeting_attendance_confirm', p_target_slot, p_result)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_attendance_confirm', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_meeting.status = 'cancelled'
     or v_now < v_meeting.starts_at - interval '30 minutes'
     or v_now > v_meeting.ends_at + interval '48 hours' then
    raise sqlstate 'PT409'
      using message = 'CHECKIN_WINDOW_CLOSED';
  end if;
  insert into reel_private.attendance_evidence(
      meeting_id, account_id, kind, reporter_id, result,
      idempotency_key)
    values (v_meeting.id, v_target,
            'counterpart_confirmation', v_actor, p_result,
            p_idempotency_key)
    on conflict (reporter_id, idempotency_key) do nothing;
  perform reel_private.attendance_adjudicate(v_meeting, v_target);
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'attendance', reel_private.attendance_dto(
      v_meeting, v_actor)));
  perform reel_private.receipt_store(
    v_actor, 'meeting_attendance_confirm', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- answer_media_reserve: 202612270031_receipt_replay_reauthorization_group_media.sql body, actor gate only.
create or replace function public.answer_media_reserve(
  p_application_id uuid, p_question_id uuid,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_question reel_private.meeting_question%rowtype;
declare v_media reel_private.answer_media%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_question_id is null
     or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  -- .031: current authorization before receipt_lookup.
  perform reel_private.existing_appointment_require_actor(v_actor);
  select * into v_question from reel_private.meeting_question
    where id = p_question_id and meeting_id = v_meeting.id
    for update;
  if not found or v_question.recipient_id <> v_actor then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if reel_private.formation_pair_blocked(
       v_question.asker_id, v_actor) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_canonical := jsonb_build_array('answer_media_reserve',
    p_question_id)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'answer_media_reserve', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_meeting.status <> 'confirmed'
     or clock_timestamp() >= v_meeting.ends_at
     or v_question.status = 'deleted'
     or exists (select 1 from reel_private.meeting_answer
                where question_id = v_question.id) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  update reel_private.answer_media
    set state = 'revoked', revoked_at = clock_timestamp()
    where question_id = v_question.id and owner_id = v_actor
      and state in ('pending', 'uploaded');
  insert into reel_private.answer_media(
      question_id, owner_id, idempotency_key)
    values (v_question.id, v_actor, p_idempotency_key)
    returning * into v_media;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'mediaId', v_media.id,
    'mediaRef', v_media.id::text,
    'questionId', v_question.id,
    'state', v_media.state));
  perform reel_private.receipt_store(
    v_actor, 'answer_media_reserve', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- answer_media_access: 202612270029_sprint3_media_inbox.sql body, actor gate only.
create or replace function public.answer_media_access(
  p_application_id uuid, p_question_id uuid, p_media_id uuid,
  p_action text
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_media reel_private.answer_media%rowtype;
begin
  if p_application_id is null or p_question_id is null
     or p_media_id is null
     or p_action is null or p_action not in ('upload', 'read') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  select * into v_media from reel_private.answer_media
    where id = p_media_id and question_id = p_question_id
    for share;
  if not found
     or not exists (select 1 from reel_private.meeting_question q
                    where q.id = p_question_id
                      and q.meeting_id = v_meeting.id)
     or not reel_private.answer_media_party_ok(v_actor, v_media) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if p_action = 'upload' then
    perform reel_private.existing_appointment_require_actor(v_actor);
    -- 'uploaded' is allowed so an upload retry after a lost
    -- response re-verifies the immutable bytes and re-attests
    -- idempotently instead of stranding the reservation.
    if v_media.owner_id <> v_actor
       or v_media.state not in ('pending', 'uploaded') then
      raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
    end if;
  else
    if v_media.state = 'pending'
       or (v_media.state = 'uploaded'
           and v_media.owner_id <> v_actor) then
      raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
    end if;
  end if;
  return jsonb_build_object('data', jsonb_build_object(
    'mediaId', v_media.id,
    'questionId', v_media.question_id,
    'issueToken', reel_private.discovery_cursor_sign(
      jsonb_build_object(
        'v', '1',
        'kind', 'answer-media-issue',
        'mediaId', v_media.id,
        'actor', v_actor,
        'action', p_action,
        'exp', extract(epoch from
          clock_timestamp() + interval '60 seconds')::bigint))));
end $$;

-- payment_cancel: 202612260026_sprint2_payment_worker_hardening.sql body, actor gate only.
create or replace function public.payment_cancel(
  p_application_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_app reel_private.application%rowtype;
declare v_reservation reel_private.application_reservation%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_outcome text;
declare v_meeting reel_private.meeting%rowtype;
declare v_now timestamptz;
begin
  if p_application_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_app := reel_private.application_lock(v_actor, p_application_id);
  v_now := clock_timestamp();
  perform reel_private.existing_appointment_require_actor(v_actor);
  v_canonical := jsonb_build_object(
    'action', 'payment_cancel',
    'applicationId', p_application_id)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'payment_cancel', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then
    return v_replay;
  end if;
  if v_app.status = 'payment_pending' then
    v_app := reel_private.application_terminate(
      v_app, 'withdrawn', true);
    v_outcome := 'cancelled_full_refund';
  elsif v_app.status = 'confirmed' then
    select * into v_reservation
      from reel_private.application_reservation
      where application_id = v_app.id and status = 'confirmed'
      for update;
    if not found then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
    if v_now >= v_reservation.starts_at then
      -- After the start instant there is no cancellation;
      -- attendance adjudication governs (decision 3/4).
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
    if reel_private.payment_in_full_refund_window(
         v_reservation, v_now) then
      -- Create refunds while obligations are still 'paid',
      -- then release: disposition sees refund_pending rows and
      -- leaves them, so the confirmed-release hold never fires.
      perform reel_private.payment_create_refund(
        o, 'meeting_cancelled_full_refund')
      from reel_private.payment_obligation o
      where o.application_reservation_id = v_reservation.id
        and o.status = 'paid'
      order by o.account_id;
      perform reel_private.application_reservation_release(
        v_app.id, 'cancelled');
      update reel_private.application set
        status = 'cancelled', decided_at = v_now,
        revision = revision + 1, updated_at = v_now
      where id = v_app.id
      returning * into v_app;
      v_meeting := reel_private.meeting_ensure(
        v_app, v_reservation);
      update reel_private.meeting set
        status = 'cancelled', cancelled_at = v_now,
        cancelled_by = v_actor, revision = revision + 1,
        updated_at = v_now
      where id = v_meeting.id and status = 'confirmed';
      perform reel_private.application_notify(
        v_app, 'meeting.cancelled',
        reel_private.application_parties(v_app), 'meeting');
      v_outcome := 'cancelled_full_refund';
    else
      -- Decision 2 (2026-12-26): one person's cancellation
      -- cancels the whole Meeting. Only the cancelling
      -- person's obligation is held as the fault candidate;
      -- every other paid obligation refunds in full. The
      -- settlement case records the pre-decided equal-split
      -- victim distribution (decision 7) and a 7-day review
      -- deadline (decision 4); no payout line is created.
      v_meeting := reel_private.meeting_ensure(
        v_app, v_reservation);
      update reel_private.meeting set
        status = 'cancelled', cancelled_at = v_now,
        cancelled_by = v_actor,
        cancellation_fault_account_id = v_actor,
        revision = revision + 1, updated_at = v_now
      where id = v_meeting.id and status = 'confirmed';
      perform reel_private.payment_create_refund(
        o, 'cancellation_refund')
      from reel_private.payment_obligation o
      where o.application_reservation_id = v_reservation.id
        and o.status = 'paid' and o.account_id <> v_actor
      order by o.account_id;
      update reel_private.payment_obligation set
        status = 'held',
        held_reason = 'cancellation_fault_review',
        revision = revision + 1, updated_at = v_now
      where application_reservation_id = v_reservation.id
        and account_id = v_actor and status = 'paid';
      insert into reel_private.settlement_case(
          application_id, application_reservation_id, status,
          reason_code, fault_account_id, review_deadline_at,
          victim_distribution, victim_team_id)
        values (
          v_app.id, v_reservation.id, 'held_external_review',
          'personal_cancellation', v_actor,
          v_now + interval '7 days',
          'equal_split_victim_team', (
            select team_id from reel_private.meeting_participant
            where meeting_id = v_meeting.id and account_id <> v_actor
              and team_id <> reel_private.application_viewer_team(v_app, v_actor)
            limit 1))
        on conflict (application_reservation_id) do update set
          fault_account_id = excluded.fault_account_id,
          review_deadline_at = excluded.review_deadline_at,
          victim_distribution = excluded.victim_distribution,
          victim_team_id = excluded.victim_team_id,
          updated_at = v_now;
      perform reel_private.record_settlement_refunds(id)
        from reel_private.settlement_case
        where application_reservation_id = v_reservation.id;
      perform reel_private.application_reservation_release(
        v_app.id, 'cancelled');
      update reel_private.application set
        status = 'cancelled', decided_at = v_now,
        revision = revision + 1, updated_at = v_now
      where id = v_app.id
      returning * into v_app;
      perform reel_private.application_notify(
        v_app, 'meeting.cancelled',
        reel_private.application_parties(v_app), 'meeting');
      v_outcome := 'cancelled_fault_held';
    end if;
  else
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'applicationId', v_app.id,
    'applicationStatus', v_app.status,
    'outcome', v_outcome,
    'payment', reel_private.payment_dto(v_app, v_actor)));
  perform reel_private.receipt_store(
    v_actor, 'payment_cancel', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- reunion_payment_cancel: 202612280034_reunion_payment_closure.sql body, actor gate only.
create or replace function public.reunion_payment_cancel(p_proposal_id uuid, p_idempotency_key uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_actor uuid;
declare v_locked record;
declare v_group reel_private.meeting_group%rowtype;
declare v_proposal reel_private.reunion_proposal%rowtype;
declare v_reservation reel_private.application_reservation%rowtype;
declare v_meeting reel_private.meeting%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_now timestamptz;
declare v_hold boolean;
declare v_outcome text := 'cancelled_full_refund';
begin
  if p_proposal_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select * into v_locked from reel_private.reunion_lock(v_actor, p_proposal_id);
  v_group := v_locked.o_group;
  v_proposal := v_locked.o_proposal;
  perform reel_private.existing_appointment_require_actor(v_actor);
  v_canonical := jsonb_build_array('reunion_payment_cancel', p_proposal_id)::text;
  v_replay := reel_private.receipt_lookup(v_actor, 'reunion_payment_cancel',
    p_proposal_id, p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_proposal.status = 'payment_pending' then
    v_proposal := reel_private.reunion_terminate(v_group, v_proposal, 'withdrawn', 'cancelled');
  elsif v_proposal.status = 'confirmed' then
    select * into strict v_reservation from reel_private.application_reservation
      where id = v_proposal.reservation_id for update;
    select * into strict v_meeting from reel_private.meeting
      where id = v_proposal.meeting_id for update;
    v_now := clock_timestamp();
    if v_now >= v_meeting.starts_at or v_meeting.status <> 'confirmed'
       or v_reservation.status <> 'confirmed' then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
    v_hold := not v_proposal.waiver_requested
      and not reel_private.payment_in_full_refund_window(v_reservation, v_now);
    update reel_private.meeting set status = 'cancelled', cancelled_at = v_now,
      cancelled_by = v_actor, cancellation_fault_account_id = case when v_hold then v_actor end,
      revision = revision + 1, updated_at = v_now where id = v_meeting.id;
    perform reel_private.payment_create_refund(o,
      case when v_hold then 'cancellation_refund' else 'meeting_cancelled_full_refund' end)
    from reel_private.payment_obligation o
    where o.application_reservation_id = v_reservation.id and o.status = 'paid'
      and (not v_hold or o.account_id <> v_actor)
    order by o.account_id;
    if v_hold then
      v_outcome := 'cancelled_held_for_review';
      update reel_private.payment_obligation set status = 'held',
        held_reason = 'cancellation_fault_review', revision = revision + 1, updated_at = v_now
      where application_reservation_id = v_reservation.id and account_id = v_actor
        and status = 'paid';
      insert into reel_private.settlement_case(
        reunion_proposal_id, application_reservation_id, status, reason_code,
        fault_account_id, review_deadline_at, victim_distribution, victim_team_id)
      select p_proposal_id, v_reservation.id, 'held_external_review', 'personal_cancellation',
        v_actor, v_now + interval '7 days', 'equal_split_victim_team', opponent.team_id
      from reel_private.meeting_participant mine
      join reel_private.meeting_participant opponent
        on opponent.meeting_id = mine.meeting_id and opponent.team_id <> mine.team_id
      where mine.meeting_id = v_meeting.id and mine.account_id = v_actor limit 1;
      perform reel_private.record_settlement_refunds(id) from reel_private.settlement_case
        where application_reservation_id = v_reservation.id;
    end if;
    update reel_private.participant_reservation set status = 'released',
      released_at = v_now, release_reason = 'cancelled', updated_at = v_now
    where application_reservation_id = v_reservation.id and status = 'confirmed';
    update reel_private.application_reservation set status = 'released',
      released_at = v_now, release_reason = 'cancelled', updated_at = v_now, revision = revision + 1
    where id = v_reservation.id;
    v_proposal := reel_private.reunion_terminate(v_group, v_proposal, 'cancelled', null);
    perform reel_private.group_dissolve(v_group, 'meeting_cancelled');
  else
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'proposalId', p_proposal_id, 'status', v_proposal.status, 'outcome', v_outcome,
    'payment', reel_private.reunion_payment_dto(v_proposal, v_actor)));
  perform reel_private.receipt_store(v_actor, 'reunion_payment_cancel',
    p_proposal_id, p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- formation_inbox_list: 202612280037_reunion_history_and_recovery.sql body, actor gate only. Relation revalidation
-- (formation_inbox_relation) is unchanged and stays authoritative.
create or replace function public.formation_inbox_list(
  p_limit integer default 100
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_epoch bigint;
declare v_limit integer := least(greatest(coalesce(p_limit, 100), 1), 100);
declare v_events jsonb;
begin
  v_actor := reel_private.formation_actor_account();
  perform reel_private.formation_lock_guards(array[v_actor], false);
  perform reel_private.existing_appointment_require_actor(v_actor);
  select epoch into v_epoch from reel_private.account_guard
  where principal_id = v_actor;
  select coalesce(jsonb_agg(jsonb_build_object(
      'eventId', i.event_id,
      'eventType', o.event_type,
      'destinationKind', case
        when i.destination_kind in ('payment', 'settlement') and exists (
          select 1 from reel_private.payment_obligation ob
          join reel_private.application_reservation r on r.id = ob.application_reservation_id
          where ob.account_id = v_actor and ob.reunion_proposal_id = i.destination_id
            and r.reunion_proposal_id = ob.reunion_proposal_id
        ) then 'reunion'
        when i.destination_kind in ('question', 'venue') and exists (
          select 1 from reel_private.meeting m
          join reel_private.meeting_participant mp on mp.meeting_id = m.id
          where m.reunion_proposal_id = i.destination_id and mp.account_id = v_actor
        ) then 'reunion'
        else i.destination_kind
      end,
      'destinationId', i.destination_id,
      'createdAt', i.created_at,
      'readAt', i.read_at)
    order by i.created_at desc, i.event_id), '[]'::jsonb)
  into v_events
  from (
    select i.*
    from reel_private.local_inbox i
    where i.recipient = v_actor and i.recipient_epoch = v_epoch
      and i.revoked_at is null
      and reel_private.formation_inbox_relation(
        v_actor, i.destination_kind, i.destination_id, i.event_id)
    order by i.created_at desc, i.event_id
    limit v_limit
  ) i
  join reel_private.outbox o on o.id = i.event_id;
  return jsonb_build_object('data', jsonb_build_object('events', v_events));
end $$;

-- formation_inbox_mark_read: 202612220013_formation_safety.sql body, actor gate only. Relation revalidation
-- (formation_inbox_relation) is unchanged and stays authoritative.
create or replace function public.formation_inbox_mark_read(p_event_id uuid)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_epoch bigint;
declare v_kind text;
declare v_destination uuid;
begin
  if p_event_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  perform reel_private.formation_lock_guards(array[v_actor], true);
  perform reel_private.existing_appointment_require_actor(v_actor);
  select epoch into v_epoch from reel_private.account_guard
  where principal_id = v_actor;
  select destination_kind, destination_id into v_kind, v_destination
  from reel_private.local_inbox
  where event_id = p_event_id and recipient = v_actor
    and recipient_epoch = v_epoch and revoked_at is null
  for update;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if not reel_private.formation_inbox_relation(
      v_actor, v_kind, v_destination, p_event_id) then
    update reel_private.local_inbox
    set revoked_at = clock_timestamp() where event_id = p_event_id;
    return reel_private.formation_error_envelope('RESOURCE_NOT_FOUND', 404);
  end if;
  update reel_private.local_inbox
  set read_at = coalesce(read_at, clock_timestamp())
  where event_id = p_event_id;
  return jsonb_build_object('data', jsonb_build_object('read', true));
end $$;

-- plan_get: 202612250018_sprint1_plan.sql body, existing-appointment team lock only.
create or replace function public.plan_get(p_plan_id uuid)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_team uuid;
declare v_t reel_private.team%rowtype;
declare v_dto jsonb;
begin
  if p_plan_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_team := reel_private.plan_team_of(v_actor, p_plan_id);
  v_t := reel_private.plan_lock_team_existing(v_actor, v_team);
  v_dto := reel_private.plan_dto(p_plan_id, v_actor);
  if v_dto is null then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  return jsonb_build_object('data', v_dto);
end $$;

-- plan_list_mine: 202612250018_sprint1_plan.sql body, existing-appointment team lock only.
create or replace function public.plan_list_mine(p_team_id uuid)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_t reel_private.team%rowtype;
declare v_plans jsonb;
begin
  if p_team_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_t := reel_private.plan_lock_team_existing(v_actor, p_team_id);
  select coalesce(jsonb_agg(
      reel_private.plan_dto(p.id, v_actor)
      order by p.created_at desc, p.id desc), '[]'::jsonb)
  into v_plans
  from reel_private.plan p where p.team_id = p_team_id;
  return jsonb_build_object('data',
    jsonb_build_object('plans', v_plans));
end $$;

-- answer_media_party_ok: 202612270029_sprint3_media_inbox.sql body, restricted party admitted.
create or replace function reel_private.answer_media_party_ok(
  p_actor uuid, p_media reel_private.answer_media
) returns boolean language plpgsql stable set search_path = '' as $$
declare v_q reel_private.meeting_question%rowtype;
declare v_meeting_status text;
begin
  if p_actor is null or p_media.id is null
     or p_media.state = 'revoked' then
    return false;
  end if;
  select * into v_q from reel_private.meeting_question
    where id = p_media.question_id;
  if not found or v_q.status = 'deleted'
     or p_actor not in (v_q.asker_id, v_q.recipient_id)
     or p_media.owner_id <> v_q.recipient_id then
    return false;
  end if;
  select status into v_meeting_status from reel_private.meeting
    where id = v_q.meeting_id;
  if v_meeting_status is null or v_meeting_status = 'cancelled'
     or reel_private.formation_pair_blocked(
          v_q.asker_id, v_q.recipient_id) then
    return false;
  end if;
  if exists (
    select 1 from reel_private.user_account u
    join reel_private.account_guard g on g.principal_id = u.id
    where u.id in (v_q.asker_id, v_q.recipient_id)
      and (u.account_state not in ('normal', 'restricted')
           or g.access_revoked)
  ) then
    return false;
  end if;
  if p_media.state = 'committed' and not exists (
    select 1 from reel_private.meeting_answer a
    where a.question_id = v_q.id and a.status = 'sent'
      and a.answer_kind = 'daily_share'
      and a.media_ref = p_media.id::text
      and a.answerer_id = p_media.owner_id
  ) then
    return false;
  end if;
  return true;
end $$;

-- application_withdraw: 202612260022_sprint1_hardening.sql body plus confirmed-state guard.
create or replace function public.application_withdraw(
  p_application_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_app reel_private.application%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_state text;
declare v_dto jsonb;
begin
  if p_application_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_app := reel_private.application_lock(v_actor, p_application_id);
  v_canonical := normalize(
    jsonb_build_array(p_application_id)::text, NFC);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'application_withdraw', p_application_id,
    p_idempotency_key, v_canonical);
  select account_state into v_state from reel_private.user_account
    where id = v_actor;
  if v_state = 'deletion_pending' then
    raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
  end if;
  if v_replay is not null then
    v_dto := reel_private.application_dto(p_application_id, v_actor);
    if v_dto is null then
      raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
    end if;
    return jsonb_build_object('data', v_dto);
  end if;
  if reel_private.application_viewer_team(v_app, v_actor)
       is distinct from v_app.applicant_team_id then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  if v_app.status = 'withdrawn' then
    perform reel_private.receipt_store(
      v_actor, 'application_withdraw', p_application_id,
      p_idempotency_key, v_canonical,
      jsonb_build_object('applicationId', v_app.id));
    return jsonb_build_object('data',
      reel_private.application_dto(v_app.id, v_actor));
  end if;
  -- OD-S4-06: a confirmed appointment is cancelled only through
  -- payment_cancel (refund/settlement path), never by terminating
  -- the application row alone.
  if reel_private.application_is_terminal(v_app.status)
     or v_app.status in ('payment_pending', 'confirmed') then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_app := reel_private.application_expire_if_due(v_app, true);
  if not reel_private.application_is_terminal(v_app.status) then
    v_app := reel_private.application_terminate(
      v_app, 'withdrawn', true);
  end if;
  perform reel_private.receipt_store(
    v_actor, 'application_withdraw', p_application_id,
    p_idempotency_key, v_canonical,
    jsonb_build_object('applicationId', v_app.id));
  perform reel_private.formation_operation_record(
    'application_withdraw', v_app.id, p_idempotency_key);
  return jsonb_build_object('data',
    reel_private.application_dto(v_app.id, v_actor));
end $$;

-- application_consent_decide_impl: 202612260022_sprint1_hardening.sql body plus confirmed guard.
create or replace function reel_private.application_consent_decide_impl(
  p_actor uuid, p_application_id uuid, p_decision text,
  p_terms_digest text, p_idempotency_key uuid,
  p_canonical text, p_my_team uuid
) returns jsonb language plpgsql volatile set search_path = '' as $$
declare v_app reel_private.application%rowtype;
declare v_valid uuid[];
declare v_state text;
begin
  select * into v_app from reel_private.application
    where id = p_application_id for update;
  select account_state into v_state from reel_private.user_account
    where id = p_actor;
  if v_state = 'deletion_pending' then
    raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
  end if;
  -- OD-S4-06: decline/withdraw must not terminate a confirmed
  -- appointment outside the payment_cancel refund path. Consent
  -- receipt replay is handled by the wrapper before this impl.
  if reel_private.application_is_terminal(v_app.status)
     or v_app.status = 'confirmed' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if reel_private.application_consent_due(v_app) then
    v_app := reel_private.application_expire_if_due(v_app, true);
    perform reel_private.receipt_store(
      p_actor, 'application_consent_decide', p_application_id,
      p_idempotency_key, p_canonical,
      jsonb_build_object('applicationId', v_app.id));
    perform reel_private.formation_operation_record(
      'application_consent_decide', v_app.id, p_idempotency_key);
    return jsonb_build_object('data',
      reel_private.application_dto(v_app.id, p_actor));
  end if;
  if v_app.status = 'payment_pending' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if exists (select 1 from reel_private.team t
      where t.id in (v_app.applicant_team_id, v_app.target_team_id)
        and t.state <> 'active')
     or exists (
       select 1
       from unnest(reel_private.application_parties(v_app)) x
       join unnest(reel_private.application_parties(v_app)) y
         on x < y
       where reel_private.formation_pair_blocked(x, y)) then
    v_app := reel_private.application_terminate(
      v_app, 'invalidated', true);
    perform reel_private.receipt_store(
      p_actor, 'application_consent_decide', p_application_id,
      p_idempotency_key, p_canonical,
      jsonb_build_object('applicationId', v_app.id));
    perform reel_private.formation_operation_record(
      'application_consent_decide', v_app.id, p_idempotency_key);
    return jsonb_build_object('data',
      reel_private.application_dto(v_app.id, p_actor));
  end if;
  if p_decision = 'consent' then
    if v_state <> 'normal' then
      raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
    end if;
    if p_terms_digest is distinct from v_app.terms_digest then
      raise sqlstate 'PT409' using message = 'TERMS_CHANGED';
    end if;
    if not reel_private.application_consent_eligible(v_app) then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
    insert into reel_private.application_consent(
        application_id, account_id, team_id, decision, terms_digest,
        consent_generation)
      values (v_app.id, p_actor, p_my_team, 'consent',
        p_terms_digest, v_app.consent_generation)
      on conflict (application_id, account_id, consent_generation)
      do nothing;
    v_valid := reel_private.application_valid_consents(v_app);
    if v_app.status = 'consent_complete' then
      null;
    elsif cardinality(v_valid) >= 4 then
      update reel_private.application set
        status = 'consent_complete',
        consent_complete_at = clock_timestamp(),
        updated_at = clock_timestamp()
      where id = v_app.id
      returning * into v_app;
      perform reel_private.application_notify(
        v_app, 'application.consent_complete',
        reel_private.application_parties(v_app), 'consent');
      perform reel_private.application_consent_completed(v_app.id);
      select * into v_app from reel_private.application
        where id = v_app.id;
    elsif v_app.status = 'applied' then
      update reel_private.application set
        status = 'consenting',
        updated_at = clock_timestamp()
      where id = v_app.id
      returning * into v_app;
    end if;
  else
    insert into reel_private.application_consent(
        application_id, account_id, team_id, decision, terms_digest,
        consent_generation)
      values (v_app.id, p_actor, p_my_team, p_decision,
        v_app.terms_digest, v_app.consent_generation)
      on conflict (application_id, account_id, consent_generation)
      do update set decision = excluded.decision,
        terms_digest = excluded.terms_digest,
        decided_at = clock_timestamp();
    v_app := reel_private.application_terminate(
      v_app,
      case when p_decision = 'decline'
        then 'declined' else 'withdrawn' end,
      true);
  end if;
  perform reel_private.receipt_store(
    p_actor, 'application_consent_decide', p_application_id,
    p_idempotency_key, p_canonical,
    jsonb_build_object('applicationId', v_app.id));
  perform reel_private.formation_operation_record(
    'application_consent_decide', v_app.id, p_idempotency_key);
  return jsonb_build_object('data',
    reel_private.application_dto(v_app.id, p_actor));
end $$;

-- reunion_consent_decide: 202612280032_group_safety_closure.sql body, decline exit gate only.
create or replace function public.reunion_consent_decide(
  p_proposal_id uuid, p_decision text,
  p_consent_waiver boolean, p_terms_digest text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_locked record;
declare v_group reel_private.meeting_group%rowtype;
declare v_proposal reel_private.reunion_proposal%rowtype;
declare v_existing reel_private.reunion_consent%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_now timestamptz := clock_timestamp();
begin
  if p_proposal_id is null or p_idempotency_key is null
     or p_decision is null
     or p_decision not in ('consent', 'decline')
     or p_consent_waiver is null
     or p_terms_digest is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select * into v_locked
    from reel_private.reunion_lock(v_actor, p_proposal_id);
  v_group := v_locked.o_group;
  v_proposal := v_locked.o_proposal;
  -- .031: current authorization before receipt_lookup.
  -- OD-S4-06: declining is a safety exit open to a restricted
  -- member; consent acceptance confirms a new reunion and stays
  -- normal-only.
  if p_decision = 'consent' then
    perform reel_private.meeting_require_sender(v_actor);
  else
    perform reel_private.existing_appointment_require_actor(v_actor);
  end if;
  if exists (select 1 from reel_private.meeting_group_member
             where group_id = v_group.id
               and account_id = v_actor
               and left_at is not null) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_group.dissolved_reason in ('blocked', 'member_left') then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_canonical := jsonb_build_array(
    'reunion_consent_decide', p_decision, p_consent_waiver,
    p_terms_digest)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'reunion_consent_decide', p_proposal_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if p_terms_digest <> v_proposal.terms_digest then
    raise sqlstate 'PT409' using message = 'TERMS_CHANGED';
  end if;
  select * into v_existing from reel_private.reunion_consent
    where proposal_id = p_proposal_id and account_id = v_actor;
  if found then
    if v_existing.decision <> p_decision
       or v_existing.consent_waiver <> p_consent_waiver then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
    v_replay := jsonb_build_object('data',
      reel_private.reunion_dto(v_proposal, v_actor));
    perform reel_private.receipt_store(
      v_actor, 'reunion_consent_decide', p_proposal_id,
      p_idempotency_key, v_canonical, v_replay);
    return v_replay;
  end if;
  if v_proposal.status not in ('proposed', 'consenting')
     or v_now > v_proposal.consent_deadline
     or v_group.status <> 'retained' then
    raise sqlstate 'PT409' using message = 'REUNION_NOT_ELIGIBLE';
  end if;
  if not v_proposal.waiver_requested and p_consent_waiver then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  if p_decision = 'decline' then
    insert into reel_private.reunion_consent(
        proposal_id, account_id, decision)
      values (p_proposal_id, v_actor, 'decline');
    v_proposal := reel_private.reunion_terminate(
      v_group, v_proposal, 'declined', null);
  elsif v_proposal.waiver_requested and not p_consent_waiver then
    -- F6 / p0-b/07 3.2: meeting consent without waiver
    -- consent never converts to a paid reunion; the proposal
    -- ends and a new proposal is required.
    insert into reel_private.reunion_consent(
        proposal_id, account_id, decision,
        consent_meeting, consent_waiver)
      values (p_proposal_id, v_actor, 'consent', true, false);
    v_proposal := reel_private.reunion_terminate(
      v_group, v_proposal, 'declined', null);
  else
    insert into reel_private.reunion_consent(
        proposal_id, account_id, decision,
        consent_meeting, consent_waiver)
      values (p_proposal_id, v_actor, 'consent', true,
              p_consent_waiver);
    if (select count(*) from reel_private.reunion_consent
        where proposal_id = p_proposal_id
          and decision = 'consent'
          and consent_meeting
          and (not v_proposal.waiver_requested
               or consent_waiver)) >= 4 then
      update reel_private.reunion_proposal
        set status = 'consent_complete',
            consent_completed_at = v_now,
            revision = revision + 1, updated_at = v_now
        where id = p_proposal_id
        returning * into v_proposal;
      perform reel_private.group_notify(
        v_group, 'reunion.consent_complete', 'reunion',
        v_proposal.id, v_proposal.revision);
      v_proposal := reel_private.reunion_try_acquire(
        v_group, v_proposal);
    else
      update reel_private.reunion_proposal
        set status = 'consenting',
            revision = revision + 1, updated_at = v_now
        where id = p_proposal_id
        returning * into v_proposal;
      perform reel_private.group_notify(
        v_group, 'reunion.consent', 'reunion', v_proposal.id,
        v_proposal.revision);
    end if;
  end if;
  v_replay := jsonb_build_object('data',
    reel_private.reunion_dto(v_proposal, v_actor));
  perform reel_private.receipt_store(
    v_actor, 'reunion_consent_decide', p_proposal_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create function reel_private.existing_appointment_allowed(
  p_account uuid
) returns boolean language sql stable set search_path = '' as $$
  select coalesce(
    (reel_private.account_capability(p_account)
       ->>'existingAppointmentAllowed')::boolean, false);
$$;

-- application_photo_access: 202612250020_sprint1_application_consent.sql
-- body, OD-S4-06 only: a confirmed Meeting keeps opponent-photo
-- access (disclosure consent still governs), and a restricted
-- actor or photo owner no longer revokes it. Underage/
-- deletion-pending/revoked parties stay PT404.
create or replace function public.application_photo_access(
  p_application_id uuid, p_photo_id uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_app reel_private.application%rowtype;
declare v_my_team uuid;
declare v_opp_team_row reel_private.team%rowtype;
declare v_photo reel_private.media_asset%rowtype;
declare v_rate jsonb;
begin
  if p_application_id is null or p_photo_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_app := reel_private.application_lock(v_actor, p_application_id);
  v_my_team := reel_private.application_viewer_team(v_app, v_actor);
  select * into v_opp_team_row from reel_private.team
    where id = case when v_my_team = v_app.applicant_team_id
      then v_app.target_team_id else v_app.applicant_team_id end;
  select * into v_photo from reel_private.media_asset
    where id = p_photo_id;
  if not found
     or v_photo.account_id not in
       (v_opp_team_row.inviter, v_opp_team_row.accepter)
     or not (reel_private.application_is_active(v_app.status)
             or v_app.status = 'confirmed')
     or reel_private.application_consent_due(v_app)
     or exists (select 1 from reel_private.team t
         where t.id in (v_app.applicant_team_id, v_app.target_team_id)
           and t.state <> 'active')
     or exists (
       select 1
       from unnest(reel_private.application_parties(v_app)) x
       join unnest(reel_private.application_parties(v_app)) y
         on x < y
       where reel_private.formation_pair_blocked(x, y))
     or not reel_private.candidate_photo_on(v_photo.account_id)
     or not reel_private.existing_appointment_allowed(v_photo.account_id)
     or not reel_private.existing_appointment_allowed(v_actor) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  select * into v_photo from reel_private.media_asset
    where id = p_photo_id and state = 'active'
      and reel_private.media_photo_valid(p_photo_id)
    for share;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_rate := reel_private.formation_rate_consume(
    'application_photo_actor',
    reel_private.formation_rate_subject(v_actor::text));
  if not coalesce((v_rate->>'allowed')::boolean, false) then
    raise sqlstate 'PT429' using message = 'RATE_LIMITED';
  end if;
  return jsonb_build_object('data', jsonb_build_object(
    'photoId', v_photo.id,
    'photoKind', v_photo.photo_kind,
    'issueToken', reel_private.discovery_cursor_sign(
      jsonb_build_object(
        'v', '1',
        'kind', 'application-photo-issue',
        'photoId', v_photo.id,
        'actor', v_actor,
        'exp', extract(epoch from
          clock_timestamp() + interval '60 seconds')::bigint))));
end $$;


revoke execute on function
  reel_private.existing_appointment_require_actor(uuid),
  reel_private.existing_appointment_allowed(uuid),
  reel_private.plan_lock_team_existing(uuid, uuid)
  from public, anon, authenticated, service_role;
