-- W3. Activation is a separate database-owner decision. Neither the service
-- role nor a request flag can switch a deployment into destructive mode.
create table reel_private.retention_policy (
  singleton boolean primary key default true check (singleton),
  purge_enabled boolean not null default false,
  media_enabled boolean not null default false,
  check (not media_enabled or purge_enabled)
);
insert into reel_private.retention_policy default values;

create table reel_private.legal_hold (
  id uuid primary key default gen_random_uuid(),
  scope text not null check (scope in ('global','account','meeting','friendship','report','restriction','audit','media')),
  subject_id uuid,
  created_at timestamptz not null default clock_timestamp(),
  released_at timestamptz,
  check ((scope = 'global') = (subject_id is null)),
  check (released_at is null or released_at >= created_at)
);
create index legal_hold_active on reel_private.legal_hold(scope,subject_id)
  where released_at is null;

create table reel_private.retention_run (
  id uuid primary key default gen_random_uuid(),
  ran_at timestamptz not null default clock_timestamp(),
  dry_run boolean not null,
  counts jsonb not null
);

-- Keep the period end on the message even if the pair reconnects.
alter table reel_private.direct_chat_message add column period_ended_at timestamptz;
update reel_private.direct_chat_message m set period_ended_at =
  coalesce(f.ended_at, f.current_period_started_at)
from reel_private.friendship f where f.id=m.friendship_id
  and (f.status='ended' or m.created_at < f.current_period_started_at);

create function reel_private.close_chat_period() returns trigger
language plpgsql set search_path='' as $$
begin
  update reel_private.direct_chat_message set period_ended_at=coalesce(new.ended_at,new.current_period_started_at)
  where friendship_id=new.id and period_ended_at is null;
  return new;
end $$;
create trigger close_chat_period after update of status,current_period_started_at on reel_private.friendship
for each row when (old.status='active' and (new.status='ended'
  or new.current_period_started_at > old.current_period_started_at))
execute function reel_private.close_chat_period();

-- Restriction history remains a replay anchor. Redact its sensitive
-- fields and hide the expired history, retaining the key and revision.
alter table reel_private.account_restriction add column purged_at timestamptz;
alter table reel_private.safety_report add column evidence_purged_at timestamptz;
alter table reel_private.account_restriction_appeal
  alter column grounds_detail drop not null;
alter table reel_private.account_restriction_appeal add constraint appeal_grounds_present
  check (grounds_detail is not null or state='decided');

create function reel_private.retention_blocked(p_scope text, p_id uuid, p_accounts uuid[])
returns boolean language sql stable set search_path='' as $$
  select exists (select from reel_private.legal_hold h
    where h.released_at is null and (h.scope='global'
      or (h.scope=p_scope and h.subject_id=p_id)
      or (h.scope='account' and h.subject_id=any(p_accounts))))
    or exists (select from reel_private.safety_report r
      where (p_scope <> 'meeting' or r.context_ref_id is null) and (r.reporter=any(p_accounts) or r.target=any(p_accounts))
        and (r.state in ('submitted','under_review')
          or (r.decided_at is not null and r.decided_at + interval '1 year' > statement_timestamp())
          or exists (select from reel_private.account_restriction x
            join reel_private.account_restriction_appeal a on a.restriction_id=x.id
            where x.related_report_id=r.id and (a.state='received'
              or a.decided_at + interval '1 year' > statement_timestamp()))))
    or exists (select from reel_private.account_restriction_appeal a
      where a.account_id=any(p_accounts) and a.state='received')
    or exists (select from reel_private.account_action_proposal p
      where p.account_id=any(p_accounts) and p.state='pending')
    or exists (select from reel_private.payment_obligation o
      where o.account_id=any(p_accounts) and (o.status in ('held','refund_pending')
        or exists (select from reel_private.settlement_case s
          where s.application_reservation_id=o.application_reservation_id and s.status<>'closed')
        or exists (select from reel_private.payment_intent i
          where i.obligation_id=o.id and i.status in ('processing','unknown'))
        or exists (select from reel_private.reconciliation_case c
          left join reel_private.provider_payment pp on pp.id=c.provider_payment_id
          where c.status='open' and (c.obligation_id=o.id or pp.obligation_id=o.id
            or c.detail->>'applicationId'=o.application_id::text
            or c.detail->>'reunionProposalId'=o.reunion_proposal_id::text))))
$$;

create view reel_private.retention_meeting as
select m.id, m.ends_at, m.ends_at+interval '90 days' as due_at,
  array(select account_id from reel_private.meeting_participant where meeting_id=m.id) as parties
from reel_private.meeting m where m.status in ('completed','cancelled');

create view reel_private.retention_candidates as
with meetings as (
  select * from reel_private.retention_meeting m
  where due_at<=statement_timestamp()
    and not reel_private.retention_blocked('meeting',m.id,m.parties)
), friendships as (
  select * from reel_private.friendship f
  where not reel_private.retention_blocked('friendship',f.id,array[f.account_low,f.account_high])
)
select 'meeting_chat' as kind,c.id,m.due_at from reel_private.meeting_chat_message c
join meetings m on m.id=c.meeting_id where c.status<>'purged'
  and not exists (select from reel_private.safety_report r
    where r.context_kind='chat_message' and r.context_ref_id=c.id
      and r.evidence_purged_at is null)
union all
select 'question',q.id,m.due_at from reel_private.meeting_question q
join meetings m on m.id=q.meeting_id
where (q.status<>'deleted' or exists (select from reel_private.meeting_answer a
  where a.question_id=q.id and a.status<>'deleted'))
  and not exists (select from reel_private.safety_report r
    left join reel_private.meeting_answer a on a.question_id=q.id
    where r.context_ref_id in (q.id,a.id) and r.evidence_purged_at is null)
union all
select 'interest',i.id,greatest(m.due_at,coalesce(i.withdrawn_at,m.ends_at+interval '7 days')+interval '90 days')
from reel_private.meeting_interest i join meetings m on m.id=i.meeting_id
where coalesce(i.withdrawn_at,m.ends_at+interval '7 days')+interval '90 days'<=statement_timestamp()
union all
select 'after',a.id,greatest(m.due_at,a.decided_at+interval '90 days')
from reel_private.after_request a join meetings m on m.id=a.meeting_id
where a.decided_at+interval '90 days'<=statement_timestamp()
union all
select 'direct_chat',c.id,c.period_ended_at+interval '90 days'
from reel_private.direct_chat_message c join friendships f on f.id=c.friendship_id
where c.period_ended_at+interval '90 days'<=statement_timestamp()
union all
select 'contact_consent',f.id,f.created_at from friendships f
where exists (select from reel_private.contact_exchange_consent where friendship_id=f.id)
union all
select 'report',r.id,greatest(r.decided_at,(select max(a.decided_at)
    from reel_private.account_restriction x join reel_private.account_restriction_appeal a on a.restriction_id=x.id
    where x.related_report_id=r.id))+interval '1 year' from reel_private.safety_report r
