-- CF-247 s2218 Engine-ValidatorBatchBound: the validator firing keeps the tailored plan (COORD-S1 release 307 §2 (a) and (c), with release 308 §2;
-- P0; a fix inside the approved Engine-ValidatorBatchBound, s1951, Platform Admin 14 Dec 2026 12:11, and PR-A A12; mandate §4). Generic D74
-- check machinery; no catalogue value; no setting value changed.
-- The cause (S1-UniAdmit 17:20 and 17:43, checked by COORD-S1 17:53): the receipt-picking query in security.pilot_write_validate_batch_v1 (the
--   `for r in with due as (…)` loop) switches from a plan made for its own values to one generic plan from its sixth execution in a session; the
--   generic plan reads the outcomes receipt by receipt. The 14:07 firing's sixth round took 56.6 s, of which 1.9 s was judging; by hand the
--   query takes 39.2 s under force_generic_plan and 0.16 s with its own plan.
-- What changes: security.pilot_write_validator_tick_v1 runs with plan_cache_mode = force_custom_plan (a setting of the function, in force for the
--   runs it starts), so every round of a firing plans the query for its own values. Nothing in the validator's qualified set
--   (security.pilot_write_validator_md5_v1) is changed: pilot_write_validate_batch_v1 and pilot_write_validate_v1 keep their bodies and settings,
--   so the current qualification still counts; the D74 build key does not move (both checked below). The tick's body is unchanged (s2217).
--   Job validator-recheck uses another query (security.pilot_write_validator_run_v1, through pipeline.pilot_write_outcomes_latest_v1); it runs
--   through the same tick, so it gets the same setting, but its slowness is the view itself (reported to COORD-S1, release 307 §2 (d)).
-- No job, schedule, setting, consumer object, spend or writer is added or changed. Nothing dropped or deleted. No temporary objects.
-- Replaces: the settings of security.pilot_write_validator_tick_v1 (search_path only; body s2217, prosrc md5 9395ceb22302182486bb4ce86037458e, unchanged)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2218-validator-tailored-plan-contract.spec.mjs; rolled-back database test supabase/tests/s2218_validator_tailored_plan.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function change

do $guard$
declare v text;
begin
  select md5(prosrc) into v from pg_proc where oid = 'security.pilot_write_validator_tick_v1(text)'::regprocedure;
  if v is distinct from '9395ceb22302182486bb4ce86037458e' then raise exception 's2218: security.pilot_write_validator_tick_v1 is not the s2217 body (%)', v; end if;
  perform set_config('s2218.validator_md5', security.pilot_write_validator_md5_v1(), true);
  perform set_config('s2218.build_key', security.d74_build_key_v1(), true);
end $guard$;

alter function security.pilot_write_validator_tick_v1(text) set plan_cache_mode = force_custom_plan;

-- checks: the setting is on the tick, its body is unchanged, and the validator's qualified set and the D74 build key did not move
do $post$
begin
  if not exists (select 1 from pg_proc p where p.oid = 'security.pilot_write_validator_tick_v1(text)'::regprocedure
                    and 'plan_cache_mode=force_custom_plan' = any(p.proconfig) and 'search_path=""' = any(p.proconfig)) then
    raise exception 's2218: the tick does not carry plan_cache_mode = force_custom_plan'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.pilot_write_validator_tick_v1(text)'::regprocedure) is distinct from '9395ceb22302182486bb4ce86037458e' then
    raise exception 's2218: the tick body moved'; end if;
  if security.pilot_write_validator_md5_v1() is distinct from current_setting('s2218.validator_md5', true) then
    raise exception 's2218: the validator qualified set moved'; end if;
  if security.d74_build_key_v1() is distinct from current_setting('s2218.build_key', true) then
    raise exception 's2218: the D74 build key moved'; end if;
end $post$;
