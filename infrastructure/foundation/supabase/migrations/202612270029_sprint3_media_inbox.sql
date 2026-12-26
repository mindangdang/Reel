-- Sprint 3 S3-E Media + Inbox (forward-only; .001~.025 and
-- .028 unmodified. Migration allocation: .026 Codex payment/
-- settlement/Worker stabilization, .027 S3-B, .028 S3-C
-- Group/Reunion backend (PR #135, this package stacks on it),
-- .029 this package. No dependency on .026/.027 contents.)
--
-- Canon: PP-C-14 (p0-b/08: reserve bound to question_id +
-- answerer + idempotency key -> upload -> finalize atomically;
-- issuance only through party re-authorizing Edge relay),
-- p0-b/05 section 3 (daily-share answer media, parties-only,
-- no feed/mission/rewards, no answerer-initiated sharing),
-- p0-b/08 section 4 (notification kinds; payloads carry
-- existence/result only, never question/chat body or PII).
--
-- Media: the existing .025 media_ref contract is kept. A
-- daily_share answer's media_ref must now be the id of an
-- answer_media row reserved by the answerer for that exact
-- question and attested after upload; arbitrary refs and other
-- accounts' media are rejected in meeting_answer_send (body
-- otherwise identical to .025). Bytes live in the private
-- 'reel-answer-media' bucket (PNG only, 5 MiB, mirroring the
-- profile-photo contract .003/.004); no client storage policy
-- exists, the answer-media Edge function relays bytes after
-- re-authorizing through public.answer_media_access, and the
-- storage object name (which embeds the owner account id)
-- reaches only the Edge via a short-lived issue token resolved
-- by the service-role-only public.answer_media_resolve, the
-- discovery-photo pattern (.019). Access is asker+answerer of
-- that specific question only, and is revoked by answer or
-- question deletion, a block between the pair, meeting
-- cancellation, or either party's account restriction /
-- access revocation (re-judged on every access call, so the
-- Edge final re-authorization stops an in-flight response).
--
-- Inbox: existing outbox + local_inbox projection is reused;
-- payloads remain (event_type, aggregate_id, revision,
-- recipient) plus destination kind/id -- opaque refs only.
-- New destination kinds group/reunion (S3-C producers already
-- emit group.retention_opened|retention_vote|retained|
-- dissolved and reunion.proposed|consent|consent_complete|
-- payment_pending|confirmed|decided; until now inbox_project
-- failed closed for them) and question/venue/interest/after/
-- payment/settlement are wired with per-kind relation checks
-- in sprint1_inbox_relation. Already-emitted group/reunion
-- outbox rows are backfilled into local_inbox below.
-- Question/answer, venue-change, interest and after notices
-- are produced by additive triggers on the .025 tables (the
-- writers hold all party guards via application_lock, so
-- formation_notify's share lock is a re-entry, exactly like
-- application_notify). Payment-needed is already produced as
-- reservation.acquired (kind 'reservation', .021/.024) and
-- meeting confirmed/cancelled as kind 'meeting' (.024/.025);
-- payment.expired / settlement.* / dispute.* have no producer
-- yet (Codex payment/settlement/Worker lane owns those
-- writers): only the inbox-side mapping + relation check is
-- wired here so a future producer projects and lists without
-- another inbox change. No push provider is activated; inbox
-- commit and push dispatch stay separate facts (p0-b/08).

-- ---------------------------------------------------------------------
-- 1. Answer media storage + reservation table.
-- ---------------------------------------------------------------------
insert into storage.buckets(id, name, public, file_size_limit,
                            allowed_mime_types)
values ('reel-answer-media', 'reel-answer-media', false,
        5242880, array['image/png'])
on conflict (id) do nothing;
-- No client storage policy, including SELECT/signing. Edge
-- mediates bytes (profile-photo precedent, .003).

-- .025 check fix: (answer_kind='daily_share')=(media_ref is
-- not null) made a daily_share answer undeletable, because
-- meeting_answer_delete nulls media_ref. Deleted tombstones
-- carry no media_ref regardless of kind.
alter table reel_private.meeting_answer
  drop constraint meeting_answer_check,
  add constraint meeting_answer_media_ref_kind_check
    check ((answer_kind = 'daily_share' and status <> 'deleted')
           = (media_ref is not null));

