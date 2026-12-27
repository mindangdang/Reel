-- Sprint 3 receipt-replay reauthorization, group/reunion +
-- media/answer (forward-only, .001~.030 unmodified).
-- Migration order: .026 (main, payment/worker hardening) ->
-- .027 (relationship query) -> .028 (group/reunion) -> .029
-- (media/inbox) -> .030 (relationship receipt replay) ->
-- .031 here. This file only redefines .028/.029 mutations.
--
-- Defect (same class as .030): the .028 group/reunion and
-- .029 media/answer mutations returned the stored idempotency
-- receipt before re-checking current authorization. A mutation
-- that succeeded, followed by an account restriction, leaving
-- the Group, or a pair block, followed by a same-key retry
-- returned the past success DTO (group members/myVote,
-- proposal consent state, media reservation, answer body)
-- even though a new key in that state is rejected.
--
-- Fix, mirroring .030: current authorization
-- (meeting_require_sender, still-a-member / proposer /
-- question-recipient role, pair-blocked) is checked BEFORE
-- receipt_lookup, with exactly the error a new key gets in
-- that state. Time-window and settled-state checks (retention
-- deadline, retained status, proposal status, meeting
-- confirmed/ended, question deleted, answer already exists)
-- stay after the lookup, so a retry that is still authorized
-- returns the stored receipt with no duplicate side effects,
-- and the receipt row is never deleted: lifting a restriction
-- or unblocking restores replay of the original outcome.
-- Lock order is unchanged in kind (group_lock / reunion_lock /
-- meeting_lock first, then the question row where the original
-- already took it, receipt advisory lock inside
-- receipt_lookup); idempotency scope and canonical payloads
-- are unchanged.
--
-- Deliberately unchanged (audited): group_leave is a safety
-- exit with no sender gate whose receipt is the dissolved
-- Group DTO a new key also returns, and it must stay
-- available while blocked or restricted; reunion_withdraw
-- likewise gains no sender gate (only its proposer check
-- moves before the lookup). answer_media_access / attest /
-- resolve store no receipt and re-authorize on every call
-- (answer_media_party_ok). group_worker_run is service-role
-- only and stores no client receipt.