where r.evidence_purged_at is null and r.decided_at+interval '1 year'<=statement_timestamp()
  and not reel_private.retention_blocked('report',r.id,array[r.reporter,r.target])
  and not exists (select from reel_private.account_restriction x
    where x.related_report_id=r.id and x.state='active')
union all
select 'restriction',x.id,coalesce(x.lifted_at,x.restricted_at)+interval '1 year'
from reel_private.account_restriction x
where x.state in ('recorded','lifted') and x.purged_at is null
  and coalesce(x.lifted_at,x.restricted_at)+interval '1 year'<=statement_timestamp()
  and not reel_private.retention_blocked('restriction',x.id,array[x.account_id])
  and not exists (select from reel_private.account_restriction_appeal a
    where a.restriction_id=x.id and a.decided_at+interval '1 year'>statement_timestamp())
union all
select 'audit',l.id,l.occurred_at+interval '2 years' from reel_private.audit_log l
where l.occurred_at+interval '2 years'<=statement_timestamp()
  and not reel_private.retention_blocked('audit',l.id,array[l.target_id])
  and not exists (select from reel_private.safety_report r
    where r.id=l.target_id and r.evidence_purged_at is null)
  and not exists (select from reel_private.settlement_case s
    where s.id=l.target_id and s.status<>'closed')
  and not exists (select from reel_private.reconciliation_case c
    where c.id=l.target_id and c.status='open');

-- The audit log also serves as the operator idempotency receipt. Preserve
-- the minimal replay tuple in a separate append-only table before expiry.

create table reel_private.operator_receipt (
  operator_id uuid, database_actor name, action text not null, target_id uuid not null,
  idempotency_key uuid not null, request_digest bytea not null, after_revision bigint not null,
  result text not null,
  unique nulls not distinct(operator_id,database_actor,action,target_id,idempotency_key)
);
create trigger operator_receipt_immutable before update or delete or truncate
on reel_private.operator_receipt for each statement execute function reel_private.reject_audit_change();

create view reel_private.operator_replays as
select operator_id,database_actor,action,target_id,idempotency_key,request_digest,after_revision,result
from reel_private.audit_log
union all select * from reel_private.operator_receipt;

create or replace function reel_private.operator_replay(
  p_actor uuid, p_action text, p_target uuid, p_key uuid, p_request jsonb
) returns jsonb language plpgsql set search_path = '' as $$
declare v_prior reel_private.operator_replays;
begin
  select * into v_prior from reel_private.operator_replays where operator_id = p_actor
    and action = p_action and target_id = p_target and idempotency_key = p_key;
  if not found then return null; end if;
  if v_prior.request_digest <> extensions.digest(p_request::text, 'sha256') then
    raise sqlstate 'PT409' using message = 'IDEMPOTENCY_CONFLICT';
  end if;
  return jsonb_build_object('result', v_prior.result, 'revision', v_prior.after_revision);
end;
$$;

create or replace function reel_private.operator_enroll(
  p_auth_user_id uuid, p_registry_admin boolean, p_idempotency_key uuid
) returns uuid language plpgsql set search_path = '' as $$
declare
  v_id uuid;
  v_digest bytea := extensions.digest(jsonb_build_array(p_auth_user_id, p_registry_admin)::text, 'sha256');
  v_prior reel_private.operator_replays;
begin
  if p_auth_user_id is null or p_registry_admin is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  perform 1 from auth.users where id = p_auth_user_id and not is_anonymous for update;
  if not found then raise sqlstate 'PT403' using message = 'FORBIDDEN'; end if;
  select id into v_id from reel_private.operator_account where auth_user_id = p_auth_user_id;
  if found then
    select * into v_prior from reel_private.operator_replays
      where database_actor = session_user and action = 'registry.enroll'
        and target_id = v_id and idempotency_key = p_idempotency_key;
    if found and v_prior.request_digest = v_digest then return v_id; end if;
    raise sqlstate 'PT409' using message = 'IDEMPOTENCY_CONFLICT';
  end if;
  insert into reel_private.operator_account(auth_user_id) values (p_auth_user_id) returning id into v_id;
  if p_registry_admin then
    insert into reel_private.operator_role values (v_id, 'registry_admin');
  end if;
  insert into reel_private.audit_log(database_actor, role_at_action, action, target_kind,
    target_id, reason_code, idempotency_key, request_digest, after_revision, affected_role, result)
  values (session_user, 'database_owner', 'registry.enroll', 'operator', v_id,
    'manual_enrollment', p_idempotency_key, v_digest, 0,
    case when p_registry_admin then 'registry_admin' end, 'applied');
  return v_id;
end;
$$;

create or replace function reel_private.operator_revoke_admin(p_operator uuid, p_key uuid)
returns bigint language plpgsql set search_path = '' as $$
declare v_revision bigint;
begin
  perform 1 from reel_private.operator_account where id = p_operator for update;
  select after_revision into v_revision from reel_private.operator_replays
    where database_actor = session_user and action = 'registry.admin_revoke'
      and target_id = p_operator and idempotency_key = p_key;
  if found then return v_revision; end if;
  delete from reel_private.operator_role where operator_id = p_operator and role_name = 'registry_admin';
  if not found then raise sqlstate 'PT409' using message = 'STATE_CONFLICT'; end if;
  update reel_private.operator_account set revision = revision + 1
    where id = p_operator returning revision into v_revision;
  insert into reel_private.audit_log(database_actor, role_at_action, action, target_kind,
    target_id, reason_code, idempotency_key, request_digest, before_revision, after_revision,
    affected_role, result)
  values (session_user, 'database_owner', 'registry.admin_revoke', 'operator', p_operator,
    'access_revoked', p_key, extensions.digest(p_operator::text, 'sha256'),
    v_revision - 1, v_revision, 'registry_admin', 'applied');
  return v_revision;
end;
$$;

create or replace function reel_private.operator_reviewed_account(
  p_operator uuid, p_account uuid)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select from reel_private.safety_report h
    where h.target = p_account
      and (h.assignee_operator_id = p_operator
        or h.decided_by_operator_id = p_operator
        or exists (select from reel_private.safety_report_assignment a
             where a.report_id = h.id
               and (a.from_operator_id = p_operator
                 or a.to_operator_id = p_operator
                 or a.assigned_by_operator_id = p_operator))
        or exists (select from reel_private.operator_replays v
             where v.operator_id = p_operator
               and v.action = 'report.view'
               and v.target_id = h.id)));
