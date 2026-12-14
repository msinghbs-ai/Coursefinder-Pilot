#!/bin/bash
# Runs each scenario in its own fresh local database: doubles.sql, then the VERBATIM production bodies (real.sql), then the scenario.
# Usage: run.sh <pilot-checkout>   Output: one block per scenario (loopback Postgres on 54329 only).
set -uo pipefail
D=$(cd "$(dirname "$0")" && pwd); PILOT="$1"
PSQL="psql -h 127.0.0.1 -p 54329 -U postgres -X -q -v ON_ERROR_STOP=1"
"$D/extract.sh" "$PILOT" > /tmp/asp-real.sql
P=00000000-0000-0000-0000-0000000000a1; J=00000000-0000-0000-0000-0000000000d1; E=00000000-0000-0000-0000-0000000000e1
A=00000000-0000-0000-0000-00000000000a; B=00000000-0000-0000-0000-00000000000b
item() { echo "insert into pipeline.admit_ready_items (provider_id, job_id, field, reporting_year, evidence_id, source, source_row_id, ordinal, course_id) values ('$P','$J','$1',2027,'$E','$2',1,$3,'$4');"; }
row() { echo "insert into pipeline.t_page_rows values ('$J','$1','$E',$2,'$3','q$2','$4',${5:-false});"; }
tick="select (security.admit_ready_tick_v1()->'ready'->'work'->0) - 'provider_id' - 'job_id' as writer_result;"
show="select id, state, reason, settled_by, offers, row_number, cardinality(receipt_ids) receipts from pipeline.admit_ready_items order by id;
      select count(*) as dispositions_for_item_row from pipeline.d74_row_dispositions where evidence_id='$E' and row_number=1;
      select detail->>'writer_state' trace_writer_state, detail->'settled' trace_settled from pipeline.admit_stage_trace where kind='offer' order by id desc limit 1;"
declare -A S
S[S1_missing_row]="$(item intakes proved_row 3 $A) $(row intakes 1 $A ROW_VERIFIED) $(row intakes 2 $A ROW_VERIFIED) $tick"
S[S1b_page_absent]="$(item intakes proved_row 1 $A) $tick"
S[S2_stale_prior]="$(item intakes proved_row 3 $A)
  insert into pipeline.d74_field_batches values ('00000000-0000-0000-0000-0000000000b0','$P','intakes',2027,'done',now()-interval '1 day',null);
  insert into pipeline.d74_row_dispositions values ('00000000-0000-0000-0000-0000000000b0','$E','$A',3,'DATE_NOT_IN_QUOTE',null,'old');
  $(row intakes 1 $A ROW_VERIFIED) $tick"
S[S2b_stale_prior_repeats]="$(item intakes proved_row 3 $A) insert into pipeline.t_settings values ('admit.held_recheck_minutes',0);
  insert into pipeline.d74_field_batches values ('00000000-0000-0000-0000-0000000000b0','$P','intakes',2027,'done',now()-interval '1 day',null);
  insert into pipeline.d74_row_dispositions values ('00000000-0000-0000-0000-0000000000b0','$E','$A',3,'DATE_NOT_IN_QUOTE',null,'old');
  $(row intakes 1 $A ROW_VERIFIED)" 
S2b_ticks=3
S[S3_identity_split]="$(item intakes proved_row 1 $A) $(row intakes 1 $B ROW_VERIFIED true) $tick
  select course_id, reason, receipt_id is not null as receipt_written from pipeline.d74_row_dispositions;"
S[S4_partial_limit]="$(item intakes proved_row 1 $A) insert into pipeline.t_writer_mode values ('$J','partial'); $(row intakes 1 $A ROW_VERIFIED)
  select security.admit_ready_tick_v1() is not null from generate_series(1,6);"
S[S5_writer_error]="$(item intakes proved_row 1 $A) insert into pipeline.t_writer_mode values ('$J','error'); $(row intakes 1 $A ROW_VERIFIED true) $tick"
S[S6_control_written]="$(item intakes proved_row 1 $A) $(row intakes 1 $A ROW_VERIFIED true) $tick"
S[S7_conflict_held]="$(item fees candidate null $A) $(row fees 1 $A NATIVE_FEE_ROW_CONFLICT_OR_KEY_MISSING) $tick"
for s in S1_missing_row S1b_page_absent S2_stale_prior S2b_stale_prior_repeats S3_identity_split S4_partial_limit S5_writer_error S6_control_written S7_conflict_held; do
  $PSQL -d postgres -c "drop database if exists asp_repro" -c "create database asp_repro" >/dev/null
  $PSQL -d asp_repro -f "$D/doubles.sql" >/dev/null && $PSQL -d asp_repro -f /tmp/asp-real.sql >/dev/null || { echo "LOAD FAILED"; exit 1; }
  echo "=== $s"
  if [ "$s" = S2b_stale_prior_repeats ]; then
    $PSQL -d asp_repro -c "${S[$s]}" >/dev/null
    for k in 1 2 3; do $PSQL -d asp_repro -At -c "select security.admit_ready_tick_v1() is not null" -c "select 'tick $k', state, reason, settled_by, offers, attempts from pipeline.admit_ready_items" | grep tick; done
    $PSQL -d asp_repro -At -c "select 'writer batches created', count(*) from pipeline.d74_field_batches where created_at > now() - interval '1 hour'"
  else
  $PSQL -d asp_repro -P pager=off -c "${S[$s]}" -c "$show" 2>&1 | grep -v "^$"
  fi
done
echo "=== md5(prosrc) of the verbatim bodies under test"
$PSQL -d asp_repro -At -c "select p.oid::regprocedure, md5(p.prosrc) from pg_proc p where p.proname in ('admit_ready_tick_v1','admit_row_take_v1','admit_stage_trace_v1','d74_write_refusal_reasons_v1') order by 1"