create or replace function public.group_retention_vote(
  p_group_id uuid, p_meeting_id uuid, p_decision text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_group reel_private.meeting_group%rowtype;
declare v_existing reel_private.group_retention_vote%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_group_id is null or p_meeting_id is null
     or p_idempotency_key is null
     or p_decision is null
     or p_decision not in ('retain', 'decline') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_group := reel_private.group_lock(v_actor, p_group_id);
  -- .031: current authorization before receipt_lookup.
  perform reel_private.meeting_require_sender(v_actor);
  if exists (select 1 from reel_private.meeting_group_member
             where group_id = p_group_id
               and account_id = v_actor
               and left_at is not null) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_canonical := jsonb_build_array(
    'group_retention_vote', p_meeting_id, p_decision)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'group_retention_vote', p_group_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  select * into v_existing
    from reel_private.group_retention_vote
    where group_id = p_group_id and meeting_id = p_meeting_id
      and account_id = v_actor;
  if found then
    if v_existing.decision <> p_decision then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
    v_replay := jsonb_build_object('data',
      reel_private.group_dto(v_group, v_actor));
    perform reel_private.receipt_store(
      v_actor, 'group_retention_vote', p_group_id,
      p_idempotency_key, v_canonical, v_replay);
    return v_replay;
  end if;
  if v_group.status <> 'retention_voting'
     or v_group.retention_meeting_id <> p_meeting_id
     or clock_timestamp() > v_group.retention_deadline then
    raise sqlstate 'PT409'
      using message = 'GROUP_RETENTION_CLOSED';
  end if;
  insert into reel_private.group_retention_vote(
      group_id, meeting_id, account_id, decision, deadline)
    values (p_group_id, p_meeting_id, v_actor, p_decision,
            v_group.retention_deadline);
  update reel_private.meeting_group
    set revision = revision + 1, updated_at = clock_timestamp()
    where id = p_group_id
    returning * into v_group;
  perform reel_private.group_notify(
    v_group, 'group.retention_vote', 'group', v_group.id);
  if p_decision = 'decline' then
    v_group := reel_private.group_dissolve(
      v_group, 'retention_declined');
  else
    v_group := reel_private.group_refresh(p_group_id);
  end if;
  v_replay := jsonb_build_object('data',
    reel_private.group_dto(v_group, v_actor));
  perform reel_private.receipt_store(
    v_actor, 'group_retention_vote', p_group_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create or replace function public.reunion_propose(
  p_group_id uuid, p_starts_at timestamptz,
  p_ends_at timestamptz, p_region_code text,
  p_anywhere boolean, p_activity_codes text[],
  p_waiver_requested boolean, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_group reel_private.meeting_group%rowtype;
declare v_codes text[];
declare v_region text;
declare v_digest text;
declare v_deadline timestamptz;
declare v_proposal reel_private.reunion_proposal%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_now timestamptz := clock_timestamp();
begin
  if p_group_id is null or p_idempotency_key is null
     or p_starts_at is null or p_ends_at is null
     or p_anywhere is null or p_waiver_requested is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_codes := reel_private.plan_activity_canonical(
    p_activity_codes);
  v_region := reel_private.team_condition_region_canonical(
    p_region_code, p_anywhere);
  perform reel_private.plan_interval_assert(
    p_starts_at, p_ends_at);
  v_actor := reel_private.formation_actor_account();
  v_group := reel_private.group_lock(v_actor, p_group_id);
  v_digest := reel_private.reunion_terms_digest(
    p_group_id, p_starts_at, p_ends_at, v_region, p_anywhere,
    v_codes, p_waiver_requested);
  -- .031: current authorization before receipt_lookup. The
  -- retained-status eligibility check stays after the lookup
  -- (settled state), with the same error as before.
  perform reel_private.meeting_require_sender(v_actor);
  if exists (select 1 from reel_private.meeting_group_member
       where group_id = p_group_id and account_id = v_actor
         and left_at is not null) then
    raise sqlstate 'PT409' using message = 'REUNION_NOT_ELIGIBLE';
  end if;
  v_canonical := jsonb_build_array(
    'reunion_propose', v_digest)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'reunion_propose', p_group_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  perform reel_private.plan_activity_assert_catalog(v_codes);
  if v_group.status <> 'retained' then
    raise sqlstate 'PT409' using message = 'REUNION_NOT_ELIGIBLE';
  end if;
  -- F1 consent deadline; a proposal that cannot be consented
  -- to with the 15-minute acquisition lead intact is invalid.
  v_deadline := least(v_now + interval '24 hours',
                      p_starts_at - interval '15 minutes');
  if v_deadline <= v_now then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  begin
    insert into reel_private.reunion_proposal(
        group_id, proposer_id, starts_at, ends_at,
        region_code, anywhere, activity_codes,
        waiver_requested, status, consent_deadline,
        terms_digest)
      values (
        p_group_id, v_actor, p_starts_at, p_ends_at,
        v_region, p_anywhere, v_codes, p_waiver_requested,
        'proposed', v_deadline, v_digest)
      returning * into v_proposal;
  exception when unique_violation then
    raise sqlstate 'PT409' using message = 'REUNION_NOT_ELIGIBLE';
  end;
  insert into reel_private.reunion_consent(
      proposal_id, account_id, decision,
      consent_meeting, consent_waiver)
    values (v_proposal.id, v_actor, 'consent', true,
            p_waiver_requested);
  perform reel_private.group_notify(
    v_group, 'reunion.proposed', 'reunion', v_proposal.id,
    v_proposal.revision);
  v_replay := jsonb_build_object('data',
    reel_private.reunion_dto(v_proposal, v_actor));
  perform reel_private.receipt_store(
    v_actor, 'reunion_propose', p_group_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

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
  perform reel_private.meeting_require_sender(v_actor);
  if exists (select 1 from reel_private.meeting_group_member
             where group_id = v_group.id
               and account_id = v_actor
               and left_at is not null) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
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

create or replace function public.reunion_withdraw(
  p_proposal_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_locked record;
declare v_group reel_private.meeting_group%rowtype;
declare v_proposal reel_private.reunion_proposal%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_proposal_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select * into v_locked
    from reel_private.reunion_lock(v_actor, p_proposal_id);
  v_group := v_locked.o_group;
  v_proposal := v_locked.o_proposal;
  -- .031: proposer authorization before receipt_lookup. This
  -- is a retraction/safety exit: deliberately no sender gate,
  -- so a restricted proposer can still withdraw and replay.
  if v_proposal.proposer_id <> v_actor then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_canonical := jsonb_build_array('reunion_withdraw')::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'reunion_withdraw', p_proposal_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_proposal.status not in (
       'proposed', 'consenting', 'consent_complete',
       'payment_pending') then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_proposal := reel_private.reunion_terminate(
    v_group, v_proposal, 'withdrawn', 'confirmation_blocked');
  v_replay := jsonb_build_object('data',
    reel_private.reunion_dto(v_proposal, v_actor));
  perform reel_private.receipt_store(
    v_actor, 'reunion_withdraw', p_proposal_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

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
  perform reel_private.meeting_require_sender(v_actor);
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
  perform reel_private.meeting_require_sender(v_actor);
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

-- Grants unchanged from .028/.029; restated so this slice's
-- posture is explicit (create or replace keeps ACLs).
revoke execute on function
  public.group_retention_vote(uuid, uuid, text, uuid),
  public.reunion_propose(uuid, timestamptz, timestamptz, text,
                         boolean, text[], boolean, uuid),
  public.reunion_consent_decide(uuid, text, boolean, text, uuid),
  public.reunion_withdraw(uuid, uuid),
  public.answer_media_reserve(uuid, uuid, uuid),
  public.meeting_answer_send(uuid, uuid, text, text, text, uuid)
  from public, anon, service_role;
grant execute on function
  public.group_retention_vote(uuid, uuid, text, uuid),
  public.reunion_propose(uuid, timestamptz, timestamptz, text,
                         boolean, text[], boolean, uuid),
  public.reunion_consent_decide(uuid, text, boolean, text, uuid),
  public.reunion_withdraw(uuid, uuid),
  public.answer_media_reserve(uuid, uuid, uuid),
  public.meeting_answer_send(uuid, uuid, text, text, text, uuid)
  to authenticated;
