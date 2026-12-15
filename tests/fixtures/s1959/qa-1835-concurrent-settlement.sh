#!/bin/sh
# Guards: S3-Release-QA 15 Dec 2026 18:35 concurrent-settlement negative for s1959 D (disposable local copy only; never run on a live project).
# A key of an inactive course is ready. The writer settles it (written) in an open transaction; meanwhile the inactive sweep has chosen it and
# waits for its row lock. When the writer commits, the sweep must re-check the key under the lock and leave it written.
# Usage: qa-1835-concurrent-settlement.sh <database>   (after qa-1835-findings.sql, on the same copy)
set -e
DB="$1"; P="psql -h /tmp -p 55432 -U pgf -Atq -v ON_ERROR_STOP=1 -d $DB"
$P -c "update pipeline.platform_toolset_settings set value = to_jsonb(200) where toolset_key = 'pipeline' and key = 'admit.judged_requeue_per_run'"
ID=$($P -c "insert into pipeline.admit_ready_items(provider_id, job_id, course_id, field, reporting_year, evidence_id, source, source_row_id, state, queued_at, proof_at)
            select provider_id, job_id, course_id, field, reporting_year + 1, evidence_id, source, 910000008, 'ready', now(), now()
              from pipeline.admit_ready_items where source_row_id = 910000006 returning id" | head -1)
# the writer: settles the key and holds the lock for 4 seconds
$P -c "begin; update pipeline.admit_ready_items set state = 'written', reason = 'WRITTEN_BY_WRITER' where id = $ID; select pg_sleep(4); commit;" >/dev/null &
W=$!
sleep 1
echo "sweep while the writer holds the key (expect held_course_inactive 0): $($P -c "select security.admit_judged_requeue_v1()")"
wait $W
echo "key after both (expect written|WRITTEN_BY_WRITER): $($P -c "select state || '|' || reason from pipeline.admit_ready_items where id = $ID")"