$$;

-- Only the private purge routine can retire old rows. A service caller
-- has neither table privileges nor access to the private schema.
create or replace function reel_private.reject_audit_change() returns trigger
language plpgsql set search_path='' as $$
begin
  if tg_op='DELETE' and tg_table_name='audit_log'
    and exists (select from reel_private.retention_policy where purge_enabled)
    and exists (select from reel_private.retention_candidates where kind='audit' and id=old.id)
    and exists (select from reel_private.operator_receipt r
      where r.operator_id is not distinct from old.operator_id
        and r.database_actor is not distinct from old.database_actor
        and r.action=old.action and r.target_id=old.target_id
        and r.idempotency_key=old.idempotency_key and r.request_digest=old.request_digest
        and r.after_revision=old.after_revision and r.result=old.result) then
    return old;
  end if;
  raise sqlstate 'PT403' using message='AUDIT_APPEND_ONLY';
end $$;

drop trigger audit_append_only on reel_private.audit_log;
create trigger audit_append_only before update or truncate on reel_private.audit_log
for each statement execute function reel_private.reject_audit_change();
create trigger audit_retirement before delete on reel_private.audit_log
for each row execute function reel_private.reject_audit_change();

create function reel_private.retire_audit(p_id uuid) returns void
language plpgsql set search_path='' as $$
begin
  insert into reel_private.operator_receipt
    select operator_id,database_actor,action,target_id,idempotency_key,request_digest,after_revision,result
    from reel_private.audit_log where id=p_id;
  delete from reel_private.audit_log where id=p_id;
end $$;

