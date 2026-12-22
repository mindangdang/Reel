#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
# Refuse linked project and never forward arbitrary CLI arguments.
if [[ -e supabase/.temp/project-ref || -n "${SUPABASE_WORKDIR:-}" || -n "${DOCKER_HOST:-}" || -n "${DOCKER_CONTEXT:-}" || -n "${SUPABASE_STACK:-}" || -n "${SUPABASE_EXPERIMENTAL_STACK:-}" ]]; then
  echo "Refusing linked project" >&2; exit 1
fi
# Inspect context metadata locally; never operate on a TCP/SSH Docker host.
docker_endpoint=$(docker context inspect --format '{{.Endpoints.docker.Host}}')
if [[ "$docker_endpoint" != unix:///* ]]; then
  echo "Refusing non-local Docker endpoint" >&2; exit 1
fi
cli=(npm exec --offline --package=supabase@3.5.0 -- supabase --workdir "$PWD")
case "${1:-}" in
  start)
    # Local synthetic Edge secret only. The DB stores only its digest
    # verifier, configured by the invitation HTTP test fixture.
    generated_invitation_secret=0
    if [[ ! -f supabase/functions/.env ]]; then
      umask 077
      node -e "const c=require('node:crypto'),fs=require('node:fs');fs.writeFileSync('supabase/functions/.env','REEL_INVITATION_SECRET_KEY='+c.randomBytes(32).toString('hex')+'\n',{mode:0o600})"
      generated_invitation_secret=1
    elif ! grep -Eq '^REEL_INVITATION_SECRET_KEY=[0-9a-f]{64}$' supabase/functions/.env; then
      echo "Invalid local invitation secret file; remove it and restart the local stack" >&2; exit 1
    fi
    "${cli[@]}" start
    if [[ "$generated_invitation_secret" == 1 ]] && docker container inspect supabase_edge_runtime_reel-gate2a-foundation >/dev/null 2>&1; then
      docker restart supabase_edge_runtime_reel-gate2a-foundation >/dev/null
    fi
    ;;
  reset) "${cli[@]}" db reset --local ;;
  upgrade)
    "${cli[@]}" db reset --local --version 202612200001
    "${cli[@]}" migration up --local
    ;;
  upgrade-r1a)
    "${cli[@]}" db reset --local --version 202612200002
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.user_account') is not null")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into reel_private.account_guard(principal_id) values ('a1111111-1111-4111-8111-111111111111'); insert into reel_private.user_account(id) values ('a1111111-1111-4111-8111-111111111111')"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select count(*) from reel_private.user_account where id='a1111111-1111-4111-8111-111111111111' and not registration_complete")" == 1 ]] || exit 1
    ;;
  upgrade-r1b)
    "${cli[@]}" db reset --local --version 202612210003
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.profile') is not null")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into reel_private.account_guard(principal_id) values ('a2222222-2222-4222-8222-222222222222'); insert into reel_private.user_account(id) values ('a2222222-2222-4222-8222-222222222222'); insert into reel_private.profile(account_id,nickname,intro,region) values ('a2222222-2222-4222-8222-222222222222','upgrade','existing intro','마포구'); insert into reel_private.consent_record(account_id,policy_id,version,granted) values ('a2222222-2222-4222-8222-222222222222','terms','local-v1',true);"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select count(*) from reel_private.profile where account_id='a2222222-2222-4222-8222-222222222222' and nickname='upgrade' and candidate_photo_disclosure and declared_age is null")" == 1 ]] || exit 1
    [[ "$("${pg[@]}" -qAt -c "select count(*) from reel_private.consent_record where account_id='a2222222-2222-4222-8222-222222222222' and policy_id='terms' and granted")" == 1 ]] || exit 1
    [[ "$("${pg[@]}" -qAt -c "select count(*) from reel_private.policy_version where policy_id='disclosure' and active and required")" == 1 ]] || exit 1
    ;;
  upgrade-r2-foundation)
    # R1-B + Owner decisions (.004) is the immediate predecessor.
    "${cli[@]}" db reset --local --version 202612210004
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.deletion_request') is not null")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into reel_private.account_guard(principal_id,epoch) values ('a3333333-3333-4333-8333-333333333333',7); insert into reel_private.user_account(id) values ('a3333333-3333-4333-8333-333333333333'); insert into reel_private.outbox(id,event_type,aggregate_id,revision,recipient,recipient_epoch) values ('a4444444-4444-4444-8444-444444444444','upgrade','a5555555-5555-4555-8555-555555555555',2,'a3333333-3333-4333-8333-333333333333',7)"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select count(*) from reel_private.outbox where id='a4444444-4444-4444-8444-444444444444' and event_type='upgrade' and revision=2 and recipient_epoch=7 and fence is null and outcome is null and acked_at is null and attempts=0")" == 1 ]] || exit 1
    # Remove only the explicitly inserted disposable fixture to keep the
    # preexisting R1 suite's exact row-count assertions unchanged.
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "delete from reel_private.outbox where id='a4444444-4444-4444-8444-444444444444'; delete from reel_private.user_account where id='a3333333-3333-4333-8333-333333333333'; delete from reel_private.account_guard where principal_id='a3333333-3333-4333-8333-333333333333'"
    ;;
  upgrade-r2a)
    # R2-0 delivery/inbox (.006) is the immediate predecessor.
    "${cli[@]}" db reset --local --version 202612210006
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.invitation_delivery_intent') is not null")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into reel_private.account_guard(principal_id,epoch) values ('a6666666-6666-4666-8666-666666666666',3); insert into reel_private.user_account(id,registration_complete) values ('a6666666-6666-4666-8666-666666666666',true); insert into reel_private.invitation_token(invitation_id,issuer,digest,expires_at) values ('a7777777-7777-4777-8777-777777777777','a6666666-6666-4666-8666-666666666666',decode(repeat('11',32),'hex'),clock_timestamp()+interval '1 day'); insert into reel_private.outbox(id,event_type,aggregate_id,revision,recipient,recipient_epoch) values ('a8888888-8888-4888-8888-888888888888','formation.delivery.link_share','a7777777-7777-4777-8777-777777777777',1,'a6666666-6666-4666-8666-666666666666',3); insert into reel_private.invitation_delivery_intent(event_id,channel,recipient_ref,invitation_id,generation,expires_at,issuer,issuer_epoch) values ('a8888888-8888-4888-8888-888888888888','link_share','a7777777-7777-4777-8777-777777777777','a7777777-7777-4777-8777-777777777777',1,clock_timestamp()+interval '1 day','a6666666-6666-4666-8666-666666666666',3)"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select count(*) from reel_private.invitation_delivery_intent where event_id='a8888888-8888-4888-8888-888888888888' and attempt=1 and generation=1")" == 1 ]] || exit 1
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.invitation') is not null and to_regclass('reel_private.invite_acceptance') is not null")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "delete from reel_private.invitation_delivery_intent where event_id='a8888888-8888-4888-8888-888888888888'; delete from reel_private.outbox where id='a8888888-8888-4888-8888-888888888888'; delete from reel_private.invitation_token where invitation_id='a7777777-7777-4777-8777-777777777777'; delete from reel_private.user_account where id='a6666666-6666-4666-8666-666666666666'; delete from reel_private.account_guard where principal_id='a6666666-6666-4666-8666-666666666666'"
    ;;
  upgrade-r2b)
    # R2-A invitation review hardening (.008) is the immediate predecessor.
    # Seed a waiting acceptance, upgrade, prove TEAM-07 works on the
    # upgraded database, then remove only the disposable fixture.
    "${cli[@]}" db reset --local --version 202612210008
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.invite_acceptance') is not null and to_regclass('reel_private.team') is null")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into auth.users(id) values ('b3333333-3333-4333-8333-333333333333'),('b4444444-4444-4444-8444-444444444444'); insert into auth.sessions(id,user_id) values ('b5555555-5555-4555-8555-555555555555','b3333333-3333-4333-8333-333333333333'),('b6666666-6666-4666-8666-666666666666','b4444444-4444-4444-8444-444444444444'); insert into reel_private.account_guard(principal_id) values ('b1111111-1111-4111-8111-111111111111'),('b2222222-2222-4222-8222-222222222222'); insert into reel_private.user_account(id,registration_complete) values ('b1111111-1111-4111-8111-111111111111',true),('b2222222-2222-4222-8222-222222222222',true); insert into reel_private.auth_identity(auth_user_id,account_id) values ('b3333333-3333-4333-8333-333333333333','b1111111-1111-4111-8111-111111111111'),('b4444444-4444-4444-8444-444444444444','b2222222-2222-4222-8222-222222222222'); insert into reel_private.profile(account_id,nickname) values ('b1111111-1111-4111-8111-111111111111','upgrade-inviter'),('b2222222-2222-4222-8222-222222222222','upgrade-accepter'); insert into reel_private.invite_batch(id,inviter,kind) values ('b7777777-7777-4777-8777-777777777777','b1111111-1111-4111-8111-111111111111','link'); insert into reel_private.invitation_token(invitation_id,issuer,digest,expires_at) values ('b8888888-8888-4888-8888-888888888888','b1111111-1111-4111-8111-111111111111',decode(repeat('22',32),'hex'),clock_timestamp()+interval '1 day'); insert into reel_private.invitation(id,batch_id,inviter,kind,channel,state,expires_at) values ('b8888888-8888-4888-8888-888888888888','b7777777-7777-4777-8777-777777777777','b1111111-1111-4111-8111-111111111111','link','link_share','open',clock_timestamp()+interval '1 day'); insert into reel_private.invite_acceptance(id,batch_id,invitation_id,inviter,accepter,state,wait_expires_at) values ('b9999999-9999-4999-8999-999999999999','b7777777-7777-4777-8777-777777777777','b8888888-8888-4888-8888-888888888888','b1111111-1111-4111-8111-111111111111','b2222222-2222-4222-8222-222222222222','waiting',clock_timestamp()+interval '7 days'); update reel_private.invitation set state='accepted',acceptance_id='b9999999-9999-4999-8999-999999999999' where id='b8888888-8888-4888-8888-888888888888'"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.team') is not null and to_regprocedure('public.team_choose_teammate(uuid,uuid,uuid)') is not null and to_regprocedure('public.my_teams()') is not null and to_regprocedure('public.team_detail(uuid)') is not null and to_regprocedure('public.team_leave(uuid,uuid)') is not null")" == t ]] || exit 1
    [[ "$("${pg[@]}" -qAt -c "select count(*) from reel_private.invite_acceptance where id='b9999999-9999-4999-8999-999999999999' and state='waiting'")" == 1 ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -qAt -c "begin; set local role authenticated; do \$\$ begin perform set_config('request.jwt.claim.sub','b3333333-3333-4333-8333-333333333333',true); perform set_config('request.jwt.claim.role','authenticated',true); perform set_config('request.jwt.claims',jsonb_build_object('sub','b3333333-3333-4333-8333-333333333333','session_id','b5555555-5555-4555-8555-555555555555','role','authenticated','is_anonymous',false)::text,true); end \$\$; select public.team_choose_teammate('b7777777-7777-4777-8777-777777777777','b9999999-9999-4999-8999-999999999999','baaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'); commit;" >/dev/null
    [[ "$("${pg[@]}" -qAt -c "select count(*) from reel_private.team t join reel_private.formation_active_team_pair p on p.team_id=t.id join reel_private.invite_acceptance a on a.id=t.source_acceptance_id and a.state='selected' and a.selected_team_id=t.id where t.source_acceptance_id='b9999999-9999-4999-8999-999999999999' and t.state='active'")" == 1 ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "begin; delete from reel_private.local_inbox where recipient in ('b1111111-1111-4111-8111-111111111111','b2222222-2222-4222-8222-222222222222'); delete from reel_private.outbox where recipient in ('b1111111-1111-4111-8111-111111111111','b2222222-2222-4222-8222-222222222222'); delete from reel_private.receipt where principal_id='b1111111-1111-4111-8111-111111111111'; delete from reel_private.operation where operation_id='baaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'; delete from reel_private.formation_active_team_pair where account_low in ('b1111111-1111-4111-8111-111111111111','b2222222-2222-4222-8222-222222222222') or account_high in ('b1111111-1111-4111-8111-111111111111','b2222222-2222-4222-8222-222222222222'); update reel_private.invite_acceptance set state='not_selected', terminal_at=clock_timestamp(), selected_team_id=null where id='b9999999-9999-4999-8999-999999999999'; delete from reel_private.team where source_acceptance_id='b9999999-9999-4999-8999-999999999999'; update reel_private.invitation set acceptance_id=null where id='b8888888-8888-4888-8888-888888888888'; delete from reel_private.invite_acceptance where id='b9999999-9999-4999-8999-999999999999'; delete from reel_private.invitation where id='b8888888-8888-4888-8888-888888888888'; delete from reel_private.invitation_token where invitation_id='b8888888-8888-4888-8888-888888888888'; delete from reel_private.invite_batch where id='b7777777-7777-4777-8777-777777777777'; delete from reel_private.profile where account_id in ('b1111111-1111-4111-8111-111111111111','b2222222-2222-4222-8222-222222222222'); delete from reel_private.auth_identity where account_id in ('b1111111-1111-4111-8111-111111111111','b2222222-2222-4222-8222-222222222222'); delete from reel_private.user_account where id in ('b1111111-1111-4111-8111-111111111111','b2222222-2222-4222-8222-222222222222'); delete from reel_private.account_guard where principal_id in ('b1111111-1111-4111-8111-111111111111','b2222222-2222-4222-8222-222222222222'); delete from auth.sessions where id in ('b5555555-5555-4555-8555-555555555555','b6666666-6666-4666-8666-866666666666'); delete from auth.users where id in ('b3333333-3333-4333-8333-333333333333','b4444444-4444-4444-8444-444444444444'); commit;"
    ;;
  upgrade-r2c)
    # R2-B registry integrity (.010) is the immediate predecessor.
    # Seed an active Team at .010, upgrade, prove TEAM-11/COND writes
    # work on the pre-existing Team, then remove only the fixture.
    "${cli[@]}" db reset --local --version 202612220010
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.team') is not null and to_regclass('reel_private.team_condition_state') is null")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into auth.users(id) values ('c3333333-3333-4333-8333-333333333333'),('c4444444-4444-4444-8444-444444444444'); insert into auth.sessions(id,user_id) values ('c5555555-5555-4555-8555-555555555555','c3333333-3333-4333-8333-333333333333'),('c6666666-6666-4666-8666-666666666666','c4444444-4444-4444-8444-444444444444'); insert into reel_private.account_guard(principal_id) values ('c1111111-1111-4111-8111-111111111111'),('c2222222-2222-4222-8222-222222222222'); insert into reel_private.user_account(id,registration_complete) values ('c1111111-1111-4111-8111-111111111111',true),('c2222222-2222-4222-8222-222222222222',true); insert into reel_private.auth_identity(auth_user_id,account_id) values ('c3333333-3333-4333-8333-333333333333','c1111111-1111-4111-8111-111111111111'),('c4444444-4444-4444-8444-444444444444','c2222222-2222-4222-8222-222222222222'); insert into reel_private.profile(account_id,nickname) values ('c1111111-1111-4111-8111-111111111111','upgrade-cond-inviter'),('c2222222-2222-4222-8222-222222222222','upgrade-cond-accepter'); insert into reel_private.invite_batch(id,inviter,kind) values ('c7777777-7777-4777-8777-777777777777','c1111111-1111-4111-8111-111111111111','link'); insert into reel_private.invitation_token(invitation_id,issuer,digest,expires_at) values ('c8888888-8888-4888-8888-888888888888','c1111111-1111-4111-8111-111111111111',decode(repeat('33',32),'hex'),clock_timestamp()+interval '1 day'); insert into reel_private.invitation(id,batch_id,inviter,kind,channel,state,expires_at) values ('c8888888-8888-4888-8888-888888888888','c7777777-7777-4777-8777-777777777777','c1111111-1111-4111-8111-111111111111','link','link_share','open',clock_timestamp()+interval '1 day'); insert into reel_private.invite_acceptance(id,batch_id,invitation_id,inviter,accepter,state,wait_expires_at) values ('c9999999-9999-4999-8999-999999999999','c7777777-7777-4777-8777-777777777777','c8888888-8888-4888-8888-888888888888','c1111111-1111-4111-8111-111111111111','c2222222-2222-4222-8222-222222222222','waiting',clock_timestamp()+interval '7 days'); update reel_private.invitation set state='accepted',acceptance_id='c9999999-9999-4999-8999-999999999999' where id='c8888888-8888-4888-8888-888888888888'"
    actor_sql() {
      # $1 auth user, $2 session, $3 statement returning jsonb
      "${pg[@]}" -v ON_ERROR_STOP=1 -qAt -c "begin; set local role authenticated; do \$\$ begin perform set_config('request.jwt.claim.sub','$1',true); perform set_config('request.jwt.claim.role','authenticated',true); perform set_config('request.jwt.claims',jsonb_build_object('sub','$1','session_id','$2','role','authenticated','is_anonymous',false)::text,true); end \$\$; select $3; commit;"
    }
    team_id=$(actor_sql c3333333-3333-4333-8333-333333333333 c5555555-5555-4555-8555-555555555555 "public.team_choose_teammate('c7777777-7777-4777-8777-777777777777','c9999999-9999-4999-8999-999999999999','caaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')->'data'->'team'->>'teamId'")
    [[ "$team_id" =~ ^[0-9a-f-]{36}$ ]] || exit 1
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.team_profile') is not null and to_regclass('reel_private.team_condition_version') is not null and to_regprocedure('public.team_profile_save(uuid,text,text,bigint,uuid)') is not null and to_regprocedure('public.team_condition_save(uuid,bigint,jsonb,jsonb,text,boolean,uuid)') is not null and to_regprocedure('public.team_condition_get(uuid)') is not null and to_regprocedure('public.team_condition_decide(uuid,uuid,bigint,text,uuid)') is not null")" == t ]] || exit 1
    [[ "$("${pg[@]}" -qAt -c "select count(*) from reel_private.team where id='$team_id' and state='active'")" == 1 ]] || exit 1
    actor_sql c3333333-3333-4333-8333-333333333333 c5555555-5555-4555-8555-555555555555 "public.team_profile_save('$team_id','업그레이드팀',null,0,'cbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')" >/dev/null
    version_id=$(actor_sql c3333333-3333-4333-8333-333333333333 c5555555-5555-4555-8555-555555555555 "public.team_condition_save('$team_id',0,jsonb_build_object('timezone','Asia/Seoul','days',jsonb_build_array(jsonb_build_object('date',to_char((clock_timestamp() at time zone 'Asia/Seoul')::date+7,'YYYY-MM-DD'),'hourSlots',jsonb_build_array(18)))),'[\"카페\"]'::jsonb,'마포구',false,'cccccccc-cccc-4ccc-8ccc-cccccccccccc')->'data'->'condition'->>'conditionVersionId'")
    [[ "$version_id" =~ ^[0-9a-f-]{36}$ ]] || exit 1
    actor_sql c4444444-4444-4444-8444-444444444444 c6666666-6666-4666-8666-666666666666 "public.team_condition_decide('$team_id','$version_id',1,'approve','cddddddd-dddd-4ddd-8ddd-dddddddddddd')" >/dev/null
    [[ "$("${pg[@]}" -qAt -c "select count(*) from reel_private.team_condition_state where team_id='$team_id' and state='approved' and current_version=1")" == 1 ]] || exit 1
    actor_sql c3333333-3333-4333-8333-333333333333 c5555555-5555-4555-8555-555555555555 "public.team_leave('$team_id','ceeeeeee-eeee-4eee-8eee-eeeeeeeeeeee')" >/dev/null
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "begin; delete from reel_private.local_inbox where recipient in ('c1111111-1111-4111-8111-111111111111','c2222222-2222-4222-8222-222222222222'); delete from reel_private.outbox where recipient in ('c1111111-1111-4111-8111-111111111111','c2222222-2222-4222-8222-222222222222'); delete from reel_private.receipt where principal_id in ('c1111111-1111-4111-8111-111111111111','c2222222-2222-4222-8222-222222222222'); delete from reel_private.operation where operation_id in ('caaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','cbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','cccccccc-cccc-4ccc-8ccc-cccccccccccc','cddddddd-dddd-4ddd-8ddd-dddddddddddd','ceeeeeee-eeee-4eee-8eee-eeeeeeeeeeee'); delete from reel_private.team_condition_approval where team_id='$team_id'; delete from reel_private.team_condition_state where team_id='$team_id'; delete from reel_private.team_condition_version where team_id='$team_id'; delete from reel_private.team_profile where team_id='$team_id'; delete from reel_private.formation_active_team_pair where team_id='$team_id'; update reel_private.invite_acceptance set state='not_selected', terminal_at=clock_timestamp(), selected_team_id=null where id='c9999999-9999-4999-8999-999999999999'; delete from reel_private.team where id='$team_id'; update reel_private.invitation set acceptance_id=null where id='c8888888-8888-4888-8888-888888888888'; delete from reel_private.invite_acceptance where id='c9999999-9999-4999-8999-999999999999'; delete from reel_private.invitation where id='c8888888-8888-4888-8888-888888888888'; delete from reel_private.invitation_token where invitation_id='c8888888-8888-4888-8888-888888888888'; delete from reel_private.invite_batch where id='c7777777-7777-4777-8777-777777777777'; delete from reel_private.profile where account_id in ('c1111111-1111-4111-8111-111111111111','c2222222-2222-4222-8222-222222222222'); delete from reel_private.auth_identity where account_id in ('c1111111-1111-4111-8111-111111111111','c2222222-2222-4222-8222-222222222222'); delete from reel_private.user_account where id in ('c1111111-1111-4111-8111-111111111111','c2222222-2222-4222-8222-222222222222'); delete from reel_private.account_guard where principal_id in ('c1111111-1111-4111-8111-111111111111','c2222222-2222-4222-8222-222222222222'); delete from auth.sessions where id in ('c5555555-5555-4555-8555-555555555555','c6666666-6666-4666-8666-666666666666'); delete from auth.users where id in ('c3333333-3333-4333-8333-333333333333','c4444444-4444-4444-8444-444444444444'); commit;"
    ;;
  upgrade-r2d)
    # R2-C condition consistency (.012) is the immediate predecessor.
    # Seed an active Team with an approved condition at .012, upgrade,
    # prove the block cascade dissolves it while condition evidence is
    # preserved audit-only, then remove only the disposable fixture.
    "${cli[@]}" db reset --local --version 202612220012
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.team_condition_state') is not null and to_regclass('reel_private.safety_report') is null")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into auth.users(id) values ('d3333333-3333-4333-8333-333333333333'),('d4444444-4444-4444-8444-444444444444'); insert into auth.sessions(id,user_id) values ('d5555555-5555-4555-8555-555555555555','d3333333-3333-4333-8333-333333333333'),('d6666666-6666-4666-8666-666666666666','d4444444-4444-4444-8444-444444444444'); insert into reel_private.account_guard(principal_id) values ('d1111111-1111-4111-8111-111111111111'),('d2222222-2222-4222-8222-222222222222'); insert into reel_private.user_account(id,registration_complete) values ('d1111111-1111-4111-8111-111111111111',true),('d2222222-2222-4222-8222-222222222222',true); insert into reel_private.auth_identity(auth_user_id,account_id) values ('d3333333-3333-4333-8333-333333333333','d1111111-1111-4111-8111-111111111111'),('d4444444-4444-4444-8444-444444444444','d2222222-2222-4222-8222-222222222222'); insert into reel_private.profile(account_id,nickname) values ('d1111111-1111-4111-8111-111111111111','upgrade-safety-inviter'),('d2222222-2222-4222-8222-222222222222','upgrade-safety-accepter'); insert into reel_private.invite_batch(id,inviter,kind) values ('d7777777-7777-4777-8777-777777777777','d1111111-1111-4111-8111-111111111111','link'); insert into reel_private.invitation_token(invitation_id,issuer,digest,expires_at) values ('d8888888-8888-4888-8888-888888888888','d1111111-1111-4111-8111-111111111111',decode(repeat('44',32),'hex'),clock_timestamp()+interval '1 day'); insert into reel_private.invitation(id,batch_id,inviter,kind,channel,state,expires_at) values ('d8888888-8888-4888-8888-888888888888','d7777777-7777-4777-8777-777777777777','d1111111-1111-4111-8111-111111111111','link','link_share','open',clock_timestamp()+interval '1 day'); insert into reel_private.invite_acceptance(id,batch_id,invitation_id,inviter,accepter,state,wait_expires_at) values ('d9999999-9999-4999-8999-999999999999','d7777777-7777-4777-8777-777777777777','d8888888-8888-4888-8888-888888888888','d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222','waiting',clock_timestamp()+interval '7 days'); update reel_private.invitation set state='accepted',acceptance_id='d9999999-9999-4999-8999-999999999999' where id='d8888888-8888-4888-8888-888888888888'"
    actor_sql() {
      "${pg[@]}" -v ON_ERROR_STOP=1 -qAt -c "begin; set local role authenticated; do \$\$ begin perform set_config('request.jwt.claim.sub','$1',true); perform set_config('request.jwt.claim.role','authenticated',true); perform set_config('request.jwt.claims',jsonb_build_object('sub','$1','session_id','$2','role','authenticated','is_anonymous',false)::text,true); end \$\$; select $3; commit;"
    }
    team_id=$(actor_sql d3333333-3333-4333-8333-333333333333 d5555555-5555-4555-8555-555555555555 "public.team_choose_teammate('d7777777-7777-4777-8777-777777777777','d9999999-9999-4999-8999-999999999999','daaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')->'data'->'team'->>'teamId'")
    [[ "$team_id" =~ ^[0-9a-f-]{36}$ ]] || exit 1
    version_id=$(actor_sql d3333333-3333-4333-8333-333333333333 d5555555-5555-4555-8555-555555555555 "public.team_condition_save('$team_id',0,jsonb_build_object('timezone','Asia/Seoul','days',jsonb_build_array(jsonb_build_object('date',to_char((clock_timestamp() at time zone 'Asia/Seoul')::date+7,'YYYY-MM-DD'),'hourSlots',jsonb_build_array(18)))),'[\"카페\"]'::jsonb,'마포구',false,'dbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')->'data'->'condition'->>'conditionVersionId'")
    [[ "$version_id" =~ ^[0-9a-f-]{36}$ ]] || exit 1
    actor_sql d4444444-4444-4444-8444-444444444444 d6666666-6666-4666-8666-666666666666 "public.team_condition_decide('$team_id','$version_id',1,'approve','dccccccc-cccc-4ccc-8ccc-cccccccccccc')" >/dev/null
    # Pre-existing block row at .012: the .013 reconciliation itself
    # must dissolve the Team, not only a post-upgrade safety_block.
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into reel_private.formation_block(blocker,blocked) values ('d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222')"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.safety_report') is not null and to_regprocedure('public.safety_block(uuid,uuid)') is not null and to_regprocedure('public.safety_unblock(uuid,uuid)') is not null and to_regprocedure('public.safety_report_submit(uuid,text,jsonb,text,uuid)') is not null and to_regprocedure('public.safety_blocks_reports()') is not null")" == t ]] || exit 1
    [[ "$("${pg[@]}" -qAt -c "select count(*) from reel_private.team t where t.id='$team_id' and t.state='disbanded' and t.disband_reason='block_cascade' and not exists (select 1 from reel_private.formation_active_team_pair p where p.team_id=t.id) and exists (select 1 from reel_private.team_condition_state s where s.team_id=t.id and s.state='approved') and exists (select 1 from reel_private.invite_acceptance a where a.id='d9999999-9999-4999-8999-999999999999' and a.state='selected' and a.selected_team_id=t.id)")" == 1 ]] || exit 1
    actor_sql d3333333-3333-4333-8333-333333333333 d5555555-5555-4555-8555-555555555555 "public.safety_block('d2222222-2222-4222-8222-222222222222','dddddddd-dddd-4ddd-8ddd-dddddddddddd')" >/dev/null
    [[ "$("${pg[@]}" -qAt -c "select count(*) from reel_private.team t where t.id='$team_id' and t.state='disbanded' and t.disband_reason='block_cascade' and not exists (select 1 from reel_private.formation_active_team_pair p where p.team_id=t.id) and exists (select 1 from reel_private.team_condition_state s where s.team_id=t.id and s.state='approved') and exists (select 1 from reel_private.formation_block b where b.blocker='d1111111-1111-4111-8111-111111111111' and b.blocked='d2222222-2222-4222-8222-222222222222')")" == 1 ]] || exit 1
    actor_sql d3333333-3333-4333-8333-333333333333 d5555555-5555-4555-8555-555555555555 "public.safety_report_submit('d2222222-2222-4222-8222-222222222222','harassment',jsonb_build_object('team_id','$team_id'),null,'deeeeeee-eeee-4eee-8eee-eeeeeeeeeeee')" >/dev/null
    [[ "$("${pg[@]}" -qAt -c "select count(*) from reel_private.safety_report where reporter='d1111111-1111-4111-8111-111111111111' and target='d2222222-2222-4222-8222-222222222222' and state='submitted'")" == 1 ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "begin; delete from reel_private.local_inbox where recipient in ('d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222'); delete from reel_private.outbox where recipient in ('d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222'); delete from reel_private.receipt where principal_id in ('d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222'); delete from reel_private.operation where operation_id in ('daaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','dbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','dccccccc-cccc-4ccc-8ccc-cccccccccccc','dddddddd-dddd-4ddd-8ddd-dddddddddddd','deeeeeee-eeee-4eee-8eee-eeeeeeeeeeee'); delete from reel_private.safety_report where reporter='d1111111-1111-4111-8111-111111111111'; delete from reel_private.formation_block where blocker='d1111111-1111-4111-8111-111111111111'; delete from reel_private.team_condition_approval where team_id='$team_id'; delete from reel_private.team_condition_state where team_id='$team_id'; delete from reel_private.team_condition_version where team_id='$team_id'; delete from reel_private.team_profile where team_id='$team_id'; delete from reel_private.formation_active_team_pair where team_id='$team_id'; update reel_private.invite_acceptance set state='not_selected', terminal_at=clock_timestamp(), selected_team_id=null where id='d9999999-9999-4999-8999-999999999999'; delete from reel_private.team where id='$team_id'; update reel_private.invitation set acceptance_id=null where id='d8888888-8888-4888-8888-888888888888'; delete from reel_private.invite_acceptance where id='d9999999-9999-4999-8999-999999999999'; delete from reel_private.invitation where id='d8888888-8888-4888-8888-888888888888'; delete from reel_private.invitation_token where invitation_id='d8888888-8888-4888-8888-888888888888'; delete from reel_private.invite_batch where id='d7777777-7777-4777-8777-777777777777'; delete from reel_private.profile where account_id in ('d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222'); delete from reel_private.auth_identity where account_id in ('d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222'); delete from reel_private.user_account where id in ('d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222'); delete from reel_private.account_guard where principal_id in ('d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222'); delete from auth.sessions where id in ('d5555555-5555-4555-8555-555555555555','d6666666-6666-4666-8666-666666666666'); delete from auth.users where id in ('d3333333-3333-4333-8333-333333333333','d4444444-4444-4444-8444-444444444444'); commit;"
    ;;
  stop) "${cli[@]}" stop ;;
  test)
    # Fixed local host/port; no URL or remote credentials accepted.
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    # A local port alone is not authorization to write to an unrelated stack.
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.receipt') is not null")" == t ]] || { echo "Foundation marker missing" >&2; exit 1; }
    "${pg[@]}" -v ON_ERROR_STOP=1 -f tests/foundation.sql
    "${pg[@]}" -v ON_ERROR_STOP=1 -f tests/identity.sql
    node --test tests/shared.test.ts tests/png-validation.test.ts tests/pg-diagnostic.test.mjs tests/local-worker.test.mjs tests/invitation-worker.test.mjs
    node tests/http-smoke.mjs
    node tests/profile-http.mjs
    # Local test-only GUC defaults. The Supabase postgres application role
    # is not a superuser; log_parameter_max_length is SUSET. Do not grant
    # SET or superuser rights, and never change a linked/remote database.
    container=supabase_db_reel-gate2a-foundation
    [[ "$(docker inspect --format '{{index .Config.Labels "com.supabase.cli.project"}}' "$container")" == reel-gate2a-foundation ]] || { echo "Foundation container marker missing" >&2; exit 1; }
    [[ "$(docker port "$container" 5432/tcp)" =~ (^|:)55322($|[[:space:]]) ]] || { echo "Foundation container port mismatch" >&2; exit 1; }
    # Query context/SET privilege without any sensitive inputs, then let the
    # isolated container's admin set role+database defaults (not grants).
    "${pg[@]}" -v ON_ERROR_STOP=1 -qAt -c "select name,context,has_parameter_privilege(current_user,name,'SET') from pg_settings where name in ('log_parameter_max_length','log_parameter_max_length_on_error') order by name"
    [[ "$(docker exec "$container" psql -X -U supabase_admin -d postgres -v ON_ERROR_STOP=1 -qAt -c "select current_user='supabase_admin' and (select rolsuper from pg_roles where rolname=current_user) and to_regclass('reel_private.invitation_token') is not null")" == t ]] || { echo "Foundation admin marker missing" >&2; exit 1; }
    docker exec "$container" psql -X -U supabase_admin -d postgres -v ON_ERROR_STOP=1 -qAt -c "alter role postgres in database postgres set log_parameter_max_length=0; alter role postgres in database postgres set log_parameter_max_length_on_error=0; alter role authenticator in database postgres set log_parameter_max_length=0; alter role authenticator in database postgres set log_parameter_max_length_on_error=0; alter role authenticated in database postgres set log_parameter_max_length=0; alter role authenticated in database postgres set log_parameter_max_length_on_error=0; alter role anon in database postgres set log_parameter_max_length=0; alter role anon in database postgres set log_parameter_max_length_on_error=0; alter role service_role in database postgres set log_parameter_max_length=0; alter role service_role in database postgres set log_parameter_max_length_on_error=0"
    [[ "$("${pg[@]}" -qAt -c "select current_setting('log_parameter_max_length') || '|' || current_setting('log_parameter_max_length_on_error')")" == '0|0' ]] || { echo "Foundation logging protection missing" >&2; exit 1; }
    node tests/formation-db.mjs
    node tests/invitation-db.mjs
    node tests/invitation-http.mjs
    # team-http before team-db: team-db installs its own invitation secret
    # digest and leaves undrained delivery intents, which the HTTP suite
    # would otherwise have to drain with the Edge secret.
    node tests/team-http.mjs
    # team-condition-http with the HTTP suites for the same reason:
    # team-condition-db installs its own invitation secret digest.
    node tests/team-condition-http.mjs
    # safety-http with the HTTP suites for the same reason:
    # safety-db installs its own invitation secret digest.
    node tests/safety-http.mjs
    node tests/team-db.mjs
    node tests/team-condition-db.mjs
    node tests/safety-db.mjs
    ;;
  *) echo "Usage: bash infrastructure/foundation/local.sh {start|reset|upgrade|upgrade-r1a|upgrade-r1b|upgrade-r2-foundation|upgrade-r2a|upgrade-r2b|upgrade-r2c|upgrade-r2d|test|stop}" >&2; exit 2 ;;
esac

