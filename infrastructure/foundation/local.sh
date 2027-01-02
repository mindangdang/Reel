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
    actor_sql d3333333-3333-4333-8333-333333333333 d5555555-5555-4555-8555-555555555555 "public.safety_report_submit('d2222222-2222-4222-8222-222222222222','rude',jsonb_build_object('team_id','$team_id'),null,'deeeeeee-eeee-4eee-8eee-eeeeeeeeeeee')" >/dev/null
    [[ "$("${pg[@]}" -qAt -c "select count(*) from reel_private.safety_report where reporter='d1111111-1111-4111-8111-111111111111' and target='d2222222-2222-4222-8222-222222222222' and state='submitted'")" == 1 ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "begin; delete from reel_private.local_inbox where recipient in ('d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222'); delete from reel_private.outbox where recipient in ('d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222'); delete from reel_private.receipt where principal_id in ('d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222'); delete from reel_private.operation where operation_id in ('daaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','dbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','dccccccc-cccc-4ccc-8ccc-cccccccccccc','dddddddd-dddd-4ddd-8ddd-dddddddddddd','deeeeeee-eeee-4eee-8eee-eeeeeeeeeeee'); delete from reel_private.safety_report where reporter='d1111111-1111-4111-8111-111111111111'; delete from reel_private.formation_block where blocker='d1111111-1111-4111-8111-111111111111'; delete from reel_private.team_condition_approval where team_id='$team_id'; delete from reel_private.team_condition_state where team_id='$team_id'; delete from reel_private.team_condition_version where team_id='$team_id'; delete from reel_private.team_profile where team_id='$team_id'; delete from reel_private.formation_active_team_pair where team_id='$team_id'; update reel_private.invite_acceptance set state='not_selected', terminal_at=clock_timestamp(), selected_team_id=null where id='d9999999-9999-4999-8999-999999999999'; delete from reel_private.team where id='$team_id'; update reel_private.invitation set acceptance_id=null where id='d8888888-8888-4888-8888-888888888888'; delete from reel_private.invite_acceptance where id='d9999999-9999-4999-8999-999999999999'; delete from reel_private.invitation where id='d8888888-8888-4888-8888-888888888888'; delete from reel_private.invitation_token where invitation_id='d8888888-8888-4888-8888-888888888888'; delete from reel_private.invite_batch where id='d7777777-7777-4777-8777-777777777777'; delete from reel_private.profile where account_id in ('d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222'); delete from reel_private.auth_identity where account_id in ('d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222'); delete from reel_private.user_account where id in ('d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222'); delete from reel_private.account_guard where principal_id in ('d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222'); delete from auth.sessions where id in ('d5555555-5555-4555-8555-555555555555','d6666666-6666-4666-8666-666666666666'); delete from auth.users where id in ('d3333333-3333-4333-8333-333333333333','d4444444-4444-4444-8444-444444444444'); commit;"
    ;;
  upgrade-r2e0b)
    # R2-D safety review hardening (.014) is the immediate predecessor.
    # Seed two active Teams (one with an approved condition, one with a
    # pre-existing block row) and a restricted member at .014, upgrade,
    # prove relation authorization plus the Q6 safety exception on the
    # pre-existing rows, then remove only the disposable fixture.
    "${cli[@]}" db reset --local --version 202612220014
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.safety_report') is not null and to_regprocedure('public.safety_team_targets()') is null")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into auth.users(id) values ('e4444444-4444-4444-8444-444444444444'),('e5555555-5555-4555-8555-555555555555'),('e6666666-6666-4666-8666-666666666666'); insert into auth.sessions(id,user_id) values ('e7777777-7777-4777-8777-777777777777','e4444444-4444-4444-8444-444444444444'),('e8888888-8888-4888-8888-888888888888','e5555555-5555-4555-8555-555555555555'),('e9999999-9999-4999-8999-999999999999','e6666666-6666-4666-8666-666666666666'); insert into reel_private.account_guard(principal_id) values ('e1111111-1111-4111-8111-111111111111'),('e2222222-2222-4222-8222-222222222222'),('e3333333-3333-4333-8333-333333333333'); insert into reel_private.user_account(id,registration_complete) values ('e1111111-1111-4111-8111-111111111111',true),('e2222222-2222-4222-8222-222222222222',true),('e3333333-3333-4333-8333-333333333333',true); insert into reel_private.auth_identity(auth_user_id,account_id) values ('e4444444-4444-4444-8444-444444444444','e1111111-1111-4111-8111-111111111111'),('e5555555-5555-4555-8555-555555555555','e2222222-2222-4222-8222-222222222222'),('e6666666-6666-4666-8666-666666666666','e3333333-3333-4333-8333-333333333333'); insert into reel_private.profile(account_id,nickname) values ('e1111111-1111-4111-8111-111111111111','upgrade-hardening-r'),('e2222222-2222-4222-8222-222222222222','upgrade-hardening-b'),('e3333333-3333-4333-8333-333333333333','upgrade-hardening-c'); insert into reel_private.invite_batch(id,inviter,kind) values ('ea111111-1111-4111-8111-111111111111','e1111111-1111-4111-8111-111111111111','link'),('ea222222-2222-4222-8222-222222222222','e1111111-1111-4111-8111-111111111111','link'); insert into reel_private.invitation_token(invitation_id,issuer,digest,expires_at) values ('eb111111-1111-4111-8111-111111111111','e1111111-1111-4111-8111-111111111111',decode(repeat('51',32),'hex'),clock_timestamp()+interval '1 day'),('eb222222-2222-4222-8222-222222222222','e1111111-1111-4111-8111-111111111111',decode(repeat('52',32),'hex'),clock_timestamp()+interval '1 day'); insert into reel_private.invitation(id,batch_id,inviter,kind,channel,state,expires_at) values ('eb111111-1111-4111-8111-111111111111','ea111111-1111-4111-8111-111111111111','e1111111-1111-4111-8111-111111111111','link','link_share','open',clock_timestamp()+interval '1 day'),('eb222222-2222-4222-8222-222222222222','ea222222-2222-4222-8222-222222222222','e1111111-1111-4111-8111-111111111111','link','link_share','open',clock_timestamp()+interval '1 day'); insert into reel_private.invite_acceptance(id,batch_id,invitation_id,inviter,accepter,state,wait_expires_at) values ('ec111111-1111-4111-8111-111111111111','ea111111-1111-4111-8111-111111111111','eb111111-1111-4111-8111-111111111111','e1111111-1111-4111-8111-111111111111','e2222222-2222-4222-8222-222222222222','waiting',clock_timestamp()+interval '7 days'),('ec222222-2222-4222-8222-222222222222','ea222222-2222-4222-8222-222222222222','eb222222-2222-4222-8222-222222222222','e1111111-1111-4111-8111-111111111111','e3333333-3333-4333-8333-333333333333','waiting',clock_timestamp()+interval '7 days'); update reel_private.invitation set state='accepted',acceptance_id='ec111111-1111-4111-8111-111111111111' where id='eb111111-1111-4111-8111-111111111111'; update reel_private.invitation set state='accepted',acceptance_id='ec222222-2222-4222-8222-222222222222' where id='eb222222-2222-4222-8222-222222222222'"
    actor_sql() {
      "${pg[@]}" -v ON_ERROR_STOP=1 -qAt -c "begin; set local role authenticated; do \$\$ begin perform set_config('request.jwt.claim.sub','$1',true); perform set_config('request.jwt.claim.role','authenticated',true); perform set_config('request.jwt.claims',jsonb_build_object('sub','$1','session_id','$2','role','authenticated','is_anonymous',false)::text,true); end \$\$; select $3; commit;"
    }
    actor_denied() {
      # $1 auth user, $2 session, $3 expression, $4 sqlstate, $5 message
      "${pg[@]}" -v ON_ERROR_STOP=1 -qAt -c "begin; set local role authenticated; do \$\$ begin perform set_config('request.jwt.claim.sub','$1',true); perform set_config('request.jwt.claim.role','authenticated',true); perform set_config('request.jwt.claims',jsonb_build_object('sub','$1','session_id','$2','role','authenticated','is_anonymous',false)::text,true); begin perform $3; raise exception 'expected denial'; exception when sqlstate '$4' then if sqlerrm <> '$5' then raise; end if; end; end \$\$; commit;" >/dev/null
    }
    team1_id=$(actor_sql e4444444-4444-4444-8444-444444444444 e7777777-7777-4777-8777-777777777777 "public.team_choose_teammate('ea111111-1111-4111-8111-111111111111','ec111111-1111-4111-8111-111111111111','ed111111-1111-4111-8111-111111111111')->'data'->'team'->>'teamId'")
    [[ "$team1_id" =~ ^[0-9a-f-]{36}$ ]] || exit 1
    team2_id=$(actor_sql e4444444-4444-4444-8444-444444444444 e7777777-7777-4777-8777-777777777777 "public.team_choose_teammate('ea222222-2222-4222-8222-222222222222','ec222222-2222-4222-8222-222222222222','ed222222-2222-4222-8222-222222222222')->'data'->'team'->>'teamId'")
    [[ "$team2_id" =~ ^[0-9a-f-]{36}$ ]] || exit 1
    version_id=$(actor_sql e4444444-4444-4444-8444-444444444444 e7777777-7777-4777-8777-777777777777 "public.team_condition_save('$team1_id',0,jsonb_build_object('timezone','Asia/Seoul','days',jsonb_build_array(jsonb_build_object('date',to_char((clock_timestamp() at time zone 'Asia/Seoul')::date+7,'YYYY-MM-DD'),'hourSlots',jsonb_build_array(18)))),'[\"카페\"]'::jsonb,'마포구',false,'ed333333-3333-4333-8333-333333333333')->'data'->'condition'->>'conditionVersionId'")
    [[ "$version_id" =~ ^[0-9a-f-]{36}$ ]] || exit 1
    actor_sql e5555555-5555-4555-8555-555555555555 e8888888-8888-4888-8888-888888888888 "public.team_condition_decide('$team1_id','$version_id',1,'approve','ed444444-4444-4444-8444-444444444444')" >/dev/null
    # Pre-existing block row beside a still-active Team, and the actor
    # becomes restricted before the upgrade: .015 must preserve both
    # rows and let the restricted actor heal/leave through Q6 only.
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into reel_private.formation_block(blocker,blocked) values ('e1111111-1111-4111-8111-111111111111','e3333333-3333-4333-8333-333333333333'); update reel_private.user_account set account_state='restricted' where id='e1111111-1111-4111-8111-111111111111'"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select to_regprocedure('public.safety_team_targets()') is not null and (select count(*) from reel_private.team where id in ('$team1_id','$team2_id') and state='active')=2 and exists (select 1 from reel_private.formation_block where blocker='e1111111-1111-4111-8111-111111111111' and blocked='e3333333-3333-4333-8333-333333333333')")" == t ]] || exit 1
    targets=$(actor_sql e4444444-4444-4444-8444-444444444444 e7777777-7777-4777-8777-777777777777 "public.safety_team_targets()")
    [[ "$targets" == *"$team1_id"* && "$targets" == *"$team2_id"* && "$targets" == *'upgrade-hardening-b'* && "$targets" == *'upgrade-hardening-c'* && "$targets" != *'intro'* && "$targets" != *'photoRef'* && "$targets" != *'region'* ]] || exit 1
    actor_denied e4444444-4444-4444-8444-444444444444 e7777777-7777-4777-8777-777777777777 "public.my_teams()" PT403 ACCOUNT_RESTRICTED
    actor_sql e4444444-4444-4444-8444-444444444444 e7777777-7777-4777-8777-777777777777 "public.safety_report_submit('e2222222-2222-4222-8222-222222222222','rude',jsonb_build_object('team_id','$team1_id'),null,'ed555555-5555-4555-8555-555555555555')" >/dev/null
    actor_sql e4444444-4444-4444-8444-444444444444 e7777777-7777-4777-8777-777777777777 "public.safety_block('e2222222-2222-4222-8222-222222222222','ed666666-6666-4666-8666-666666666666')" >/dev/null
    [[ "$("${pg[@]}" -qAt -c "select count(*) from reel_private.team t where t.id='$team1_id' and t.state='disbanded' and t.disband_reason='block_cascade' and not exists (select 1 from reel_private.formation_active_team_pair p where p.team_id=t.id) and exists (select 1 from reel_private.team_condition_state s where s.team_id=t.id and s.state='approved') and exists (select 1 from reel_private.invite_acceptance a where a.id='ec111111-1111-4111-8111-111111111111' and a.state='selected' and a.selected_team_id=t.id)")" == 1 ]] || exit 1
    actor_sql e4444444-4444-4444-8444-444444444444 e7777777-7777-4777-8777-777777777777 "public.safety_block('e3333333-3333-4333-8333-333333333333','ed777777-7777-4777-8777-777777777777')" >/dev/null
    [[ "$("${pg[@]}" -qAt -c "select count(*) from reel_private.team t where t.id='$team2_id' and t.state='disbanded' and t.disband_reason='block_cascade' and not exists (select 1 from reel_private.formation_active_team_pair p where p.team_id=t.id)")" == 1 ]] || exit 1
    safety_list=$(actor_sql e4444444-4444-4444-8444-444444444444 e7777777-7777-4777-8777-777777777777 "public.safety_blocks_reports()")
    [[ "$safety_list" == *'e2222222-2222-4222-8222-222222222222'* && "$safety_list" == *'e3333333-3333-4333-8333-333333333333'* ]] || exit 1
    actor_sql e4444444-4444-4444-8444-444444444444 e7777777-7777-4777-8777-777777777777 "public.safety_unblock('e2222222-2222-4222-8222-222222222222','ed888888-8888-4888-8888-888888888888')" >/dev/null
    actor_denied e4444444-4444-4444-8444-444444444444 e7777777-7777-4777-8777-777777777777 "public.safety_block('e2222222-2222-4222-8222-222222222222','ed999999-9999-4999-8999-999999999999')" PT404 RESOURCE_NOT_FOUND
    actor_sql e4444444-4444-4444-8444-444444444444 e7777777-7777-4777-8777-777777777777 "public.team_leave('$team1_id','edaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')" >/dev/null
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "begin; delete from reel_private.local_inbox where recipient in ('e1111111-1111-4111-8111-111111111111','e2222222-2222-4222-8222-222222222222','e3333333-3333-4333-8333-333333333333'); delete from reel_private.outbox where recipient in ('e1111111-1111-4111-8111-111111111111','e2222222-2222-4222-8222-222222222222','e3333333-3333-4333-8333-333333333333'); delete from reel_private.receipt where principal_id in ('e1111111-1111-4111-8111-111111111111','e2222222-2222-4222-8222-222222222222','e3333333-3333-4333-8333-333333333333'); delete from reel_private.operation where operation_id in ('ed111111-1111-4111-8111-111111111111','ed222222-2222-4222-8222-222222222222','ed333333-3333-4333-8333-333333333333','ed444444-4444-4444-8444-444444444444','ed555555-5555-4555-8555-555555555555','ed666666-6666-4666-8666-666666666666','ed777777-7777-4777-8777-777777777777','ed888888-8888-4888-8888-888888888888','edaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'); delete from reel_private.safety_report where reporter='e1111111-1111-4111-8111-111111111111'; delete from reel_private.formation_block where blocker='e1111111-1111-4111-8111-111111111111'; delete from reel_private.team_condition_approval where team_id in ('$team1_id','$team2_id'); delete from reel_private.team_condition_state where team_id in ('$team1_id','$team2_id'); delete from reel_private.team_condition_version where team_id in ('$team1_id','$team2_id'); delete from reel_private.team_profile where team_id in ('$team1_id','$team2_id'); delete from reel_private.formation_active_team_pair where team_id in ('$team1_id','$team2_id'); update reel_private.invite_acceptance set state='not_selected', terminal_at=clock_timestamp(), selected_team_id=null where id in ('ec111111-1111-4111-8111-111111111111','ec222222-2222-4222-8222-222222222222'); delete from reel_private.team where id in ('$team1_id','$team2_id'); update reel_private.invitation set acceptance_id=null where id in ('eb111111-1111-4111-8111-111111111111','eb222222-2222-4222-8222-222222222222'); delete from reel_private.invite_acceptance where id in ('ec111111-1111-4111-8111-111111111111','ec222222-2222-4222-8222-222222222222'); delete from reel_private.invitation where id in ('eb111111-1111-4111-8111-111111111111','eb222222-2222-4222-8222-222222222222'); delete from reel_private.invitation_token where invitation_id in ('eb111111-1111-4111-8111-111111111111','eb222222-2222-4222-8222-222222222222'); delete from reel_private.invite_batch where id in ('ea111111-1111-4111-8111-111111111111','ea222222-2222-4222-8222-222222222222'); delete from reel_private.profile where account_id in ('e1111111-1111-4111-8111-111111111111','e2222222-2222-4222-8222-222222222222','e3333333-3333-4333-8333-333333333333'); delete from reel_private.auth_identity where account_id in ('e1111111-1111-4111-8111-111111111111','e2222222-2222-4222-8222-222222222222','e3333333-3333-4333-8333-333333333333'); delete from reel_private.user_account where id in ('e1111111-1111-4111-8111-111111111111','e2222222-2222-4222-8222-222222222222','e3333333-3333-4333-8333-333333333333'); delete from reel_private.account_guard where principal_id in ('e1111111-1111-4111-8111-111111111111','e2222222-2222-4222-8222-222222222222','e3333333-3333-4333-8333-333333333333'); delete from auth.sessions where id in ('e7777777-7777-4777-8777-777777777777','e8888888-8888-4888-8888-888888888888','e9999999-9999-4999-8999-999999999999'); delete from auth.users where id in ('e4444444-4444-4444-8444-444444444444','e5555555-5555-4555-8555-555555555555','e6666666-6666-4666-8666-666666666666'); commit;"
    ;;
  upgrade-waiting-recovery)
    # Formation client backend hardening (.015) is the immediate
    # predecessor. Seed a live selection wait at .015 (where the
    # accepter cannot rediscover it), upgrade, prove
    # invite_my_waiting restores it for the accepter only, then
    # remove only the disposable fixture.
    "${cli[@]}" db reset --local --version 202612220015
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    [[ "$("${pg[@]}" -qAt -c "select to_regprocedure('public.safety_team_targets()') is not null and to_regprocedure('public.invite_my_waiting()') is null")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into auth.users(id) values ('f3333333-3333-4333-8333-333333333333'),('f4444444-4444-4444-8444-444444444444'); insert into auth.sessions(id,user_id) values ('f5555555-5555-4555-8555-555555555555','f3333333-3333-4333-8333-333333333333'),('f6666666-6666-4666-8666-666666666666','f4444444-4444-4444-8444-444444444444'); insert into reel_private.account_guard(principal_id) values ('f1111111-1111-4111-8111-111111111111'),('f2222222-2222-4222-8222-222222222222'); insert into reel_private.user_account(id,registration_complete) values ('f1111111-1111-4111-8111-111111111111',true),('f2222222-2222-4222-8222-222222222222',true); insert into reel_private.auth_identity(auth_user_id,account_id) values ('f3333333-3333-4333-8333-333333333333','f1111111-1111-4111-8111-111111111111'),('f4444444-4444-4444-8444-444444444444','f2222222-2222-4222-8222-222222222222'); insert into reel_private.profile(account_id,nickname) values ('f1111111-1111-4111-8111-111111111111','upgrade-waiting-inviter'),('f2222222-2222-4222-8222-222222222222','upgrade-waiting-accepter'); insert into reel_private.invite_batch(id,inviter,kind) values ('f7777777-7777-4777-8777-777777777777','f1111111-1111-4111-8111-111111111111','link'); insert into reel_private.invitation_token(invitation_id,issuer,digest,expires_at) values ('f8888888-8888-4888-8888-888888888888','f1111111-1111-4111-8111-111111111111',decode(repeat('66',32),'hex'),clock_timestamp()+interval '1 day'); insert into reel_private.invitation(id,batch_id,inviter,kind,channel,state,expires_at) values ('f8888888-8888-4888-8888-888888888888','f7777777-7777-4777-8777-777777777777','f1111111-1111-4111-8111-111111111111','link','link_share','open',clock_timestamp()+interval '1 day'); insert into reel_private.invite_acceptance(id,batch_id,invitation_id,inviter,accepter,state,wait_expires_at) values ('f9999999-9999-4999-8999-999999999999','f7777777-7777-4777-8777-777777777777','f8888888-8888-4888-8888-888888888888','f1111111-1111-4111-8111-111111111111','f2222222-2222-4222-8222-222222222222','waiting',clock_timestamp()+interval '7 days'); update reel_private.invitation set state='accepted',acceptance_id='f9999999-9999-4999-8999-999999999999' where id='f8888888-8888-4888-8888-888888888888'"
    actor_sql() {
      "${pg[@]}" -v ON_ERROR_STOP=1 -qAt -c "begin; set local role authenticated; do \$\$ begin perform set_config('request.jwt.claim.sub','$1',true); perform set_config('request.jwt.claim.role','authenticated',true); perform set_config('request.jwt.claims',jsonb_build_object('sub','$1','session_id','$2','role','authenticated','is_anonymous',false)::text,true); end \$\$; select $3; commit;"
    }
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select to_regprocedure('public.invite_my_waiting()') is not null and has_function_privilege('authenticated','public.invite_my_waiting()','EXECUTE') and not has_function_privilege('anon','public.invite_my_waiting()','EXECUTE') and not has_function_privilege('service_role','public.invite_my_waiting()','EXECUTE')")" == t ]] || exit 1
    waiting=$(actor_sql f4444444-4444-4444-8444-444444444444 f6666666-6666-4666-8666-666666666666 "public.invite_my_waiting()")
    [[ "$waiting" == *'f9999999-9999-4999-8999-999999999999'* && "$waiting" == *'f7777777-7777-4777-8777-777777777777'* && "$waiting" == *'upgrade-waiting-inviter'* && "$waiting" != *'invitationId'* && "$waiting" != *'f8888888-8888-4888-8888-888888888888'* ]] || exit 1
    inviter_waiting=$(actor_sql f3333333-3333-4333-8333-333333333333 f5555555-5555-4555-8555-555555555555 "public.invite_my_waiting()")
    [[ "$inviter_waiting" != *'f9999999-9999-4999-8999-999999999999'* && "$inviter_waiting" == *'"acceptances": []'* ]] || exit 1
    [[ "$(actor_sql f4444444-4444-4444-8444-444444444444 f6666666-6666-4666-8666-666666666666 "public.my_teams()->'data'->>'waitingSelectionCount'")" == 1 ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "begin; update reel_private.invitation set state='open', acceptance_id=null where id='f8888888-8888-4888-8888-888888888888'; delete from reel_private.invite_acceptance where id='f9999999-9999-4999-8999-999999999999'; delete from reel_private.invitation where id='f8888888-8888-4888-8888-888888888888'; delete from reel_private.invitation_token where invitation_id='f8888888-8888-4888-8888-888888888888'; delete from reel_private.invite_batch where id='f7777777-7777-4777-8777-777777777777'; delete from reel_private.profile where account_id in ('f1111111-1111-4111-8111-111111111111','f2222222-2222-4222-8222-222222222222'); delete from reel_private.auth_identity where account_id in ('f1111111-1111-4111-8111-111111111111','f2222222-2222-4222-8222-222222222222'); delete from reel_private.user_account where id in ('f1111111-1111-4111-8111-111111111111','f2222222-2222-4222-8222-222222222222'); delete from reel_private.account_guard where principal_id in ('f1111111-1111-4111-8111-111111111111','f2222222-2222-4222-8222-222222222222'); delete from auth.sessions where id in ('f5555555-5555-4555-8555-555555555555','f6666666-6666-4666-8666-666666666666'); delete from auth.users where id in ('f3333333-3333-4333-8333-333333333333','f4444444-4444-4444-8444-444444444444'); commit;"
    ;;
  upgrade-sprint1-b1)
    # Sprint 1 B-1 adapter (.017) is the immediate successor of the
    # waiting-recovery baseline (.016). Seed a pre-.017 account pair
    # with a single active photo and a block row,
    # upgrade, prove the adapter defaults (fence 0, REAL sort 0),
    # trigger wiring and fail-closed Sprint 1 inbox kinds, then
    # remove only the disposable fixture.
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    "${cli[@]}" db reset --local --version 202612230016
    [[ "$("${pg[@]}" -qAt -c "select to_regprocedure('public.invite_my_waiting()') is not null and to_regclass('reel_private.account_fence') is null")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into reel_private.account_guard(principal_id) values ('a1111111-1111-4111-8111-111111111111'),('a2222222-2222-4222-8222-222222222222'); insert into reel_private.user_account(id,registration_complete,pass_status,face_status,verified_age,verified_gender) values ('a1111111-1111-4111-8111-111111111111',true,'verified','verified',25,'female'),('a2222222-2222-4222-8222-222222222222',true,'verified','verified',26,'male'); insert into reel_private.profile(account_id,nickname) values ('a1111111-1111-4111-8111-111111111111','upgrade-b1-a'),('a2222222-2222-4222-8222-222222222222','upgrade-b1-b'); insert into reel_private.consent_record(account_id,policy_id,version,granted) select a.id,p.policy_id,p.version,true from (values ('a1111111-1111-4111-8111-111111111111'::uuid),('a2222222-2222-4222-8222-222222222222'::uuid)) a(id) cross join reel_private.policy_version p where p.active and p.required; insert into storage.objects(id,bucket_id,name,version,metadata) values ('a3333333-3333-4333-8333-333333333333','reel-profile-photos','a1111111-1111-4111-8111-111111111111/a4444444-4444-4444-8444-444444444444.png','v1','{\"size\":128,\"mimetype\":\"image/png\"}'); insert into reel_private.media_asset(id,account_id,state,attested_object_id,attested_version,attested_size) values ('a4444444-4444-4444-8444-444444444444','a1111111-1111-4111-8111-111111111111','active','a3333333-3333-4333-8333-333333333333','v1',128); insert into reel_private.formation_block(blocker,blocked) values ('a1111111-1111-4111-8111-111111111111','a2222222-2222-4222-8222-222222222222')"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select coalesce((select fence_version from reel_private.account_fence where principal_id='a1111111-1111-4111-8111-111111111111'),0)=0 and (select photo_kind||':'||sort_order from reel_private.media_asset where id='a4444444-4444-4444-8444-444444444444')='REAL:0' and reel_private.discovery_eligible('a1111111-1111-4111-8111-111111111111') and reel_private.pp_c_error_code('PT409','RESERVATION_CONFLICT')='RESERVATION_CONFLICT'")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "delete from reel_private.formation_block where blocker='a1111111-1111-4111-8111-111111111111'"
    [[ "$("${pg[@]}" -qAt -c "select (select fence_version from reel_private.account_fence where principal_id='a1111111-1111-4111-8111-111111111111')=1 and (select fence_version from reel_private.account_fence where principal_id='a2222222-2222-4222-8222-222222222222')=1 and not reel_private.sprint1_inbox_relation('a1111111-1111-4111-8111-111111111111','application','a5555555-5555-4555-8555-555555555555',null)")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "begin; set local storage.allow_delete_query = 'true'; delete from reel_private.media_asset where account_id in ('a1111111-1111-4111-8111-111111111111','a2222222-2222-4222-8222-222222222222'); delete from storage.objects where id='a3333333-3333-4333-8333-333333333333'; delete from reel_private.consent_record where account_id in ('a1111111-1111-4111-8111-111111111111','a2222222-2222-4222-8222-222222222222'); delete from reel_private.profile where account_id in ('a1111111-1111-4111-8111-111111111111','a2222222-2222-4222-8222-222222222222'); delete from reel_private.user_account where id in ('a1111111-1111-4111-8111-111111111111','a2222222-2222-4222-8222-222222222222'); delete from reel_private.account_guard where principal_id in ('a1111111-1111-4111-8111-111111111111','a2222222-2222-4222-8222-222222222222'); commit;"
    ;;
  upgrade-sprint1-b2)
    # Sprint 1 B-2 Plan (.018) is the immediate successor of the B-1
    # adapter (.017). Seed a pre-.018 account pair, upgrade, prove the
    # Plan tables/catalog/RPCs exist with grants locked down, then
    # remove only the disposable fixture.
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    "${cli[@]}" db reset --local --version 202612250017
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.error_taxonomy') is not null and to_regclass('reel_private.plan') is null")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into reel_private.account_guard(principal_id) values ('b1111111-1111-4111-8111-111111111111'),('b2222222-2222-4222-8222-222222222222'); insert into reel_private.user_account(id,registration_complete) values ('b1111111-1111-4111-8111-111111111111',true),('b2222222-2222-4222-8222-222222222222',true)"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.plan') is not null and to_regclass('reel_private.plan_version') is not null and to_regclass('reel_private.plan_version_approval') is not null and (select count(*) from reel_private.activity_catalog where active)=12 and has_function_privilege('authenticated','public.plan_create(uuid,text[],timestamptz,timestamptz,text,boolean,jsonb,uuid)','EXECUTE') and not has_function_privilege('anon','public.plan_create(uuid,text[],timestamptz,timestamptz,text,boolean,jsonb,uuid)','EXECUTE') and not has_table_privilege('authenticated','reel_private.plan','SELECT')")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "begin; delete from reel_private.user_account where id in ('b1111111-1111-4111-8111-111111111111','b2222222-2222-4222-8222-222222222222'); delete from reel_private.account_guard where principal_id in ('b1111111-1111-4111-8111-111111111111','b2222222-2222-4222-8222-222222222222'); commit;"
    ;;
  upgrade-sprint1-b3)
    # Sprint 1 B-3 Discovery (.019) is the immediate successor of
    # the B-2 Plan backend (.018). Seed a pre-.019 account pair,
    # upgrade, prove the Discovery RPCs/cursor key exist with grants
    # locked down, then remove only the disposable fixture.
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    "${cli[@]}" db reset --local --version 202612250018
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.plan') is not null and to_regprocedure('public.discovery_list(uuid,text,integer,jsonb)') is null")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into reel_private.account_guard(principal_id) values ('c1111111-1111-4111-8111-111111111111'),('c2222222-2222-4222-8222-222222222222'); insert into reel_private.user_account(id,registration_complete) values ('c1111111-1111-4111-8111-111111111111',true),('c2222222-2222-4222-8222-222222222222',true)"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.discovery_config') is not null and (select count(*) from reel_private.discovery_config)=1 and has_function_privilege('authenticated','public.discovery_list(uuid,text,integer,jsonb)','EXECUTE') and has_function_privilege('authenticated','public.discovery_photo_access(uuid,uuid,uuid)','EXECUTE') and not has_function_privilege('anon','public.discovery_list(uuid,text,integer,jsonb)','EXECUTE') and not has_table_privilege('authenticated','reel_private.discovery_config','SELECT') and not has_table_privilege('service_role','reel_private.discovery_config','SELECT')")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "begin; delete from reel_private.user_account where id in ('c1111111-1111-4111-8111-111111111111','c2222222-2222-4222-8222-222222222222'); delete from reel_private.account_guard where principal_id in ('c1111111-1111-4111-8111-111111111111','c2222222-2222-4222-8222-222222222222'); commit;"
    ;;
  upgrade-sprint1-d1)
    # Sprint 1 D-1 Application/Consent (.020) is the immediate
    # successor of the B-3 Discovery backend (.019). Seed a pre-.020
    # account pair, upgrade, prove the Application tables/RPCs and
    # the TERMS_CHANGED taxonomy row exist with grants locked down,
    # then remove only the disposable fixture.
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    "${cli[@]}" db reset --local --version 202612250019
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.discovery_config') is not null and to_regclass('reel_private.application') is null")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into reel_private.account_guard(principal_id) values ('d1111111-1111-4111-8111-111111111111'),('d2222222-2222-4222-8222-222222222222'); insert into reel_private.user_account(id,registration_complete) values ('d1111111-1111-4111-8111-111111111111',true),('d2222222-2222-4222-8222-222222222222',true)"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.application') is not null and to_regclass('reel_private.application_consent') is not null and reel_private.pp_c_error_code('PT409','TERMS_CHANGED')='STATE_CONFLICT' and has_function_privilege('authenticated','public.application_create(uuid,uuid,text,uuid)','EXECUTE') and has_function_privilege('authenticated','public.application_consent_decide(uuid,text,text,uuid)','EXECUTE') and has_function_privilege('authenticated','public.application_photo_access(uuid,uuid)','EXECUTE') and not has_function_privilege('anon','public.application_create(uuid,uuid,text,uuid)','EXECUTE') and not has_table_privilege('authenticated','reel_private.application','SELECT') and not has_table_privilege('service_role','reel_private.application_consent','SELECT')")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "begin; delete from reel_private.user_account where id in ('d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222'); delete from reel_private.account_guard where principal_id in ('d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222'); commit;"
    ;;
  upgrade-sprint1-d2)
    # Sprint 1 D-2 Reservation/worker (.021) is the immediate
    # successor of the D-1 Application/Consent backend (.020).
    # Seed a pre-.021 account pair, upgrade, prove the reservation
    # tables, btree_gist EXCLUDE constraint and service-role-only
    # worker RPCs exist with grants locked down, then remove only
    # the disposable fixture. Hosted btree_gist availability stays
    # NOT_VERIFIED; this proves the local stack only.
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    "${cli[@]}" db reset --local --version 202612250020
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.application') is not null and to_regclass('reel_private.participant_reservation') is null")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into reel_private.account_guard(principal_id) values ('d3333333-3333-4333-8333-333333333333'),('d4444444-4444-4444-8444-444444444444'); insert into reel_private.user_account(id,registration_complete) values ('d3333333-3333-4333-8333-333333333333',true),('d4444444-4444-4444-8444-444444444444',true)"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.application_reservation') is not null and to_regclass('reel_private.participant_reservation') is not null and exists (select 1 from pg_extension where extname='btree_gist') and exists (select 1 from pg_constraint where conrelid='reel_private.participant_reservation'::regclass and contype='x') and has_function_privilege('service_role','public.reservation_worker_run(integer,text)','EXECUTE') and has_function_privilege('service_role','public.reservation_worker_process(uuid,text)','EXECUTE') and not has_function_privilege('authenticated','public.reservation_worker_run(integer,text)','EXECUTE') and not has_function_privilege('anon','public.reservation_worker_process(uuid,text)','EXECUTE') and not has_table_privilege('authenticated','reel_private.participant_reservation','SELECT') and not has_table_privilege('service_role','reel_private.application_reservation','SELECT')")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "begin; delete from reel_private.user_account where id in ('d3333333-3333-4333-8333-333333333333','d4444444-4444-4444-8444-444444444444'); delete from reel_private.account_guard where principal_id in ('d3333333-3333-4333-8333-333333333333','d4444444-4444-4444-8444-444444444444'); commit;"
    ;;
  upgrade-sprint1-hardening)
    # Sprint 1 hardening (.022) is the immediate successor of
    # the D-2 Reservation/worker backend (.021). Seed a pre-.022
    # account pair, upgrade, prove the worker attempt column,
    # envelope impls, quota select and counter prelock exist
    # with grants locked down, then remove only the fixture.
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    "${cli[@]}" db reset --local --version 202612250021
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.application_reservation') is not null and not exists (select 1 from information_schema.columns where table_schema='reel_private' and table_name='application' and column_name='last_worker_attempt_at')")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into reel_private.account_guard(principal_id) values ('e1111111-1111-4111-8111-111111111111'),('e2222222-2222-4222-8222-222222222222'); insert into reel_private.user_account(id,registration_complete) values ('e1111111-1111-4111-8111-111111111111',true),('e2222222-2222-4222-8222-222222222222',true)"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select exists (select 1 from information_schema.columns where table_schema='reel_private' and table_name='application' and column_name='last_worker_attempt_at') and to_regprocedure('reel_private.application_create_impl(uuid,uuid,uuid,uuid,uuid,text,uuid,text)') is not null and to_regprocedure('reel_private.application_consent_decide_impl(uuid,uuid,text,text,uuid,text,uuid)') is not null and to_regprocedure('reel_private.reservation_worker_select(integer,text,boolean)') is not null and to_regprocedure('reel_private.application_counter_prelock(uuid[])') is not null and has_function_privilege('authenticated','public.application_create(uuid,uuid,text,uuid)','EXECUTE') and has_function_privilege('service_role','public.reservation_worker_candidates(integer,text,integer)','EXECUTE') and not has_function_privilege('authenticated','public.reservation_worker_candidates(integer,text,integer)','EXECUTE') and not has_function_privilege('authenticated','reel_private.application_create_impl(uuid,uuid,uuid,uuid,uuid,text,uuid,text)','EXECUTE')")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "begin; delete from reel_private.user_account where id in ('e1111111-1111-4111-8111-111111111111','e2222222-2222-4222-8222-222222222222'); delete from reel_private.account_guard where principal_id in ('e1111111-1111-4111-8111-111111111111','e2222222-2222-4222-8222-222222222222'); commit;"
    ;;
  upgrade-sprint1-aud2)
    # Sprint 1 AUD2 hardening (.023) is the immediate successor
    # of the Sprint 1 hardening backend (.022). Seed a pre-.023
    # account pair, upgrade, prove the rotation sequence exists
    # with grants locked down and the rate-limit wrappers keep
    # their authenticated-only grants, then remove the fixture.
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    "${cli[@]}" db reset --local --version 202612260022
    [[ "$("${pg[@]}" -qAt -c "select to_regprocedure('reel_private.reservation_worker_select(integer,text,boolean)') is not null and to_regclass('reel_private.reservation_worker_rotation_seq') is null")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into reel_private.account_guard(principal_id) values ('f1111111-1111-4111-8111-111111111111'),('f2222222-2222-4222-8222-222222222222'); insert into reel_private.user_account(id,registration_complete) values ('f1111111-1111-4111-8111-111111111111',true),('f2222222-2222-4222-8222-222222222222',true)"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.reservation_worker_rotation_seq') is not null and (select count(*) from reel_private.user_account where id in ('f1111111-1111-4111-8111-111111111111','f2222222-2222-4222-8222-222222222222'))=2 and has_function_privilege('authenticated','public.application_create(uuid,uuid,text,uuid)','EXECUTE') and has_function_privilege('authenticated','public.application_consent_decide(uuid,text,text,uuid)','EXECUTE') and not has_sequence_privilege('authenticated','reel_private.reservation_worker_rotation_seq','USAGE') and not has_sequence_privilege('service_role','reel_private.reservation_worker_rotation_seq','USAGE') and not has_function_privilege('authenticated','reel_private.reservation_worker_select(integer,text,boolean)','EXECUTE')")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "begin; delete from reel_private.user_account where id in ('f1111111-1111-4111-8111-111111111111','f2222222-2222-4222-8222-222222222222'); delete from reel_private.account_guard where principal_id in ('f1111111-1111-4111-8111-111111111111','f2222222-2222-4222-8222-222222222222'); commit;"
    ;;
  upgrade-sprint2-payment)
    # Sprint 2 S2-A Payment Foundation (.024) is the immediate
    # successor of the Sprint 1 AUD2 hardening backend (.023).
    # Seed a pre-.024 account pair, upgrade, prove the payment
    # aggregates and RPC grants exist with the fake-only
    # provider check, then remove only the fixture.
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    "${cli[@]}" db reset --local --version 202612260023
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.application_reservation') is not null and to_regclass('reel_private.payment_obligation') is null")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into reel_private.account_guard(principal_id) values ('a1111111-1111-4111-8111-111111111111'),('a2222222-2222-4222-8222-222222222222'); insert into reel_private.user_account(id,registration_complete) values ('a1111111-1111-4111-8111-111111111111',true),('a2222222-2222-4222-8222-222222222222',true)"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.payment_obligation') is not null and to_regclass('reel_private.payment_intent') is not null and to_regclass('reel_private.provider_event_inbox') is not null and to_regclass('reel_private.payment_refund') is not null and to_regclass('reel_private.settlement_case') is not null and to_regclass('reel_private.reconciliation_case') is not null and (select count(*) from reel_private.user_account where id in ('a1111111-1111-4111-8111-111111111111','a2222222-2222-4222-8222-222222222222'))=2 and has_function_privilege('authenticated','public.payment_intent_create(uuid,uuid)','EXECUTE') and has_function_privilege('service_role','public.payment_provider_event_ingest(text,text,text,jsonb)','EXECUTE') and not has_function_privilege('authenticated','public.payment_provider_event_ingest(text,text,text,jsonb)','EXECUTE') and not has_function_privilege('authenticated','reel_private.payment_maybe_confirm(uuid)','EXECUTE')")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "begin; delete from reel_private.user_account where id in ('a1111111-1111-4111-8111-111111111111','a2222222-2222-4222-8222-222222222222'); delete from reel_private.account_guard where principal_id in ('a1111111-1111-4111-8111-111111111111','a2222222-2222-4222-8222-222222222222'); commit;"
    ;;
  upgrade-sprint2-meeting)
    # Sprint 2 S2-C/D Meeting Lifecycle (.025) is the immediate
    # successor of the S2-A payment foundation (.024). Seed a
    # pre-.025 account pair, upgrade, prove the meeting
    # aggregates and RPC grants exist with operator paths
    # service-only, then remove only the fixture.
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    "${cli[@]}" db reset --local --version 202612260024
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.payment_obligation') is not null and to_regclass('reel_private.meeting') is null")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into reel_private.account_guard(principal_id) values ('a1111111-1111-4111-8111-111111111111'),('a2222222-2222-4222-8222-222222222222'); insert into reel_private.user_account(id,registration_complete) values ('a1111111-1111-4111-8111-111111111111',true),('a2222222-2222-4222-8222-222222222222',true)"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.meeting') is not null and to_regclass('reel_private.meeting_question') is not null and to_regclass('reel_private.meeting_chat_message') is not null and to_regclass('reel_private.attendance_adjudication') is not null and to_regclass('reel_private.meeting_interest') is not null and to_regclass('reel_private.friendship') is not null and (select count(*) from reel_private.user_account where id in ('a1111111-1111-4111-8111-111111111111','a2222222-2222-4222-8222-222222222222'))=2 and has_function_privilege('authenticated','public.meeting_question_send(uuid,text,text,uuid)','EXECUTE') and has_function_privilege('service_role','public.meeting_worker_run(integer)','EXECUTE') and not has_function_privilege('authenticated','public.meeting_worker_run(integer)','EXECUTE') and not has_function_privilege('authenticated','reel_private.settlement_open(reel_private.meeting)','EXECUTE')")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "begin; delete from reel_private.user_account where id in ('a1111111-1111-4111-8111-111111111111','a2222222-2222-4222-8222-222222222222'); delete from reel_private.account_guard where principal_id in ('a1111111-1111-4111-8111-111111111111','a2222222-2222-4222-8222-222222222222'); commit;"
    ;;
  upgrade-sprint3-relationship)
    # Sprint 3 S3-B Relationship query/block (.027) adds
    # friendship_list/detail + slot/friendship block RPCs on
    # top of .025 (.026 is the parallel Codex lane; resetting
    # to .025 and migrating up applies whatever landed
    # between, and the asserts below only pin .027 surfaces).
    # Seed a pre-.027 account pair, upgrade, prove the RPC
    # grants exist authenticated-only, then remove the fixture.
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    "${cli[@]}" db reset --local --version 202612260025
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.friendship') is not null and to_regprocedure('public.friendship_list(integer)') is null")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into reel_private.account_guard(principal_id) values ('b1111111-1111-4111-8111-111111111111'),('b2222222-2222-4222-8222-222222222222'); insert into reel_private.user_account(id,registration_complete) values ('b1111111-1111-4111-8111-111111111111',true),('b2222222-2222-4222-8222-222222222222',true)"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select (select count(*) from reel_private.user_account where id in ('b1111111-1111-4111-8111-111111111111','b2222222-2222-4222-8222-222222222222'))=2 and has_function_privilege('authenticated','public.friendship_list(integer)','EXECUTE') and has_function_privilege('authenticated','public.friendship_detail(uuid)','EXECUTE') and has_function_privilege('authenticated','public.friendship_block(uuid,uuid)','EXECUTE') and has_function_privilege('authenticated','public.meeting_block_counterpart(uuid,text,uuid)','EXECUTE') and not has_function_privilege('anon','public.friendship_list(integer)','EXECUTE') and not has_function_privilege('service_role','public.friendship_block(uuid,uuid)','EXECUTE') and not has_function_privilege('authenticated','reel_private.friendship_dto(reel_private.friendship,uuid)','EXECUTE')")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "begin; delete from reel_private.user_account where id in ('b1111111-1111-4111-8111-111111111111','b2222222-2222-4222-8222-222222222222'); delete from reel_private.account_guard where principal_id in ('b1111111-1111-4111-8111-111111111111','b2222222-2222-4222-8222-222222222222'); commit;"
    ;;
  upgrade-receipt-replay)
    # Receipt-replay reauthorization (.030) redefines the
    # .025 relationship mutations so current block /
    # restriction / termination is checked before the stored
    # idempotency receipt is returned. Reset to .027 (the
    # predecessor on this branch; migrating up applies
    # whatever landed between, .028/.029 included), seed a
    # pre-.030 account pair, upgrade, prove the redefined
    # functions check the pair block before receipt_lookup
    # and stay authenticated-only, then remove the fixture.
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    "${cli[@]}" db reset --local --version 202612270027
    [[ "$("${pg[@]}" -qAt -c "select to_regprocedure('public.friendship_list(integer)') is not null and position('receipt_lookup' in pg_get_functiondef('public.meeting_interest_send(uuid,text,uuid)'::regprocedure)) < position('formation_pair_blocked' in pg_get_functiondef('public.meeting_interest_send(uuid,text,uuid)'::regprocedure))")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into reel_private.account_guard(principal_id) values ('c1111111-1111-4111-8111-111111111111'),('c2222222-2222-4222-8222-222222222222'); insert into reel_private.user_account(id,registration_complete) values ('c1111111-1111-4111-8111-111111111111',true),('c2222222-2222-4222-8222-222222222222',true)"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select (select count(*) from reel_private.user_account where id in ('c1111111-1111-4111-8111-111111111111','c2222222-2222-4222-8222-222222222222'))=2 and position('formation_pair_blocked' in pg_get_functiondef('public.meeting_interest_send(uuid,text,uuid)'::regprocedure)) < position('receipt_lookup' in pg_get_functiondef('public.meeting_interest_send(uuid,text,uuid)'::regprocedure)) and position('friendship_lock' in pg_get_functiondef('public.friendship_contact_consent(uuid,uuid)'::regprocedure)) < position('PT409' in pg_get_functiondef('public.friendship_contact_consent(uuid,uuid)'::regprocedure)) and position('receipt_lookup' in pg_get_functiondef('public.friendship_contact_consent(uuid,uuid)'::regprocedure)) = 0 and position('insert into reel_private.contact_exchange_consent' in pg_get_functiondef('public.friendship_contact_consent(uuid,uuid)'::regprocedure)) = 0 and has_function_privilege('authenticated','public.meeting_interest_send(uuid,text,uuid)','EXECUTE') and has_function_privilege('authenticated','public.friendship_chat_send(uuid,text,uuid)','EXECUTE') and not has_function_privilege('anon','public.meeting_interest_send(uuid,text,uuid)','EXECUTE') and not has_function_privilege('service_role','public.friendship_contact_consent(uuid,uuid)','EXECUTE')")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "begin; delete from reel_private.user_account where id in ('c1111111-1111-4111-8111-111111111111','c2222222-2222-4222-8222-222222222222'); delete from reel_private.account_guard where principal_id in ('c1111111-1111-4111-8111-111111111111','c2222222-2222-4222-8222-222222222222'); commit;"
    ;;
  upgrade-receipt-replay-group-media)
    # Receipt-replay reauthorization (.031) redefines the
    # .028 group/reunion and .029 media/answer mutations so
    # current restriction / left-member / pair-block is
    # checked before the stored idempotency receipt is
    # returned. Reset to .030 (the predecessor; migrating up
    # applies .031), seed a pre-.031 account pair, upgrade,
    # prove the redefined functions check authorization
    # before receipt_lookup and stay authenticated-only, then
    # remove the fixture.
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    "${cli[@]}" db reset --local --version 202612270030
    [[ "$("${pg[@]}" -qAt -c "select position('receipt_lookup(' in pg_get_functiondef('public.group_retention_vote(uuid,uuid,text,uuid)'::regprocedure)) < position('meeting_require_sender(v_actor)' in pg_get_functiondef('public.group_retention_vote(uuid,uuid,text,uuid)'::regprocedure)) and position('receipt_lookup(' in pg_get_functiondef('public.answer_media_reserve(uuid,uuid,uuid)'::regprocedure)) < position('meeting_require_sender(v_actor)' in pg_get_functiondef('public.answer_media_reserve(uuid,uuid,uuid)'::regprocedure))")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "insert into reel_private.account_guard(principal_id) values ('d1111111-1111-4111-8111-111111111111'),('d2222222-2222-4222-8222-222222222222'); insert into reel_private.user_account(id,registration_complete) values ('d1111111-1111-4111-8111-111111111111',true),('d2222222-2222-4222-8222-222222222222',true)"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -qAt -c "select (select count(*) from reel_private.user_account where id in ('d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222'))=2 and position('meeting_require_sender(v_actor)' in pg_get_functiondef('public.group_retention_vote(uuid,uuid,text,uuid)'::regprocedure)) < position('receipt_lookup(' in pg_get_functiondef('public.group_retention_vote(uuid,uuid,text,uuid)'::regprocedure)) and position('meeting_require_sender(v_actor)' in pg_get_functiondef('public.reunion_propose(uuid,timestamptz,timestamptz,text,boolean,text[],boolean,uuid)'::regprocedure)) < position('receipt_lookup(' in pg_get_functiondef('public.reunion_propose(uuid,timestamptz,timestamptz,text,boolean,text[],boolean,uuid)'::regprocedure)) and position('meeting_require_sender(v_actor)' in pg_get_functiondef('public.reunion_consent_decide(uuid,text,boolean,text,uuid)'::regprocedure)) < position('receipt_lookup(' in pg_get_functiondef('public.reunion_consent_decide(uuid,text,boolean,text,uuid)'::regprocedure)) and position('meeting_require_sender(v_actor)' in pg_get_functiondef('public.answer_media_reserve(uuid,uuid,uuid)'::regprocedure)) < position('receipt_lookup(' in pg_get_functiondef('public.answer_media_reserve(uuid,uuid,uuid)'::regprocedure)) and position('formation_pair_blocked(' in pg_get_functiondef('public.meeting_answer_send(uuid,uuid,text,text,text,uuid)'::regprocedure)) < position('receipt_lookup(' in pg_get_functiondef('public.meeting_answer_send(uuid,uuid,text,text,text,uuid)'::regprocedure)) and has_function_privilege('authenticated','public.group_retention_vote(uuid,uuid,text,uuid)','EXECUTE') and not has_function_privilege('anon','public.group_retention_vote(uuid,uuid,text,uuid)','EXECUTE') and has_function_privilege('authenticated','public.answer_media_reserve(uuid,uuid,uuid)','EXECUTE') and not has_function_privilege('anon','public.answer_media_reserve(uuid,uuid,uuid)','EXECUTE')")" == t ]] || exit 1
    "${pg[@]}" -v ON_ERROR_STOP=1 -c "begin; delete from reel_private.user_account where id in ('d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222'); delete from reel_private.account_guard where principal_id in ('d1111111-1111-4111-8111-111111111111','d2222222-2222-4222-8222-222222222222'); commit;"
    ;;
  upgrade-sprint35)
    # Carry a confirmed waiver and its meeting across the upgrade.
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres -v ON_ERROR_STOP=1 -qAt)
    "${cli[@]}" db reset --local --version 202612270031
    node tests/sprint3-journey-db.mjs --upgrade-from-031
    snapshot="select md5(string_agg(concat_ws(':', p.id, p.status, m.id, m.status,
      o.id, o.status, o.paid_at, o.refunded_at), ',' order by o.id))
      from reel_private.reunion_proposal p
      join reel_private.meeting m on m.reunion_proposal_id = p.id
      join reel_private.payment_obligation o on o.reunion_proposal_id = p.id
      where p.waiver_requested and p.status = 'confirmed'"
    before=$("${pg[@]}" -c "$snapshot")
    [[ -n "$before" ]]
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -c "$snapshot")" == "$before" ]]
    [[ "$("${pg[@]}" -c "select count(*) = 4 and bool_and(
      reel_private.reunion_payment_dto(p, o.account_id) #>> '{myObligation,status}' = 'waived'
      and not exists (select from reel_private.payment_intent i where i.obligation_id = o.id)
      and not exists (select from reel_private.provider_payment x where x.obligation_id = o.id)
      and not exists (select from reel_private.payment_refund r where r.obligation_id = o.id))
      from reel_private.reunion_proposal p join reel_private.payment_obligation o
        on o.reunion_proposal_id = p.id where p.waiver_requested and p.status = 'confirmed'")" == t ]]
    echo "PASS Sprint 3.5 .031 upgrade and existing waiver ledger"

    # The journey commits across connections and leaves accounts, ledger rows
    # and receipts. Isolate it only after verifying the upgraded ledger.
    # Keep the full suite on a forward upgrade from the same predecessor.
    "${cli[@]}" db reset --local --version 202612270031
    "${cli[@]}" migration up --local
    "${pg[@]}" -f tests/upgrade-sprint35-isolation.sql
    ;;
  upgrade-sprint4-b1)
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres -v ON_ERROR_STOP=1 -qAt)
    "${cli[@]}" db reset --local --version 202612280037
    "${pg[@]}" -c "insert into auth.users(id) values ('b1111111-1111-4111-8111-111111111111');
      insert into reel_private.account_guard(principal_id,epoch) values ('b2222222-2222-4222-8222-222222222222',7);
      insert into reel_private.user_account(id) values ('b2222222-2222-4222-8222-222222222222');
      insert into reel_private.auth_identity(auth_user_id,account_id)
        values ('b1111111-1111-4111-8111-111111111111','b2222222-2222-4222-8222-222222222222')"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -c "select count(*) from reel_private.auth_identity i
      join reel_private.account_guard g on g.principal_id=i.account_id
      where i.auth_user_id='b1111111-1111-4111-8111-111111111111' and g.epoch=7
      and not exists (select from reel_private.operator_account)
      and not exists (select from reel_private.operator_permission)
      and not exists (select from reel_private.audit_log)
      and to_regprocedure('public.meeting_settlement_review(uuid,uuid,text)') is null
      and to_regprocedure('public.payment_reconciliation_open(integer)') is null
      and not has_function_privilege('service_role','reel_private.meeting_settlement_review(uuid,uuid,text)','execute')")" == 1 ]]
    "${pg[@]}" -c "delete from reel_private.auth_identity where auth_user_id='b1111111-1111-4111-8111-111111111111';
      delete from reel_private.user_account where id='b2222222-2222-4222-8222-222222222222';
      delete from reel_private.account_guard where principal_id='b2222222-2222-4222-8222-222222222222';
      delete from auth.users where id='b1111111-1111-4111-8111-111111111111'"
    echo "PASS S4-B1 .037 to .038 identity preservation and closed operator surface"
    ;;
  upgrade-sprint4-b2)
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres -v ON_ERROR_STOP=1 -qAt)
    "${cli[@]}" db reset --local --version 202612290038
    node tests/sprint2-journey-db.mjs
    "${pg[@]}" -c "select public.payment_provider_event_ingest('fake', 'upgrade-unknown',
      'payment.approved', jsonb_build_object('intentId',gen_random_uuid()))" >/dev/null
    snapshot="select md5(string_agg(t.row_data, ',' order by t.row_data)) from (
      select to_jsonb(o)::text as row_data from reel_private.payment_obligation o
      union all select to_jsonb(i)::text from reel_private.payment_intent i
      union all select to_jsonb(p)::text from reel_private.provider_payment p
      union all select to_jsonb(r)::text from reel_private.payment_refund r
      union all select to_jsonb(l)::text from reel_private.settlement_line l
      union all select (to_jsonb(c) - 'revision' - 'overdue_acknowledged_at')::text from reel_private.settlement_case c
      union all select (to_jsonb(c) - 'revision')::text from reel_private.reconciliation_case c
    ) t"
    before=$("${pg[@]}" -c "$snapshot")
    [[ -n "$before" ]]
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -c "$snapshot")" == "$before" ]]
    [[ "$("${pg[@]}" -c "select exists (select from reel_private.settlement_case where revision=1)
      and exists (select from reel_private.reconciliation_case where event_id='upgrade-unknown'
        and status='open' and revision=1)
      and not exists (select from reel_private.operator_permission)
      and not exists (select from reel_private.audit_log)")" == t ]]
    echo "PASS S4-B2 .038 upgrade, financial history and disabled permissions"
    # .038-legal operator state (multiple roles, refund.record ceiling)
    # must fail the .040 preflight explicitly, without deleting state.
    # Owner resolution (revoke extra roles, remove the permission row)
    # then lets the same upgrade succeed.
    "${cli[@]}" db reset --local --version 202612290038
    "${pg[@]}" -c "insert into auth.users(id) values ('b1111111-1111-4111-8111-111111111111');
      insert into reel_private.operator_account(id, auth_user_id)
        values ('b2222222-2222-4222-8222-222222222222','b1111111-1111-4111-8111-111111111111');
      insert into reel_private.operator_role values
        ('b2222222-2222-4222-8222-222222222222','settlement_reviewer'),
        ('b2222222-2222-4222-8222-222222222222','finance_reconciler');
      insert into reel_private.operator_permission values ('finance_reconciler','refund.record')"
    if preflight_log=$("${cli[@]}" migration up --local 2>&1); then
      echo "S4-B2 preflight unexpectedly accepted .038-legal multi-role state" >&2; exit 1
    fi
    [[ "$preflight_log" == *'S4-B2 upgrade preflight: 1 operator(s) hold multiple roles and 1 refund.record permission row(s) exist'* ]] || {
      echo "S4-B2 preflight failure lacked the explicit resolution message with both counts" >&2; exit 1; }
    # The failed migration must roll back and delete nothing.
    [[ "$("${pg[@]}" -c "select count(*) from reel_private.operator_role
      where operator_id='b2222222-2222-4222-8222-222222222222'")" == 2 ]]
    [[ "$("${pg[@]}" -c "select count(*) from reel_private.operator_permission
      where action='refund.record'")" == 1 ]]
    [[ "$("${pg[@]}" -c "select to_regclass('reel_private.fault_proposal') is null")" == t ]]
    "${pg[@]}" -c "delete from reel_private.operator_role
        where operator_id='b2222222-2222-4222-8222-222222222222' and role_name='finance_reconciler';
      delete from reel_private.operator_permission where action='refund.record'"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -c "select count(*) from reel_private.operator_role
      where operator_id='b2222222-2222-4222-8222-222222222222'")" == 1 ]]
    [[ "$("${pg[@]}" -c "select count(*) from pg_constraint
      where conname in ('operator_single_role','no_manual_refund')")" == 2 ]]
    echo "PASS S4-B2 .040 preflight rejects multi-role/refund.record state until Owner resolution"
    # Isolate the committed fixture before the full suite.
    "${cli[@]}" db reset --local --version 202612290038
    "${cli[@]}" migration up --local
    ;;
  upgrade-sprint4-b3)
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres -v ON_ERROR_STOP=1 -qAt)
    "${cli[@]}" db reset --local --version 202612290040
    "${pg[@]}" -c "insert into reel_private.account_guard(principal_id) values ('c1111111-1111-4111-8111-111111111111'),('c2222222-2222-4222-8222-222222222222'); insert into reel_private.user_account(id,registration_complete) values ('c1111111-1111-4111-8111-111111111111',true),('c2222222-2222-4222-8222-222222222222',true); insert into reel_private.safety_report(id,reporter,target,reason_code,statement,state) values ('c3333333-3333-4333-8333-333333333333','c1111111-1111-4111-8111-111111111111','c2222222-2222-4222-8222-222222222222','harassment','pre-upgrade open report','submitted'),('c4444444-4444-4444-8444-444444444444','c2222222-2222-4222-8222-222222222222','c1111111-1111-4111-8111-111111111111','spam','pre-upgrade closed report','resolved')"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -c "select (select count(*) from reel_private.safety_report where id='c3333333-3333-4333-8333-333333333333' and state='submitted' and evidence_state='held' and revision=1 and assignee_operator_id is null) + (select count(*) from reel_private.safety_report where id='c4444444-4444-4444-8444-444444444444' and state='resolved' and evidence_state='released' and decided_by_operator_id is null) = 2 and not exists (select from reel_private.operator_permission) and not exists (select from reel_private.account_restriction) and to_regprocedure('public.ops_safety(uuid,jsonb)') is not null and to_regprocedure('public.ops_account(uuid,jsonb)') is not null and to_regprocedure('public.account_restriction_expire_due(integer)') is not null and has_function_privilege('service_role','public.account_restriction_expire_due(integer)','execute') and not has_function_privilege('authenticated','public.ops_safety(uuid,jsonb)','execute')")" == t ]] || exit 1
    echo "PASS S4-B3 .040 upgrade preserves reports and keeps permissions unseeded"
    ;;
  upgrade-sprint4-b4)
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres -v ON_ERROR_STOP=1 -qAt)
    "${cli[@]}" db reset --local --version 202612300043
    "${pg[@]}" -c "insert into reel_private.reconciliation_case(kind, dedupe_key)
        values ('unknown_approval', 'upgrade-b4-unknown');
      insert into reel_private.provider_event_inbox(
          provider, event_id, event_type, payload, payload_digest)
        values ('fake', 'upgrade-b4-event', 'payment.approved', '{}'::jsonb,
          extensions.digest('upgrade-b4', 'sha256'))"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -c "select to_regclass('reel_private.worker_heartbeat') is not null
      and not exists (select from reel_private.worker_heartbeat)
      and not exists (select from reel_private.operator_permission)
      and (public.lifecycle_worker_backlog()->'data'->'areas'->'reconciliation'->>'waiting')::int = 1
      and (public.lifecycle_worker_backlog()->'data'->'areas'->'providerEvents'->>'waiting')::int = 1
      and (public.lifecycle_worker_backlog()->'data'->'areas'->'accountRestrictionExpiry'->>'available')::boolean = true
      and (public.lifecycle_worker_backlog()->'data'->'areas'->'accountRestrictionExpiry'->>'waiting')::int = 0
      and (public.lifecycle_worker_backlog()->'data'->'areas'->'accountRestrictionExpiry'->>'overdue')::int = 0
      and has_function_privilege('service_role','public.worker_heartbeat_begin(text,text,uuid)','execute')
      and has_function_privilege('service_role','public.ops_worker_status(uuid,jsonb)','execute')
      and has_function_privilege('service_role','public.account_restriction_expire_due(integer)','execute')
      and not has_function_privilege('authenticated','public.ops_worker_status(uuid,jsonb)','execute')
      and not has_function_privilege('authenticated','public.account_restriction_expire_due(integer)','execute')")" == t ]]
    echo "PASS S4-B4 .043 upgrade, heartbeat/backlog surface, disabled permissions"
    # Isolate the committed fixture before the full suite.
    "${cli[@]}" db reset --local --version 202612300043
    "${cli[@]}" migration up --local
    ;;
  upgrade-p7-w1)
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres -v ON_ERROR_STOP=1 -qAt)
    "${cli[@]}" db reset --local --version 202612300046
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -c "select to_regprocedure('public.friendship_expire_due(integer)') is not null
      and has_function_privilege('service_role','public.friendship_expire_due(integer)','execute')
      and not has_function_privilege('authenticated','public.friendship_expire_due(integer)','execute')
      and not has_function_privilege('anon','public.friendship_expire_due(integer)','execute')
      and (select count(*) from information_schema.columns
             where table_schema='reel_private' and table_name='friendship'
               and column_name in ('current_period_started_at','ended_reason')) = 2
      and (public.lifecycle_worker_backlog()->'data'->'areas'->'friendshipExpiry'->>'available')::boolean = true
      and (public.lifecycle_worker_backlog()->'data'->'areas'->'friendshipExpiry'->>'waiting')::int = 0
      and (public.lifecycle_worker_backlog()->'data'->'areas'->'friendshipExpiry'->>'overdue')::int = 0
      and reel_private.worker_stages_valid(
            '{\"friendship_expiry\":{\"status\":\"succeeded\",\"counts\":{\"expired\":0}}}'::jsonb)
      and exists (select 1 from pg_trigger
             where tgname = 'formation_block_relationship_cascade'
               and not tgisinternal)
      and not exists (select from reel_private.operator_permission)")" == t ]]
    echo "PASS P7 W1 .046 upgrade, friendship expiry surface, OD-A12 block cascade, disabled permissions"
    "${cli[@]}" db reset --local --version 202612300046
    "${cli[@]}" migration up --local
    ;;
  upgrade-p7-w2)
    # P7 W1 domain closure (.047) is the immediate predecessor. Seed
    # pre-W2 legacy rows under the free-code contract (a report and an
    # active restriction whose 40-day expiry exceeds the new 30-day
    # fixed-term cap) with operator permissions unseeded, upgrade,
    # and prove the legacy rows are preserved as-is while the W2
    # operating-policy surface appears with permissions still off.
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres -v ON_ERROR_STOP=1 -qAt)
    "${cli[@]}" db reset --local --version 202701010047
    [[ "$("${pg[@]}" -c "select to_regclass('reel_private.account_action_proposal') is null
      and to_regprocedure('public.account_restriction_notice()') is null
      and not exists (select from reel_private.operator_permission)")" == t ]]
    "${pg[@]}" -c "insert into auth.users(id) values ('d9111111-1111-4111-8111-111111111111');
      insert into reel_private.operator_account(id, auth_user_id)
        values ('d9222222-2222-4222-8222-222222222222','d9111111-1111-4111-8111-111111111111');
      insert into reel_private.account_guard(principal_id)
        values ('d9333333-3333-4333-8333-333333333333'),('d9444444-4444-4444-8444-444444444444');
      insert into reel_private.user_account(id,registration_complete,account_state)
        values ('d9333333-3333-4333-8333-333333333333',true,'normal'),
               ('d9444444-4444-4444-8444-444444444444',true,'restricted');
      insert into reel_private.safety_report(id,reporter,target,reason_code,statement,state)
        values ('d9555555-5555-4555-8555-555555555555','d9333333-3333-4333-8333-333333333333','d9444444-4444-4444-8444-444444444444','legacy_free_code','pre-upgrade legacy report','submitted');
      insert into reel_private.account_restriction(id,account_id,related_report_id,reason_code,restricted_by_operator_id,expires_at)
        values ('d9666666-6666-4666-8666-666666666666','d9444444-4444-4444-8444-444444444444','d9555555-5555-4555-8555-555555555555','legacy_policy_code','d9222222-2222-4222-8222-222222222222',clock_timestamp() + interval '40 days')"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -c "select
      exists (select from reel_private.safety_report
        where id='d9555555-5555-4555-8555-555555555555'
          and reason_code='legacy_free_code' and state='submitted'
          and urgency='normal' and first_reviewed_at is null)
      and exists (select from reel_private.account_restriction
        where id='d9666666-6666-4666-8666-666666666666'
          and reason_code='legacy_policy_code' and level is null
          and reason_detail is null and notified_at is null
          and state='active'
          and expires_at > restricted_at + interval '30 days')
      and to_regclass('reel_private.account_action_policy') is not null
      and to_regclass('reel_private.account_action_proposal') is not null
      and to_regclass('reel_private.account_restriction_appeal') is not null
      and (select count(*) from reel_private.account_action_policy) = 1
      and to_regprocedure('public.ops_safety(uuid,jsonb)') is not null
      and to_regprocedure('public.ops_account(uuid,jsonb)') is not null
      and to_regprocedure('public.ops_finance(uuid,jsonb)') is not null
      and to_regprocedure('public.account_restriction_notice()') is not null
      and not exists (select from reel_private.operator_permission)
      and jsonb_typeof(public.lifecycle_worker_backlog()->'data'->'areas'->'reportReview'->'overdue') = 'number'
      and (public.lifecycle_worker_backlog()->'data'->'areas'->'reportReview'->>'waiting')::int >= 1
      and has_function_privilege('authenticated','public.account_restriction_notice()','execute')
      and not has_function_privilege('anon','public.account_restriction_notice()','execute')
      and not has_function_privilege('service_role','public.account_restriction_notice()','execute')")" == t ]]
    echo "PASS P7 W2 .047 upgrade, legacy report/restriction preserved, operating-policy surface, disabled permissions"
    # Isolate the committed fixture before the full suite.
    "${cli[@]}" db reset --local --version 202701010047
    "${cli[@]}" migration up --local
    ;;
  upgrade-p7-w3)
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres -v ON_ERROR_STOP=1 -qAt)
    "${cli[@]}" db reset --local --version 202701010048
    "${pg[@]}" -c "insert into auth.users(id) values ('d9111111-1111-4111-8111-111111111111');
      insert into reel_private.operator_account(id, auth_user_id)
        values ('d9222222-2222-4222-8222-222222222222','d9111111-1111-4111-8111-111111111111');
      insert into reel_private.account_guard(principal_id)
        values ('d9333333-3333-4333-8333-333333333333'),('d9444444-4444-4444-8444-444444444444');
      insert into reel_private.user_account(id,registration_complete,account_state)
        values ('d9333333-3333-4333-8333-333333333333',true,'normal'),
               ('d9444444-4444-4444-8444-444444444444',true,'restricted');
      insert into reel_private.safety_report(id,reporter,target,reason_code,statement,state)
        values ('d9555555-5555-4555-8555-555555555555','d9333333-3333-4333-8333-333333333333','d9444444-4444-4444-8444-444444444444','rude','pre-upgrade legacy report','submitted');
      insert into reel_private.account_restriction(id,account_id,related_report_id,reason_code,level,restricted_by_operator_id,expires_at)
        values ('d9666666-6666-4666-8666-666666666666','d9444444-4444-4444-8444-444444444444','d9555555-5555-4555-8555-555555555555','harassment','days_7','d9222222-2222-4222-8222-222222222222',clock_timestamp() + interval '7 days')"
    "${pg[@]}" -c "select reel_private.outbox_enqueue('safety.restriction.noticed',
      'd9666666-6666-4666-8666-666666666666',1,'d9444444-4444-4444-8444-444444444444')"
    "${cli[@]}" migration up --local
    [[ "$("${pg[@]}" -c "select
      exists (select from reel_private.local_inbox where destination_kind='restriction'
        and destination_id='d9666666-6666-4666-8666-666666666666')
      and exists (select from reel_private.safety_report where id='d9555555-5555-4555-8555-555555555555'
        and statement='pre-upgrade legacy report')
      and not exists (select from reel_private.operator_permission)
      and exists (select from reel_private.retention_policy where not purge_enabled and not media_enabled)
      and (public.worker_retention(5,false)->'data'->>'dryRun')::boolean")" == t ]]
    echo "PASS P7 W3 .048 upgrade, existing restriction notice, evidence and disabled deletion"
    "${cli[@]}" db reset --local --version 202701010048
    "${cli[@]}" migration up --local
    ;;
  upgrade-formation-all)
    # Every Formation direct upgrade in predecessor order. Each step
    # resets to its immediate predecessor version (isolation from the
    # previous step's data), seeds pre-existing rows, migrates to
    # latest, asserts its step invariants and isolates its fixture.
    # The full suite runs once after the final step (the
    # workflow also runs it on the clean install and the early
    # upgrades): re-running it after every step made the chain exceed
    # the CI job timeout as steps accumulated, and each step's reset
    # already isolates it from the previous step's cleanup. `set -e`
    # stops at the first failing step and propagates its exit code.
    for step in upgrade-r2a upgrade-r2b upgrade-r2c upgrade-r2d upgrade-r2e0b upgrade-waiting-recovery upgrade-sprint1-b1 upgrade-sprint1-b2 upgrade-sprint1-b3 upgrade-sprint1-d1 upgrade-sprint1-d2 upgrade-sprint1-hardening upgrade-sprint1-aud2 upgrade-sprint2-payment upgrade-sprint2-meeting upgrade-sprint3-relationship upgrade-receipt-replay upgrade-receipt-replay-group-media upgrade-sprint35 upgrade-sprint4-b1 upgrade-sprint4-b2 upgrade-sprint4-b3 upgrade-sprint4-b4 upgrade-p7-w1 upgrade-p7-w2 upgrade-p7-w3; do
      echo "=== formation upgrade: $step ==="
      bash "$PWD/local.sh" "$step"
      echo "=== formation upgrade PASS: $step ==="
    done
    echo "=== formation upgrade full suite after final step ==="
    bash "$PWD/local.sh" test
    echo "formation upgrades PASS (26/26)"
    ;;
  stop) "${cli[@]}" stop ;;
  test)
    # Fixed local host/port; no URL or remote credentials accepted.
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    # A local port alone is not authorization to write to an unrelated stack.
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.receipt') is not null")" == t ]] || { echo "Foundation marker missing" >&2; exit 1; }
    "${pg[@]}" -v ON_ERROR_STOP=1 -f tests/foundation.sql
    "${pg[@]}" -v ON_ERROR_STOP=1 -f tests/identity.sql
    node --test tests/w3.test.mjs tests/shared.test.ts tests/png-validation.test.ts tests/answer-media-auth.test.ts tests/pg-diagnostic.test.mjs tests/local-worker.test.mjs tests/invitation-worker.test.mjs tests/reservation-worker.test.mjs tests/payment-provider.test.mjs tests/worker-heartbeat.test.mjs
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
    # R2-F HTTP journeys (F-03/F-04/F-11/F-12/F-19/F-22, waiting
    # recovery) with the HTTP suites for the same secret-digest reason.
    node tests/formation-e2e-http.mjs
    # Sprint 1 HTTP journey with the HTTP suites for the same
    # secret-digest reason: it installs the Edge invitation secret
    # digest, drains the invitation worker, and restores the rate
    # config, so it must run before the DB suites below that
    # install their own digest and well before sprint1-journey-db
    # (which replaces the digest, runs the global reservation
    # worker, and stays last).
    node tests/sprint1-http.mjs
    node tests/sprint2-journey-http.mjs
    node tests/sprint3-journey-http.mjs
    node tests/team-db.mjs
    node tests/team-condition-db.mjs
    node tests/safety-db.mjs
    # Sprint 1 B-1 adapter (.017) last: its fixtures must not disturb
    # earlier suites' row-count assertions.
    node tests/sprint1-b1-db.mjs
    # Sprint 1 B-2 Plan (.018) after B-1 for the same fixture reason.
    node tests/plan-db.mjs
    # Sprint 1 B-3 Discovery (.019) after B-2 for the same reason.
    node tests/discovery-db.mjs
    # Sprint 1 D-1 Application/Consent (.020) after B-3 for the
    # same fixture reason.
    node tests/application-db.mjs
    # Sprint 1 D-2 Reservation/worker (.021) after D-1 for the
    # same fixture reason.
    node tests/reservation-db.mjs
    # Sprint 1 hardening (.022/.023) after D-2 for the same fixture
    # reason; it drains pre-existing worker phases, restores
    # the rate config it narrows, and stays before journey-db.
    node tests/hardening-db.mjs
    # Sprint 2 S2-A Payment Foundation (.024) after hardening
    # for the same fixture reason; it confirms and cancels its
    # own meetings and drains its own refund claims.
    node tests/payment-db.mjs
    # Sprint 2 S2-C/D Meeting Lifecycle (.025) after payment
    # for the same fixture reason; it confirms, completes and
    # settles its own meetings and drains its own refunds.
    node tests/meeting-db.mjs
    # Sprint 3 S3-B Relationship query/block (.027) plus
    # receipt-replay reauthorization (.030) after meeting-db
    # for the same fixture reason; it builds its own
    # confirmed meetings and Friendships.
    node tests/relationship-db.mjs
    # Sprint 3 S3-C Group/Reunion (.028) plus receipt-replay
    # reauthorization (.031) after relationship for the
    # same fixture reason; it retains/dissolves its own Groups
    # and confirms waived/paid reunion meetings.
    node tests/group-reunion-db.mjs
    # Sprint 3 S3-E Media/Inbox (.029) plus receipt-replay
    # reauthorization (.031) after group-reunion for
    # the same fixture reason; answer-media authorization
    # matrix + inbox kind mapping/payload hygiene.
    node tests/media-inbox-db.mjs
    # Sprint 1 S1-F integration journey after D-2 for the same
    # fixture reason; RPC journey signup-to-tentative-reservation.
    # It replaces the invitation secret digest and runs the global
    # reservation worker, so it stays after the DB suites.
    node tests/sprint1-journey-db.mjs
    # Sprint 2 S2-F integration journey last: signup-to-settlement
    # over .017-.025 plus expiry/duplicate/outsider/block
    # negatives. It replaces the invitation secret digest again
    # and runs the global meeting/reservation workers.
    node tests/sprint2-journey-db.mjs
    # Sprint 3 S3-F integration journey last: confirmed
    # meeting -> interest/after/friendship -> group
    # retention -> reunion waiver, plus independence and
    # block/restriction cascades over .025+.027+.028+.029
    # plus receipt-replay reauthorization (.030/.031).
    node tests/sprint3-journey-db.mjs
    node tests/operations-db.mjs
    node tests/safety-ops-db.mjs
    # P7 W2 operating policy (.048) after safety-ops-db: report
    # taxonomy/SLA, sanction levels, two-person approval, appeals
    # and fault re-determination over the operator fixtures.
    node tests/operating-policy-db.mjs
    # S4-B4 Worker observability (.044-.046) after operations-db: it
    # reuses the operator fixtures' model and asserts backlog deltas.
    node tests/worker-ops-db.mjs
    "${pg[@]}" -v ON_ERROR_STOP=1 -f tests/w3.sql
    # Return the final test's status directly. Bash 3.2 can resume parsing
    # at a stale offset if this runner is edited during a long test run.
    node tests/operations-http.mjs
    exec node tests/safety-ops-http.mjs
    ;;
  *) echo "Usage: bash infrastructure/foundation/local.sh {start|reset|upgrade|upgrade-r1a|upgrade-r1b|upgrade-r2-foundation|upgrade-r2a|upgrade-r2b|upgrade-r2c|upgrade-r2d|upgrade-r2e0b|upgrade-waiting-recovery|upgrade-sprint1-b1|upgrade-sprint1-b2|upgrade-sprint1-b3|upgrade-sprint1-d1|upgrade-sprint1-d2|upgrade-sprint1-hardening|upgrade-sprint1-aud2|upgrade-sprint2-payment|upgrade-sprint2-meeting|upgrade-sprint3-relationship|upgrade-receipt-replay|upgrade-receipt-replay-group-media|upgrade-sprint35|upgrade-sprint4-b1|upgrade-sprint4-b2|upgrade-sprint4-b3|upgrade-sprint4-b4|upgrade-p7-w1|upgrade-p7-w2|upgrade-p7-w3|upgrade-formation-all|test|stop}" >&2; exit 2 ;;
esac