create table reel_private.answer_media (
  id uuid primary key default gen_random_uuid(),
  question_id uuid not null
    references reel_private.meeting_question(id),
  owner_id uuid not null
    references reel_private.user_account(id),
  state text not null default 'pending' check (state in (
    'pending', 'uploaded', 'committed', 'revoked')),
  object_name text generated always as
    (owner_id::text || '/' || id::text || '.png') stored unique,
  content_type text check (content_type is null
    or content_type = 'image/png'),
  byte_size bigint check (byte_size is null
    or byte_size between 1 and 5242880),
  attested_object_id uuid,
  attested_version text,
  idempotency_key uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  uploaded_at timestamptz,
  committed_at timestamptz,
  revoked_at timestamptz,
  unique (owner_id, idempotency_key),
  check ((state = 'pending')
         = (uploaded_at is null and committed_at is null
            and revoked_at is null)),
  check (state <> 'uploaded' or uploaded_at is not null),
  check (state <> 'committed'
         or (uploaded_at is not null
             and committed_at is not null)),
  check ((state = 'revoked') = (revoked_at is not null))
);
-- One live (not yet bound, not revoked) reservation per
-- question+answerer; a fresh reserve replaces it by revoking
-- the stale row inside answer_media_reserve.
create unique index answer_media_live_key
  on reel_private.answer_media(question_id, owner_id)
  where state in ('pending', 'uploaded');
create index answer_media_question_idx
  on reel_private.answer_media(question_id, state);
alter table reel_private.answer_media enable row level security;

