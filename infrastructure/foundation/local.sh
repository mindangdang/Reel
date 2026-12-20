#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
# Refuse linked project and never forward arbitrary CLI arguments.
if [[ -e supabase/.temp/project-ref || -n "${SUPABASE_WORKDIR:-}" || -n "${DOCKER_HOST:-}" || -n "${DOCKER_CONTEXT:-}" ]]; then
  echo "Refusing linked project" >&2; exit 1
fi
cli=(npm exec --offline --package=supabase@3.5.0 -- supabase)
case "${1:-}" in
  start) "${cli[@]}" start ;;
  reset) "${cli[@]}" db reset --local ;;
  stop) "${cli[@]}" stop ;;
  test)
    # Fixed local host/port; no URL or remote credentials accepted.
    PGPASSWORD=postgres psql -X -v ON_ERROR_STOP=1 -h 127.0.0.1 -p 55322 -U postgres -d postgres -f tests/foundation.sql
    node --test tests/shared.test.ts
    node tests/http-smoke.mjs
    ;;
  *) echo "Usage: bash infrastructure/foundation/local.sh {start|reset|test|stop}" >&2; exit 2 ;;
esac
