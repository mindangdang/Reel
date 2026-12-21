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
  start) "${cli[@]}" start ;;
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
  stop) "${cli[@]}" stop ;;
  test)
    # Fixed local host/port; no URL or remote credentials accepted.
    pg=(env -i PATH="$PATH" PGPASSWORD=postgres PGCONNECT_TIMEOUT=5 PGSSLMODE=disable psql -X -h 127.0.0.1 -p 55322 -U postgres -d postgres)
    # A local port alone is not authorization to write to an unrelated stack.
    [[ "$("${pg[@]}" -qAt -c "select to_regclass('reel_private.receipt') is not null")" == t ]] || { echo "Foundation marker missing" >&2; exit 1; }
    "${pg[@]}" -v ON_ERROR_STOP=1 -f tests/foundation.sql
    "${pg[@]}" -v ON_ERROR_STOP=1 -f tests/identity.sql
    node --test tests/shared.test.ts tests/png-validation.test.ts
    node tests/http-smoke.mjs
    node tests/profile-http.mjs
    ;;
  *) echo "Usage: bash infrastructure/foundation/local.sh {start|reset|upgrade|upgrade-r1a|upgrade-r1b|test|stop}" >&2; exit 2 ;;
esac