-- Parties-only predicate, re-judged live on every call:
-- asker or answerer of this specific question, question and
-- answer (when committed) not deleted, meeting not cancelled,
-- no block between the pair, neither party restricted or
-- access-revoked. Existence hiding: every failure is the
-- same false, surfaced as PT404 by callers.
create function reel_private.answer_media_party_ok(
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
      and (u.account_state <> 'normal' or g.access_revoked)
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

-- Reserve: only the question recipient (the future answerer),
-- meeting confirmed and not ended, no block, sender eligible
-- (meeting_require_sender). Idempotent per key; reserving
-- again with a new key revokes the previous live reservation
-- for the same question so at most one upload is bindable.
create function public.answer_media_reserve(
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
  v_canonical := jsonb_build_array('answer_media_reserve',
    p_question_id)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'answer_media_reserve', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  perform reel_private.meeting_require_sender(v_actor);
  select * into v_question from reel_private.meeting_question
    where id = p_question_id and meeting_id = v_meeting.id
    for update;
  if not found or v_question.recipient_id <> v_actor then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_meeting.status <> 'confirmed'
     or clock_timestamp() >= v_meeting.ends_at
     or v_question.status = 'deleted'
     or reel_private.formation_pair_blocked(
          v_question.asker_id, v_actor)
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

-- Access authorization for the Edge relay. 'upload': owner
-- only, reservation still pending, full party predicate.
-- 'read': asker or answerer, media committed into a sent
-- daily_share answer (the owner may also re-read their own
-- uploaded-but-uncommitted media to preview). Returns only an
-- issue token; the object name never reaches the client.
create function public.answer_media_access(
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
    perform reel_private.meeting_require_sender(v_actor);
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

-- Edge-only attestation after byte upload (profile_photo_attest
-- precedent, .004): service_role is the sole grantee. Verifies
-- the stored object identity, size bound and PNG mimetype
-- before the reservation becomes bindable.
create function public.answer_media_attest(
  p_media_id uuid, p_object_name text, p_size bigint
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_media reel_private.answer_media%rowtype;
declare v_object storage.objects%rowtype;
begin
  if p_media_id is null or p_object_name is null
     or p_size is null or p_size not between 1 and 5242880 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  select * into v_media from reel_private.answer_media
    where id = p_media_id for update;
  if not found or v_media.object_name <> p_object_name
     or v_media.state not in ('pending', 'uploaded') then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  select * into v_object from storage.objects
    where bucket_id = 'reel-answer-media' and name = p_object_name;
  if not found
     or (v_object.metadata->>'size')::bigint is distinct from p_size
     or v_object.metadata->>'mimetype' is distinct from 'image/png' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if v_media.state = 'uploaded'
     and (v_media.attested_object_id is distinct from v_object.id
          or v_media.byte_size is distinct from p_size) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  update reel_private.answer_media
    set state = 'uploaded',
        content_type = 'image/png',
        byte_size = p_size,
        attested_object_id = v_object.id,
        attested_version = v_object.version,
        uploaded_at = coalesce(uploaded_at, clock_timestamp())
    where id = v_media.id;
  return jsonb_build_object('data', jsonb_build_object(
    'attested', true, 'mediaId', v_media.id));
end $$;

-- Edge-only issue-token resolution. Re-checks the media row
-- state and that the attested object is still the stored one;
-- party authorization itself was judged by answer_media_access
-- immediately before (and again after the byte fetch).
create function public.answer_media_resolve(p_issue_token text)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_payload jsonb;
declare v_media reel_private.answer_media%rowtype;
begin
  begin
    v_payload := reel_private.discovery_cursor_parse(p_issue_token);
  exception when sqlstate 'PT422' then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end;
  if v_payload->>'kind' is distinct from 'answer-media-issue'
     or v_payload->>'mediaId' is null
     or v_payload->>'action' not in ('upload', 'read')
     or coalesce((v_payload->>'exp')::bigint, 0)
          <= extract(epoch from clock_timestamp())::bigint then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  select * into v_media from reel_private.answer_media
    where id = (v_payload->>'mediaId')::uuid;
  if not found or v_media.state = 'revoked'
     or (v_payload->>'action' = 'upload'
         and v_media.state not in ('pending', 'uploaded'))
     or (v_payload->>'action' = 'read'
         and v_media.state = 'pending') then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_payload->>'action' = 'read' and not exists (
    select 1 from storage.objects o
    where o.id = v_media.attested_object_id
      and o.version is not distinct from v_media.attested_version
      and o.bucket_id = 'reel-answer-media'
      and o.name = v_media.object_name
      and (o.metadata->>'size')::bigint = v_media.byte_size
      and o.metadata->>'mimetype' = 'image/png'
  ) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  return jsonb_build_object('data', jsonb_build_object(
    'mediaId', v_media.id,
    'objectName', v_media.object_name,
    'contentType', 'image/png'));
end $$;

-- Answer send: .025 body, plus media ownership binding. A
-- daily_share media_ref must be the id of this answerer's
-- uploaded reservation for this exact question; binding is
-- atomic with the answer insert (PP-C-14 finalize).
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
  perform reel_private.meeting_require_sender(v_actor);
  select * into v_question from reel_private.meeting_question
    where id = p_question_id and meeting_id = v_meeting.id
    for update;
  -- Existence hiding: only the recipient can answer, and a
  -- third party cannot distinguish missing from not-theirs.
  if not found or v_question.recipient_id <> v_actor then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_meeting.status <> 'confirmed'
     or clock_timestamp() >= v_meeting.ends_at
     or v_question.status = 'deleted' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if reel_private.formation_pair_blocked(
       v_question.asker_id, v_actor) then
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

-- Revocation materialization: deleting the question or the
-- answer revokes its media row in the same transaction (the
-- live predicate above already denies reads; this makes the
-- revocation durable and auditable). Bytes are retained for
-- report evidence; no client path can reach them afterwards.
create function reel_private.answer_media_revoke_for_question()
returns trigger language plpgsql volatile set search_path = '' as $$
begin
  if new.status = 'deleted' and old.status <> 'deleted' then
    update reel_private.answer_media
      set state = 'revoked', revoked_at = clock_timestamp()
      where question_id = new.id and state <> 'revoked';
  end if;
  return new;
end $$;
create trigger meeting_question_media_revoke
  after update of status on reel_private.meeting_question
  for each row
  execute function reel_private.answer_media_revoke_for_question();

create function reel_private.answer_media_revoke_for_answer()
returns trigger language plpgsql volatile set search_path = '' as $$
begin
  if new.status = 'deleted' and old.status <> 'deleted'
     and old.media_ref is not null then
    update reel_private.answer_media
      set state = 'revoked', revoked_at = clock_timestamp()
      where id::text = old.media_ref and state <> 'revoked';
  end if;
  return new;
end $$;
create trigger meeting_answer_media_revoke
  after update of status on reel_private.meeting_answer
  for each row
  execute function reel_private.answer_media_revoke_for_answer();

-- ---------------------------------------------------------------------
-- 2. Inbox destination kinds + projection.
-- ---------------------------------------------------------------------
alter table reel_private.local_inbox
  drop constraint local_inbox_destination_kind_check,
  add constraint local_inbox_destination_kind_check
    check (destination_kind in (
      'invitation', 'invitation_batch', 'team',
      'plan', 'application', 'consent', 'reservation', 'meeting',
      'question', 'venue', 'interest', 'after',
      'payment', 'settlement', 'group', 'reunion'));

create or replace function reel_private.inbox_project(
  p_event uuid, p_recipient uuid, p_kind text, p_destination uuid
) returns boolean language plpgsql volatile set search_path = '' as $$
declare ep bigint;
begin
  if p_kind is null or p_kind not in (
      'invitation','invitation_batch','team',
      'plan','application','consent','reservation','meeting',
      'question','venue','interest','after',
      'payment','settlement','group','reunion')
     or p_destination is null then return false; end if;
  select epoch into ep from reel_private.account_guard
    where principal_id = p_recipient and not access_revoked for share;
  if not found or not coalesce(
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

-- Backfill S3-C group/reunion notices that were emitted while
-- inbox_project failed closed for those kinds. group_notify
-- used the destination as the outbox aggregate, so the
-- destination is recoverable exactly. Current-epoch,
-- non-revoked recipients only; relation checks below still
-- gate listing, so a stale notice can never surface.
insert into reel_private.local_inbox(
    event_id, recipient, recipient_epoch,
    destination_kind, destination_id)
select o.id, o.recipient, g.epoch,
  case when o.event_type like 'group.%' then 'group'
       else 'reunion' end,
  o.aggregate_id
from reel_private.outbox o
join reel_private.account_guard g
  on g.principal_id = o.recipient and not g.access_revoked
where o.event_type in (
    'group.retention_opened', 'group.retention_vote',
    'group.retained', 'group.dissolved',
    'reunion.proposed', 'reunion.consent',
    'reunion.consent_complete', 'reunion.payment_pending',
    'reunion.confirmed', 'reunion.decided')
  and coalesce(
    reel_private.account_capability(o.recipient)->>'profileAllowed'
      = 'true', false)
on conflict do nothing;

-- ---------------------------------------------------------------------
-- 3. Inbox relation checks. sprint1_inbox_relation keeps the
--    .025 branches verbatim and adds question/venue/interest/
--    after/payment/settlement/group/reunion. Terminal result
--    notices (group.dissolved, reunion.decided, after.decided)
--    stay listable for the entitled recipient even after a
--    block, mirroring application.decided/meeting.cancelled;
--    they carry the result only.
-- ---------------------------------------------------------------------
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
  -- meeting id for a reunion meeting; group/proposal id for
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
              coalesce(v_meeting.application_id, v_meeting.id)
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
              coalesce(v_meeting.application_id, v_meeting.id)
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
              coalesce(v_meeting.application_id, v_meeting.id) then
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
              coalesce(v_meeting.application_id, v_meeting.id) then
        return false;
      end if;
      return true;
    end if;

    if p_kind in ('payment', 'settlement') then
      -- Producer gap (Codex lane): mapping + relation only.
      -- Destination and aggregate are the application id.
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
      select * into v_app from reel_private.application
        where id = p_destination;
      if not found
         or reel_private.application_viewer_team(v_app, p_actor)
              is null then
        return false;
      end if;
      return true;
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
             and gm.account_id = p_actor) then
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
             and gm.account_id = p_actor) then
        return false;
      end if;
      if v_event_type = 'reunion.decided' then
        return v_proposal.status in (
          'declined', 'expired', 'withdrawn', 'invalidated',
          'payment_failed', 'confirmed');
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

-- Dispatch: .017 body with the S3-E kinds added to the
-- sprint1_inbox_relation branch.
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
                'payment','settlement','group','reunion') then
    return reel_private.sprint1_inbox_relation(
      p_actor, p_kind, p_destination, p_event);
  end if;
  return false;
end $$;

-- ---------------------------------------------------------------------
-- 4. Notice producers (additive triggers on .025 tables).
--    Payloads are opaque refs only: no body, no sender
--    identity beyond what the destination surface itself
--    authorizes (interest sender stays in-app only, p0-b/08
--    section 4). Writers hold all party guards
--    (application_lock), so formation_notify re-enters share
--    locks; a recipient whose access is revoked gets no event
--    (formation_notify) and a restricted recipient's notice
--    simply never lists until eligible again.
-- ---------------------------------------------------------------------
create function reel_private.inbox_notify_question()
returns trigger language plpgsql volatile set search_path = '' as $$
declare v_destination uuid;
begin
  select coalesce(m.application_id, m.id) into v_destination
  from reel_private.meeting m where m.id = new.meeting_id;
  perform reel_private.formation_notify(
    new.recipient_id, 'question.received', new.id, 1,
    'question', v_destination);
  return new;
end $$;
create trigger meeting_question_inbox_notify
  after insert on reel_private.meeting_question
  for each row
  execute function reel_private.inbox_notify_question();

create function reel_private.inbox_notify_answer()
returns trigger language plpgsql volatile set search_path = '' as $$
declare v_asker uuid;
declare v_destination uuid;
begin
  select q.asker_id, coalesce(m.application_id, m.id)
    into v_asker, v_destination
  from reel_private.meeting_question q
  join reel_private.meeting m on m.id = q.meeting_id
  where q.id = new.question_id;
  perform reel_private.formation_notify(
    v_asker, 'answer.received', new.question_id, 1,
    'question', v_destination);
  return new;
end $$;
create trigger meeting_answer_inbox_notify
  after insert on reel_private.meeting_answer
  for each row
  execute function reel_private.inbox_notify_answer();

-- Venue: a pending change asks every other participant for
-- consent; activation notifies every other participant. The
-- venue label/coordinates never enter the payload.
create function reel_private.inbox_notify_venue()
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
  select coalesce(m.application_id, m.id) into v_destination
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
create trigger meeting_venue_inbox_notify
  after insert or update of status on reel_private.meeting_venue
  for each row
  execute function reel_private.inbox_notify_venue();

create function reel_private.inbox_notify_interest()
returns trigger language plpgsql volatile set search_path = '' as $$
declare v_destination uuid;
begin
  select coalesce(m.application_id, m.id) into v_destination
  from reel_private.meeting m where m.id = new.meeting_id;
  perform reel_private.formation_notify(
    new.recipient_id, 'interest.received', new.id, 1,
    'interest', v_destination);
  return new;
end $$;
create trigger meeting_interest_inbox_notify
  after insert on reel_private.meeting_interest
  for each row
  execute function reel_private.inbox_notify_interest();

create function reel_private.inbox_notify_after()
returns trigger language plpgsql volatile set search_path = '' as $$
declare v_destination uuid;
begin
  select coalesce(m.application_id, m.id) into v_destination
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
create trigger after_request_inbox_notify
  after insert or update of status on reel_private.after_request
  for each row
  execute function reel_private.inbox_notify_after();

-- ---------------------------------------------------------------------
-- 5. Grants (existing pattern: private schema closed, public
--    RPCs to authenticated, Edge-only RPCs to service_role).
-- ---------------------------------------------------------------------
revoke all on all tables in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function
  public.answer_media_reserve(uuid, uuid, uuid),
  public.answer_media_access(uuid, uuid, uuid, text)
  from public, anon, service_role;
grant execute on function
  public.answer_media_reserve(uuid, uuid, uuid),
  public.answer_media_access(uuid, uuid, uuid, text)
  to authenticated;
revoke execute on function
  public.answer_media_attest(uuid, text, bigint),
  public.answer_media_resolve(text)
  from public, anon, authenticated;
grant execute on function
  public.answer_media_attest(uuid, text, bigint),
  public.answer_media_resolve(text)
  to service_role;
