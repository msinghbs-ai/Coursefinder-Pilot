#!/bin/bash
# Extracts the production function bodies under test VERBATIM from the Pilot migrations at the given checkout (no edits), in migration order.
# Usage: extract.sh <pilot-checkout> > real.sql
set -euo pipefail
M="$1/supabase/migrations"
pick() { awk -v start="$2" -v stop="$3" 'index($0,start)==1{p=1} p{print} p&&index($0,stop)==1{exit}' "$M/$1"; }
echo "-- VERBATIM production definitions (source: $(git -C "$1" rev-parse HEAD 2>/dev/null || echo unknown))"
echo "-- s1954: security.admit_stage_trace_v1"; pick 20261217130000_cf247_s1954_engine_admission_stage_trace.sql 'create or replace function security.admit_stage_trace_v1(' 'end $function$;'
echo "-- s1954: security.admit_ready_tick_v1";  pick 20261217130000_cf247_s1954_engine_admission_stage_trace.sql 'create or replace function security.admit_ready_tick_v1()' 'end $f$;'
echo "-- s1944: security.admit_row_take_v1";    pick 20261217000000_cf247_s1944_engine_proof_to_admission.sql 'create or replace function security.admit_row_take_v1(' 'end $f$;'
echo "-- d74 retry: security.d74_write_refusal_reasons_v1"; pick 20261215030000_cf247_d74_retry_after_hold_clears.sql 'create or replace function security.d74_write_refusal_reasons_v1()' '$f$;'
