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
    ;;
  *) echo "Usage: bash infrastructure/foundation/local.sh {start|reset|upgrade|upgrade-r1a|upgrade-r1b|upgrade-r2-foundation|upgrade-r2a|test|stop}" >&2; exit 2 ;;
esac