CREATE OR REPLACE FUNCTION reel_private.friendship_dto(p_friendship reel_private.friendship, p_actor uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
as $$
declare v_counterpart uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_ref text;
declare v_last reel_private.direct_chat_message%rowtype;
begin
  v_counterpart := case when p_friendship.account_low = p_actor
                        then p_friendship.account_high
                        else p_friendship.account_low end;
  select * into v_meeting from reel_private.meeting
    where id = p_friendship.source_meeting_id;
  v_ref := reel_private.meeting_ref(v_meeting, p_actor,
                                    v_counterpart);
  select * into v_last from reel_private.direct_chat_message m
    where m.friendship_id = p_friendship.id
      and m.period_ended_at is null
      and m.created_at >= p_friendship.current_period_started_at
      and p_friendship.status = 'active'
      and reel_private.friendship_inactivity_deadline(p_friendship) > clock_timestamp()
    order by m.created_at desc, m.id desc
    limit 1;
  return jsonb_build_object(
    'friendshipId', p_friendship.id,
    'counterpartNickname', (
      select pr.nickname from reel_private.profile pr
      where pr.account_id = v_counterpart),
    'counterpartSlot', case v_ref
      when 'opponent_a' then 'a'
      when 'opponent_b' then 'b'
      else null end,
    'status', p_friendship.status,
    'sourceApplicationId', v_meeting.application_id,
    'createdAt', p_friendship.current_period_started_at,
    'endedAt', p_friendship.ended_at,
    'contactExchange', jsonb_build_object(
      'myConsent', false, 'mutualConsent', false),
    'lastMessage', case when v_last.id is null then null
      else jsonb_build_object(
        'messageId', v_last.id,
        'senderRef', case when v_last.sender_id = p_actor
                          then 'me' else 'friend' end,
        'body', v_last.body,
        'status', v_last.status,
        'createdAt', v_last.created_at) end);
end $$;

CREATE OR REPLACE FUNCTION public.friendship_chat_list(p_friendship_id uuid, p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare v_actor uuid;
declare v_friendship reel_private.friendship%rowtype;
declare v_rows jsonb;
begin
  if p_friendship_id is null or p_limit is null
     or p_limit < 1 or p_limit > 200 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_friendship := reel_private.friendship_lock(
    v_actor, p_friendship_id);
  if v_friendship.status <> 'active'
     or reel_private.friendship_inactivity_deadline(v_friendship) <= clock_timestamp()
     or reel_private.formation_pair_blocked(
       v_friendship.account_low, v_friendship.account_high) then
    return jsonb_build_object('data', jsonb_build_object(
      'messages', '[]'::jsonb, 'status', v_friendship.status));
  end if;
  select coalesce(jsonb_agg(row order by created_at, id),
                  '[]'::jsonb)
    into v_rows
  from (
    select m.created_at, m.id, jsonb_build_object(
        'messageId', m.id,
        'senderRef', case when m.sender_id = v_actor
                          then 'me' else 'friend' end,
        'body', m.body, 'status', m.status,
        'createdAt', m.created_at) as row
    from reel_private.direct_chat_message m
    where m.friendship_id = v_friendship.id
      and m.period_ended_at is null
      and m.created_at >= v_friendship.current_period_started_at
    order by m.created_at desc, m.id desc
    limit p_limit) s;
  return jsonb_build_object('data', jsonb_build_object(
    'messages', v_rows, 'status', v_friendship.status,
    'contactExchange', jsonb_build_object(
      'myConsent', false, 'mutualConsent', false)));
end $$;

CREATE OR REPLACE FUNCTION public.friendship_chat_send(p_friendship_id uuid, p_body text, p_idempotency_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare v_actor uuid;
declare v_friendship reel_private.friendship%rowtype;
declare v_message reel_private.direct_chat_message%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_friendship_id is null or p_idempotency_key is null
     or not reel_private.meeting_body_valid(p_body) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_friendship := reel_private.friendship_lock(
    v_actor, p_friendship_id);
  perform reel_private.meeting_require_sender(v_actor);
  if v_friendship.status <> 'active'
     or reel_private.formation_pair_blocked(
          v_friendship.account_low,
          v_friendship.account_high)
     or reel_private.friendship_inactivity_deadline(v_friendship)
          <= clock_timestamp() then
    raise sqlstate 'PT409' using message = 'CHAT_NOT_OPEN';
  end if;
  v_canonical := jsonb_build_array('friendship_chat_send',
    encode(extensions.digest(convert_to(
      p_body || p_idempotency_key::text, 'UTF8'), 'sha256'),
      'hex'))::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'friendship_chat_send', p_friendship_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then
    if not exists (select from reel_private.direct_chat_message
      where friendship_id=p_friendship_id and sender_id=v_actor
        and idempotency_key=p_idempotency_key and period_ended_at is null
        and created_at>=v_friendship.current_period_started_at) then
      raise sqlstate 'PT409' using message='CHAT_NOT_OPEN';
    end if;
    return v_replay;
  end if;
  insert into reel_private.direct_chat_message(
      friendship_id, sender_id, body, status, idempotency_key)
    values (v_friendship.id, v_actor, p_body, 'sent',
            p_idempotency_key)
    returning * into v_message;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'message', jsonb_build_object(
      'messageId', v_message.id, 'senderRef', 'me',
      'body', v_message.body, 'status', v_message.status,
      'createdAt', v_message.created_at)));
  perform reel_private.receipt_store(
    v_actor, 'friendship_chat_send', p_friendship_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create or replace function public.meeting_question_list(
  p_application_id uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_rows jsonb;
declare v_quota integer;
begin
  if p_application_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  if v_meeting.status = 'cancelled' or v_meeting.ends_at + interval '90 days' <= clock_timestamp() then
    return jsonb_build_object('data', jsonb_build_object(
      'questions', '[]'::jsonb, 'quotaUsed', 0,
      'quotaLimit', 3));
  end if;
  select coalesce(jsonb_agg(
      reel_private.meeting_question_dto(q, v_actor, v_meeting)
      order by q.created_at, q.id), '[]'::jsonb)
    into v_rows
  from reel_private.meeting_question q
  where q.meeting_id = v_meeting.id
    and (q.asker_id = v_actor or q.recipient_id = v_actor)
    and not reel_private.formation_pair_blocked(
      q.asker_id, q.recipient_id);
  select used_count into v_quota
  from reel_private.meeting_question_quota
  where meeting_id = v_meeting.id and asker_id = v_actor;
  return jsonb_build_object('data', jsonb_build_object(
    'questions', v_rows,
    'quotaUsed', coalesce(v_quota, 0), 'quotaLimit', 3));
end $$;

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
    where id = v_q.meeting_id and ends_at + interval '90 days' > clock_timestamp();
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

create or replace function public.account_restriction_notice()
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
begin
  v_actor := reel_private.formation_actor_account();
  perform reel_private.formation_lock_guards(array[v_actor], false);
  perform reel_private.formation_require_safety(v_actor);
  return jsonb_build_object('data', jsonb_build_object(
    'accountState', (select account_state
      from reel_private.user_account where id = v_actor),
    'restrictions', coalesce((select jsonb_agg(
        jsonb_build_object(
          'restrictionId', x.id, 'state', x.state, 'level', x.level,
          'reasonCode', x.reason_code,
          'restrictedAt', x.restricted_at, 'expiresAt', x.expires_at,
          'notifiedAt', x.notified_at,
          'appealDeadlineAt', coalesce(x.notified_at, x.restricted_at)
            + interval '30 days',
          'liftedAt', x.lifted_at)
        order by x.restricted_at desc, x.id desc)
      from (select * from reel_private.account_restriction
             where account_id = v_actor and purged_at is null
             order by restricted_at desc, id desc limit 20) x),
      '[]'::jsonb),
    'appeals', coalesce((select jsonb_agg(
        jsonb_build_object(
          'appealId', a.id, 'restrictionId', a.restriction_id,
          'state', a.state, 'receivedAt', a.received_at,
          'decision', a.decision, 'decidedAt', a.decided_at)
        order by a.created_at desc, a.id desc)
      from (select * from reel_private.account_restriction_appeal
             where account_id = v_actor and exists (
               select from reel_private.account_restriction x
               where x.id=restriction_id and x.purged_at is null)
             order by created_at desc, id desc limit 20) a),
      '[]'::jsonb),
    'appealMethod', '고객지원 채널로 본인확인과 이의제기 근거를 제출해 주세요. 통지 후 30일 이내 접수할 수 있어요.'));
end;
$$;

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
  if v_replay is not null then
    if v_meeting.status='cancelled' or v_meeting.ends_at+interval '7 days' <= clock_timestamp() then
      raise sqlstate 'PT409' using message='INVALID_STATE';
    end if;
    return v_replay;
  end if;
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
  if v_replay is not null then
    if v_meeting.status='cancelled' or v_meeting.ends_at+interval '90 days' <= clock_timestamp() then
      raise sqlstate 'PT409' using message='INVALID_STATE';
    end if;
    return v_replay;
  end if;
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
  if v_replay is not null then
    if v_meeting.status='cancelled' or v_meeting.ends_at+interval '90 days' <= clock_timestamp() then
      raise sqlstate 'PT409' using message='INVALID_STATE';
    end if;
    return v_replay;
  end if;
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

create or replace function public.meeting_worker_run(p_limit integer)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_now timestamptz := clock_timestamp();
declare v_meeting reel_private.meeting%rowtype;
declare v_completed integer := 0;
declare v_failed integer := 0;
declare v_skipped integer := 0;
declare v_purged integer := 0;
declare v_escalated integer := 0;
begin
  if p_limit is null or p_limit < 1 or p_limit > 500 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  -- Canonical lock order (application before meeting, as in
  -- meeting_lock): candidates are read unlocked, then each
  -- application is locked before its meeting row.
  -- Reunion meetings have their own worker and no application lock key.
  for v_meeting in
    select * from reel_private.meeting
    where application_id is not null and status = 'confirmed' and ends_at <= v_now
    order by last_worker_failure_at nulls first, ends_at, id
    limit p_limit
  loop
    begin
      if not pg_try_advisory_xact_lock(hashtextextended(
           'meeting-worker:' || v_meeting.application_id::text, 0)) then
        v_skipped := v_skipped + 1;
        continue;
      end if;
      perform reel_private.reservation_lock_application(
        v_meeting.application_id);
      select * into v_meeting from reel_private.meeting
        where id = v_meeting.id for update skip locked;
      if not found then
        continue;
      end if;
      if v_meeting.status <> 'confirmed'
         or v_meeting.ends_at > clock_timestamp() then
        continue;
      end if;
      if not exists (select 1 from reel_private.application
        where id = v_meeting.application_id and status = 'confirmed') then
        raise sqlstate 'PT409' using message = 'INVALID_STATE';
      end if;
      update reel_private.meeting
        set status = 'completed', revision = revision + 1,
            updated_at = clock_timestamp()
      where id = v_meeting.id
      returning * into v_meeting;
      update reel_private.application
        set status = 'completed', revision = revision + 1,
            updated_at = clock_timestamp()
      where id = v_meeting.application_id
        and status = 'confirmed';
      update reel_private.meeting_question
        set status = 'expired'
      where meeting_id = v_meeting.id and status = 'sent';
      perform reel_private.settlement_open(v_meeting);
      v_completed := v_completed + 1;
    exception when others then
      -- Roll back this meeting only. The next tick retries the due row.
      update reel_private.meeting set last_worker_failure_at = clock_timestamp()
        where id = v_meeting.id and status = 'confirmed';
      v_failed := v_failed + 1;
    end;
  end loop;
  update reel_private.after_request
    set status = 'expired', decided_at = v_now
  where id in (select id from reel_private.after_request
    where status = 'requested' and expires_at < v_now
    order by expires_at, id limit p_limit for update skip locked);
  -- Retention has a separate, bounded and audited stage. Keep the
  -- legacy count for existing callers and the synthetic purge fixture.
  if exists (select from reel_private.retention_policy where purge_enabled) then
    v_purged := reel_private.purge_meeting_chat(p_limit);
  end if;
  -- Venue coordinates are check-in reference only; clear
  -- them once settlement is closed (P0-B 06 section 5).
  update reel_private.meeting_venue v
    set latitude = 0, longitude = 0
  where v.id in (
    select venue.id from reel_private.meeting_venue venue
    join reel_private.meeting mt on mt.id = venue.meeting_id
    join reel_private.settlement_case c
      on c.application_reservation_id = mt.application_reservation_id
    where c.status = 'closed'
      and (venue.latitude <> 0 or venue.longitude <> 0)
    order by venue.id limit p_limit for update of venue skip locked);
  with overdue as (
    select c.id, c.application_id
    from reel_private.settlement_case c
    where c.status = 'held_external_review'
      and c.review_deadline_at is not null
      and c.review_deadline_at < v_now
      and not exists (select 1 from reel_private.reconciliation_case r
        where r.dedupe_key = 'settlement-review-overdue:' || c.id::text)
    order by c.review_deadline_at, c.id limit p_limit)
  insert into reel_private.reconciliation_case(
      kind, detail, dedupe_key)
    select 'settlement_review_overdue',
           jsonb_build_object(
             'settlementCaseId', id,
             'applicationId', application_id),
           'settlement-review-overdue:' || id::text
    from overdue
    on conflict (dedupe_key) do nothing;
  get diagnostics v_escalated = row_count;
  return jsonb_build_object('data', jsonb_build_object(
    'completed', v_completed, 'failed', v_failed, 'skipped', v_skipped, 'chatPurged', v_purged,
    'reviewEscalated', v_escalated));
end $$;

create table reel_private.retention_failure (
  kind text not null, id uuid not null, attempts int not null,
  retry_at timestamptz not null, primary key(kind,id)
);
alter table reel_private.retention_failure enable row level security;

-- Keep receipt keys and digests. Remove only the duplicate content in
-- response snapshots when the authoritative content is retired.
create function reel_private.redact_content_receipt() returns trigger
language plpgsql set search_path='' as $$
begin
  if tg_table_name='meeting_question' then
    update reel_private.receipt set envelope=envelope #- '{data,question,body}' #- '{data,question,answer}'
      where action in ('meeting_question_send','meeting_answer_send')
        and envelope#>>'{data,question,questionId}'=old.id::text;
  else
    update reel_private.receipt set envelope=envelope #- '{data,message,body}'
      where action in ('meeting_chat_send','friendship_chat_send')
        and principal_id=old.sender_id and idempotency_key=old.idempotency_key
        and envelope#>>'{data,message,messageId}'=old.id::text;
  end if;
  return null;
end $$;
create trigger redact_meeting_chat after update of status on reel_private.meeting_chat_message
for each row when (new.status='purged') execute function reel_private.redact_content_receipt();
create trigger redact_direct_chat after delete on reel_private.direct_chat_message
for each row execute function reel_private.redact_content_receipt();
create trigger redact_questions after update of status on reel_private.meeting_question
for each row when (new.status='deleted') execute function reel_private.redact_content_receipt();

create function reel_private.purge_meeting_chat(p_limit integer) returns integer
language plpgsql set search_path='' as $$
declare n integer;
begin
  if not pg_try_advisory_xact_lock(742049) then return 0; end if;
  if not exists (select from reel_private.retention_policy where purge_enabled for share) then return 0; end if;
  lock table reel_private.legal_hold in share mode;
  update reel_private.meeting_chat_message set status='purged',body=null
  where id in (select id from reel_private.retention_candidates
    where kind='meeting_chat' order by due_at,id limit p_limit);
  get diagnostics n=row_count;
  if n>0 then
    insert into reel_private.retention_run(dry_run,counts)
      values(false,jsonb_build_object('meeting_chat',n));
  end if;
  return n;
end $$;

-- DB and storage changes have different commit boundaries. Persist an
-- inaccessible tombstone before claiming the object for an external delete.
create table reel_private.media_retirement (
  id uuid primary key,
  bucket text not null check (bucket in ('reel-profile-photos','reel-answer-media')),
  object_name text not null,
  created_at timestamptz not null default clock_timestamp(),
  lease_until timestamptz, fence uuid, attempts integer not null default 0,
  state text not null default 'pending' check (state in ('pending','done','failed')),
  unique(bucket,object_name)
);
create view reel_private.retention_media as
select a.id,'reel-profile-photos'::text as bucket,a.object_name from reel_private.media_asset a
where a.state='retired' and not reel_private.retention_blocked('media',a.id,array[a.account_id])
union all
select a.id,'reel-answer-media',a.object_name from reel_private.answer_media a
join reel_private.meeting_question q on q.id=a.question_id
join reel_private.retention_meeting m on m.id=q.meeting_id
where m.due_at<=statement_timestamp()
  and not reel_private.retention_blocked('meeting',m.id,m.parties)
  and not reel_private.retention_blocked('media',a.id,array[a.owner_id])
  and not exists (select from reel_private.safety_report r
    left join reel_private.meeting_answer ans on ans.question_id=q.id
    where r.context_ref_id in (q.id,ans.id) and r.evidence_purged_at is null);

create function public.worker_retention(p_limit integer, p_dry_run boolean default true)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  policy reel_private.retention_policy;
  preview boolean;
  totals jsonb;
  candidate record;
  failed int:=0;
  processed int:=0;
  media_count int:=0;
  heartbeat_count int:=0;
begin
  if p_limit is null or p_limit not between 1 and 500 or p_dry_run is null then
    raise sqlstate 'PT422' using message='VALIDATION_FAILED';
  end if;
  if not pg_try_advisory_xact_lock(742049) then
    return jsonb_build_object('data',jsonb_build_object('busy',true));
  end if;
  select * into policy from reel_private.retention_policy where singleton for share;
  preview:=p_dry_run or policy.purge_enabled is not true;
  select coalesce(jsonb_object_agg(kind,n),'{}'::jsonb) into totals
  from (select kind,count(*) n from reel_private.retention_candidates group by kind) counts;
  select count(*) into media_count from reel_private.retention_media m
    where not exists (select from reel_private.media_retirement t where t.id=m.id);
  -- Heartbeat is operational telemetry, with a separate 30-day TTL.
  if not p_dry_run then
    delete from reel_private.worker_heartbeat where run_seq in (
      select run_seq from reel_private.worker_heartbeat
      where updated_at+interval '30 days'<=statement_timestamp()
      order by updated_at limit p_limit for update skip locked);
    get diagnostics heartbeat_count=row_count;
  end if;
  if not preview then
    lock table reel_private.legal_hold in share mode;
    for candidate in select c.* from reel_private.retention_candidates c
      where not exists (select from reel_private.retention_failure f
        where f.id=c.id and f.kind=c.kind and (f.attempts>=5 or f.retry_at>clock_timestamp()))
      order by due_at,kind,id limit p_limit
    loop
      begin
        case candidate.kind
          when 'meeting_chat' then
            update reel_private.meeting_chat_message set body=null,status='purged'
              where id=candidate.id;
          when 'question' then
            update reel_private.meeting_answer set status='deleted',body=null,media_ref=null,
              deleted_at=clock_timestamp() where question_id=candidate.id and status<>'deleted';
            update reel_private.meeting_question set status='deleted',body=null,deleted_at=clock_timestamp()
              where id=candidate.id and status<>'deleted';
          when 'interest' then delete from reel_private.meeting_interest where id=candidate.id;
          when 'after' then delete from reel_private.after_request where id=candidate.id;
          when 'direct_chat' then delete from reel_private.direct_chat_message where id=candidate.id;
          when 'contact_consent' then
            delete from reel_private.contact_exchange_consent where friendship_id=candidate.id;
          when 'report' then
            update reel_private.safety_report set statement=null,context_ref_id=null,
              evidence_purged_at=clock_timestamp() where id=candidate.id;
          when 'restriction' then
            update reel_private.account_restriction_appeal set grounds_detail=null where restriction_id=candidate.id;
            update reel_private.account_action_proposal set reason_detail=null
              where restriction_id=candidate.id and state<>'pending';
            update reel_private.account_restriction set reason_detail=null,purged_at=clock_timestamp()
              where id=candidate.id;
          when 'audit' then perform reel_private.retire_audit(candidate.id);
        end case;
        delete from reel_private.retention_failure where id=candidate.id and kind=candidate.kind;
        processed:=processed+1;
      exception when others then
        insert into reel_private.retention_failure as f(kind,id,attempts,retry_at)
          values(candidate.kind,candidate.id,1,clock_timestamp()+interval '30 seconds')
          on conflict(kind,id) do update set attempts=f.attempts+1,
            retry_at=clock_timestamp()+make_interval(secs=>30*(f.attempts+1));
        failed:=failed+1;
      end;
    end loop;
    if policy.media_enabled then
      insert into reel_private.media_retirement(id,bucket,object_name)
        select m.id,m.bucket,m.object_name from reel_private.retention_media m
        where not exists (select from reel_private.media_retirement t where t.id=m.id)
        order by m.id limit p_limit on conflict do nothing;
      update reel_private.answer_media set state='revoked',revoked_at=clock_timestamp()
        where id in (select id from reel_private.media_retirement where state='pending')
          and state<>'revoked';
    end if;
  end if;
  totals:=totals||jsonb_build_object('media',media_count,'processed',processed,
    'heartbeats',heartbeat_count,'failed',failed);
  insert into reel_private.retention_run(dry_run,counts) values(preview,totals);
  delete from reel_private.retention_run where id in (
    select id from reel_private.retention_run where ran_at<statement_timestamp()-interval '30 days'
    order by ran_at limit p_limit);
  return jsonb_build_object('data',totals||jsonb_build_object('dryRun',preview));
end $$;

create function public.worker_media_claim(p_limit integer)
returns jsonb language plpgsql security definer set search_path='' as $$
declare jobs jsonb;
begin
  if p_limit is null or p_limit not between 1 and 20 then
    raise sqlstate 'PT422' using message='VALIDATION_FAILED';
  end if;
  if not exists (select from reel_private.retention_policy where media_enabled for share) then
    return jsonb_build_object('data','[]'::jsonb);
  end if;
  update reel_private.media_retirement set state='failed',fence=null
    where state='pending' and attempts>=5 and lease_until<=clock_timestamp();
  with due as (
    select t.id from reel_private.media_retirement t join reel_private.retention_media m on m.id=t.id
    where t.state='pending' and t.attempts<5 and coalesce(t.lease_until,'-infinity')<=clock_timestamp()
      and exists (select from reel_private.retention_policy where media_enabled)
    order by t.created_at,t.id limit p_limit for update of t skip locked
  ), claimed as (
    update reel_private.media_retirement t set lease_until=clock_timestamp()+interval '60 seconds',
      fence=gen_random_uuid(),attempts=attempts+1 from due where t.id=due.id
    returning t.id,t.bucket,t.object_name,t.fence
  ) select coalesce(jsonb_agg(to_jsonb(claimed)),'[]'::jsonb) into jobs from claimed;
  return jsonb_build_object('data',jobs);
end $$;

create function public.worker_media_finish(p_id uuid,p_fence uuid,p_outcome text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare job reel_private.media_retirement;
begin
  if p_outcome is null or p_outcome not in ('done','retry','failed') then
    raise sqlstate 'PT422' using message='VALIDATION_FAILED';
  end if;
  select * into job from reel_private.media_retirement
    where id=p_id and fence=p_fence and state='pending' and lease_until>clock_timestamp() for update;
  if not found then return jsonb_build_object('data',false); end if;
  if p_outcome='done' and (not exists (select from reel_private.retention_policy where media_enabled for share)
    or not exists (select from reel_private.retention_media where id=p_id)
    or exists (select from storage.objects where bucket_id=job.bucket and name=job.object_name)) then
    p_outcome:='retry';
  end if;
  update reel_private.media_retirement set fence=null,
    state=case when p_outcome='retry' and attempts<5 then 'pending'
      when p_outcome='done' then 'done' else 'failed' end,
    lease_until=clock_timestamp()+make_interval(secs=>30*attempts)
    where id=p_id;
  if p_outcome='done' then
    delete from reel_private.media_asset where id=p_id and state='retired';
    delete from reel_private.answer_media where id=p_id and state='revoked';
  end if;
  return jsonb_build_object('data',p_outcome='done');
end $$;

create or replace function public.meeting_interest_list(
  p_application_id uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_rows jsonb;
begin
  if p_application_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  select coalesce(jsonb_agg(jsonb_build_object(
      'interestId', i.id,
      'direction', case when i.sender_id = v_actor
                        then 'sent' else 'received' end,
      'counterpartRef', reel_private.meeting_ref(
        v_meeting, v_actor,
        case when i.sender_id = v_actor then i.recipient_id
             else i.sender_id end),
      'status', i.status,
      'mutual', reel_private.meeting_mutual_interest(
        v_meeting.id, i.sender_id, i.recipient_id),
      'createdAt', i.created_at)
    order by i.created_at, i.id), '[]'::jsonb)
    into v_rows
  from reel_private.meeting_interest i
  where i.meeting_id = v_meeting.id
    and coalesce(i.withdrawn_at,v_meeting.ends_at+interval '7 days')+interval '90 days'>clock_timestamp()
    and (i.sender_id = v_actor or i.recipient_id = v_actor)
    and not reel_private.formation_pair_blocked(
      i.sender_id, i.recipient_id);
  return jsonb_build_object('data', jsonb_build_object(
    'interests', v_rows));
end $$;

create or replace function public.meeting_after_list(
  p_application_id uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_rows jsonb;
begin
  if p_application_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  select coalesce(jsonb_agg(jsonb_build_object(
      'afterRequestId', r.id,
      'direction', case when r.requester_id = v_actor
                        then 'sent' else 'received' end,
      'counterpartRef', reel_private.meeting_ref(
        v_meeting, v_actor,
        case when r.requester_id = v_actor then r.recipient_id
             else r.requester_id end),
      'status', r.status,
      'expiresAt', r.expires_at,
      'createdAt', r.created_at)
    order by r.created_at, r.id), '[]'::jsonb)
    into v_rows
  from reel_private.after_request r
  where r.meeting_id = v_meeting.id
    and (r.decided_at is null or r.decided_at+interval '90 days'>clock_timestamp())
    and (r.requester_id = v_actor or r.recipient_id = v_actor)
    and not reel_private.formation_pair_blocked(
      r.requester_id, r.recipient_id);
  return jsonb_build_object('data', jsonb_build_object(
    'afterRequests', v_rows));
end $$;

CREATE OR REPLACE FUNCTION public.meeting_interest_send(p_application_id uuid, p_recipient_slot text, p_idempotency_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_recipient uuid;
declare v_interest reel_private.meeting_interest%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  v_recipient := reel_private.meeting_opponent_slot_account(
    v_meeting, v_actor, p_recipient_slot);
  perform reel_private.meeting_require_sender(v_actor);
  if reel_private.formation_pair_blocked(
       v_actor, v_recipient) then
    raise sqlstate 'PT409' using message = 'INTEREST_NOT_OPEN';
  end if;
  v_canonical := jsonb_build_array('meeting_interest_send',
    p_recipient_slot)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_interest_send', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then
    if not exists (select from reel_private.meeting_interest i where i.id=(v_replay->'data'->>'interestId')::uuid and coalesce(i.withdrawn_at,v_meeting.ends_at+interval '7 days')+interval '90 days'>clock_timestamp()) then
      raise sqlstate 'PT404' using message='RESOURCE_NOT_FOUND';
    end if;
    return v_replay;
  end if;
  if v_meeting.status = 'cancelled' then
    raise sqlstate 'PT409' using message = 'INTEREST_NOT_OPEN';
  end if;
  if not reel_private.meeting_interest_open(
       v_meeting, v_actor, v_recipient, clock_timestamp()) then
    raise sqlstate 'PT409' using message = 'INTEREST_NOT_OPEN';
  end if;
  insert into reel_private.meeting_interest(
      meeting_id, sender_id, recipient_id, status,
      idempotency_key)
    values (v_meeting.id, v_actor, v_recipient, 'sent',
            p_idempotency_key)
    on conflict (meeting_id, sender_id, recipient_id) do update
      set status = 'sent', withdrawn_at = null
      where reel_private.meeting_interest.status <> 'invalidated'
    returning * into v_interest;
  if v_interest.id is null then
    raise sqlstate 'PT409' using message = 'INTEREST_NOT_OPEN';
  end if;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'interestId', v_interest.id,
    'recipientRef', 'opponent_' || p_recipient_slot,
    'status', v_interest.status,
    'mutual', reel_private.meeting_mutual_interest(
      v_meeting.id, v_actor, v_recipient)));
  perform reel_private.receipt_store(
    v_actor, 'meeting_interest_send', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

CREATE OR REPLACE FUNCTION public.meeting_interest_withdraw(p_application_id uuid, p_recipient_slot text, p_idempotency_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_recipient uuid;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  v_recipient := reel_private.meeting_opponent_slot_account(
    v_meeting, v_actor, p_recipient_slot);
  if reel_private.formation_pair_blocked(
       v_actor, v_recipient) then
    raise sqlstate 'PT409' using message = 'INTEREST_NOT_OPEN';
  end if;
  v_canonical := jsonb_build_array('meeting_interest_withdraw',
    p_recipient_slot)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_interest_withdraw', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then
    if not exists (select from reel_private.meeting_interest i where i.meeting_id=v_meeting.id and i.sender_id=v_actor and i.recipient_id=v_recipient and coalesce(i.withdrawn_at,v_meeting.ends_at+interval '7 days')+interval '90 days'>clock_timestamp()) then
      raise sqlstate 'PT404' using message='RESOURCE_NOT_FOUND';
    end if;
    return v_replay;
  end if;
  update reel_private.meeting_interest
    set status = 'withdrawn',
        withdrawn_at = clock_timestamp()
  where meeting_id = v_meeting.id and sender_id = v_actor
    and recipient_id = v_recipient and status = 'sent';
  -- A pending after request needs mutual interest; losing it in
  -- either direction ends the request. An accepted Friendship is
  -- a separate lifecycle and is never ended here (Q30).
  update reel_private.after_request
    set status = 'withdrawn', decided_at = clock_timestamp()
  where meeting_id = v_meeting.id and status = 'requested'
    and ((requester_id = v_actor and recipient_id = v_recipient)
      or (requester_id = v_recipient
          and recipient_id = v_actor));
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'recipientRef', 'opponent_' || p_recipient_slot,
    'status', 'withdrawn',
    'mutual', reel_private.meeting_mutual_interest(
      v_meeting.id, v_actor, v_recipient)));
  perform reel_private.receipt_store(
    v_actor, 'meeting_interest_withdraw', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create or replace function public.meeting_after_request(
  p_application_id uuid, p_recipient_slot text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_recipient uuid;
declare v_request reel_private.after_request%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  v_recipient := reel_private.meeting_opponent_slot_account(
    v_meeting, v_actor, p_recipient_slot);
  perform reel_private.meeting_require_sender(v_actor);
  if reel_private.formation_pair_blocked(
       v_actor, v_recipient) then
    raise sqlstate 'PT409' using message = 'AFTER_NOT_ELIGIBLE';
  end if;
  v_canonical := jsonb_build_array('meeting_after_request',
    p_recipient_slot)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_after_request', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then
    if not exists (select from reel_private.after_request r where r.id=(v_replay->'data'->>'afterRequestId')::uuid and (r.decided_at is null or r.decided_at+interval '90 days'>clock_timestamp())) then
      raise sqlstate 'PT404' using message='RESOURCE_NOT_FOUND';
    end if;
    return v_replay;
  end if;
  if v_meeting.status = 'cancelled'
     or clock_timestamp() > v_meeting.ends_at
                              + interval '7 days'
     or not reel_private.meeting_mutual_interest(
          v_meeting.id, v_actor, v_recipient) then
    raise sqlstate 'PT409' using message = 'AFTER_NOT_ELIGIBLE';
  end if;
  select * into v_request from reel_private.after_request
    where meeting_id = v_meeting.id
      and ((requester_id = v_actor
            and recipient_id = v_recipient)
        or (requester_id = v_recipient
            and recipient_id = v_actor))
    for update;
  if found then
    -- One request per pair per meeting; a declined/expired
    -- request is not re-openable from the same meeting
    -- (P0-B 06 section 4.1 default), an accepted one is
    -- already a friendship.
    raise sqlstate 'PT409' using message = 'AFTER_NOT_ELIGIBLE';
  end if;
  insert into reel_private.after_request(
      meeting_id, requester_id, recipient_id, status,
      idempotency_key, expires_at)
    values (v_meeting.id, v_actor, v_recipient, 'requested',
            p_idempotency_key,
            v_meeting.ends_at + interval '7 days')
    returning * into v_request;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'afterRequestId', v_request.id,
    'recipientRef', 'opponent_' || p_recipient_slot,
    'status', v_request.status,
    'expiresAt', v_request.expires_at));
  perform reel_private.receipt_store(
    v_actor, 'meeting_after_request', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

CREATE OR REPLACE FUNCTION public.meeting_after_decide(p_application_id uuid, p_after_request_id uuid, p_decision text, p_idempotency_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_request reel_private.after_request%rowtype;
declare v_friendship reel_private.friendship%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_now timestamptz;
begin
  if p_application_id is null or p_after_request_id is null
     or p_idempotency_key is null or p_decision is null
     or p_decision not in ('accept', 'decline', 'withdraw') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  -- The decision clock is read after the Meeting lock so a
  -- request queued before expiry cannot accept after it.
  v_now := clock_timestamp();
  select * into v_request from reel_private.after_request
    where id = p_after_request_id
      and meeting_id = v_meeting.id
    for update;
  if not found
     or (v_request.requester_id <> v_actor
         and v_request.recipient_id <> v_actor)
     or (p_decision = 'withdraw'
         and v_request.requester_id <> v_actor)
     or (p_decision <> 'withdraw'
         and v_request.recipient_id <> v_actor) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if p_decision <> 'withdraw' then
    perform reel_private.meeting_require_sender(v_actor);
  end if;
  if reel_private.formation_pair_blocked(
       v_request.requester_id, v_request.recipient_id) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_canonical := jsonb_build_array('meeting_after_decide',
    p_after_request_id, p_decision)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_after_decide', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then
    if v_request.decided_at+interval '90 days'<=clock_timestamp() then
      raise sqlstate 'PT404' using message='RESOURCE_NOT_FOUND';
    end if;
    return v_replay;
  end if;
  if v_request.status <> 'requested' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if v_now > v_request.expires_at then
    update reel_private.after_request
      set status = 'expired', decided_at = v_now
    where id = v_request.id;
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if p_decision = 'withdraw' then
    update reel_private.after_request
      set status = 'withdrawn', decided_at = v_now
    where id = v_request.id returning * into v_request;
  else
    if p_decision = 'decline' then
      update reel_private.after_request
        set status = 'declined', decided_at = v_now
      where id = v_request.id returning * into v_request;
    else
      -- Accept revalidates eligibility at decision time: mutual
      -- interest must still hold, the Meeting must not be
      -- cancelled, and the requester must still be a normal
      -- account (a restriction after requesting blocks new
      -- formation; the refusal does not reveal the state).
      -- Decline/withdraw stay available regardless.
      if v_meeting.status = 'cancelled'
         or not reel_private.meeting_mutual_interest(
              v_meeting.id, v_request.requester_id,
              v_request.recipient_id)
         or not exists (
              select 1
                from reel_private.user_account u
                join reel_private.account_guard g
                  on g.principal_id = u.id
               where u.id = v_request.requester_id
                 and u.account_state = 'normal'
                 and not g.access_revoked) then
        raise sqlstate 'PT409' using message = 'INVALID_STATE';
      end if;
      update reel_private.after_request
        set status = 'accepted', decided_at = v_now
      where id = v_request.id returning * into v_request;
      insert into reel_private.friendship(
          account_low, account_high, source_meeting_id, status)
        values (
          least(v_request.requester_id, v_request.recipient_id),
          greatest(v_request.requester_id,
                   v_request.recipient_id),
          v_meeting.id, 'active')
        on conflict (account_low, account_high) do update
          set status = 'active', ended_at = null,
              ended_by = null, ended_reason = null,
              current_period_started_at = clock_timestamp()
        returning * into v_friendship;
    end if;
  end if;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'afterRequestId', v_request.id,
    'status', v_request.status,
    'friendshipId', v_friendship.id));
  perform reel_private.receipt_store(
    v_actor, 'meeting_after_decide', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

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
         or v_meeting.ends_at+interval '90 days'<=clock_timestamp()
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
        and m.ends_at+interval '97 days'>clock_timestamp()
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
        and (r.decided_at is null or r.decided_at+interval '90 days'>clock_timestamp())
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

alter table reel_private.retention_policy enable row level security;
alter table reel_private.legal_hold enable row level security;
alter table reel_private.retention_run enable row level security;
alter table reel_private.operator_receipt enable row level security;
alter table reel_private.media_retirement enable row level security;
revoke all on all tables in schema reel_private from public,anon,authenticated,service_role;
revoke execute on all functions in schema reel_private from public,anon,authenticated,service_role;
revoke execute on function public.worker_retention(integer,boolean),public.worker_media_claim(integer),
  public.worker_media_finish(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.worker_retention(integer,boolean),public.worker_media_claim(integer),
  public.worker_media_finish(uuid,uuid,text) to service_role;
notify pgrst,'reload schema';
