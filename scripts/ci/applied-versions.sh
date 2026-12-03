#!/usr/bin/env bash
# CF-247 s1591 (WP0 repo parity, 3 Dec 2026): for the migration files named, print "<version>:<recorded md5>" (comma separated) for each version that is
# already in the live history, so the pre-flight can accept a parity file (a migration applied live first, added to the repository byte for byte).
# Needs: SUPABASE_ACCESS_TOKEN, REF; arguments: file names under supabase/migrations. Prints nothing when none is applied.
set -euo pipefail
vers=(); for f in "$@"; do [[ "$f" =~ ^([0-9]{14})_ ]] && vers+=("'${BASH_REMATCH[1]}'"); done
[ "${#vers[@]}" -eq 0 ] && exit 0
in=$(IFS=,; echo "${vers[*]}")
jq -n --arg q "select string_agg(version || ':' || md5(replace(statements[1],E'\r','')), ',' order by version) as a from supabase_migrations.schema_migrations where version in ($in)" '{query:$q}' > av-q.json
code=$(curl -sS -o av-r.json -w '%{http_code}' -X POST -H "Authorization: Bearer $SUPABASE_ACCESS_TOKEN" -H "Content-Type: application/json" --data @av-q.json "https://api.supabase.com/v1/projects/$REF/database/query")
if [ "$code" -lt 200 ] || [ "$code" -ge 300 ]; then echo "::warning::applied-versions: history unreadable (HTTP $code)" >&2; exit 0; fi
jq -r '.[0].a // ""' av-r.json
