-- PROBE BRANCH ONLY (never merged): the unchanged security.layer1_plan_finish_v1 for run 93dd62bd under a 240 s cap, rolled back; the error context names the step.
-- Replaces: nothing
-- Retires: nothing
set local statement_timeout = '240s';  -- fixed: rehearsal transaction only
set local lock_timeout = '30s';  -- fixed: rehearsal transaction only
do $prof$
declare t timestamptz := clock_timestamp(); r jsonb;
begin
  r := security.layer1_plan_finish_v1('93dd62bd-90b2-4cfe-a41c-4ea64d05aa5a', true, null);
  raise exception 'CF-S1960-PROFILE3-ROLLED-BACK ms=% result=%', (extract(epoch from clock_timestamp() - t) * 1000)::int, r;
end $prof$;
