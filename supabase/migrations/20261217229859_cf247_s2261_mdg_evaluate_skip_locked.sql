-- CF-247 s2261 MDG-EvaluateSkipLocked (approved by name by COORD-S1 under item 2, release 430 section 2, recorded in V743-DECISION-AUTHORITY.md;
-- general engine change, no screen, no frozen API).
-- security.mdg_evaluate_tick_v1 (job mdg-evaluate, every five minutes) settles completeness keys first, which takes row locks, and then steps every
-- admitted cycle, which waits for the cycle's row. The rollup dispatcher's workflow-dispatch target holds that cycle row and then needs a row the
-- evaluate already holds: a deadlock, eight in 24 hours on 29 Dec, each one rolling back the evaluate's whole run (S1-Build, 29 Dec 18:45).
--   Change, one statement: the admitted cycles are taken "for update skip locked". A cycle another caller holds is left for the next tick; the
--   evaluate never waits on a cycle row. Every other line is the live definition, byte for byte. A cycle nobody holds is stepped as before.
--   Not changed: security.mdg_cycle_step_v1, the workflow dispatcher, any schedule or setting.
-- No catalogue value. G3 untouched. Nothing dropped or deleted. No table, job, setting or schedule. No temporary objects. Spend: none.
-- Replaces: the waiting read of admitted cycles inside security.mdg_evaluate_tick_v1
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2261-mdg-evaluate-skip-locked-contract.spec.mjs; rolled-back database test supabase/tests/s2261_mdg_evaluate_skip_locked.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.mdg_evaluate_tick_v1()'::regprocedure) is distinct from '2a351d5a6116e218aace30c9be7be07a' then
    raise exception 's2261 pre-flight: security.mdg_evaluate_tick_v1 is not the live definition this change replaces'; end if;
end $pre$;

CREATE OR REPLACE FUNCTION security.mdg_evaluate_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_n int := security.pipeline_num_v1('batch.mdg_evaluate', 200)::int; v_f jsonb; v_i jsonb; r record; v_steps jsonb := '[]'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247 mdg evaluate tick')) then return jsonb_build_object('ok', true, 'skipped', 'another run is active'); end if;
  v_f := security.mdg_evaluate_v1('fees', v_n);
  v_i := security.mdg_evaluate_v1('intakes', v_n);
  -- every admitted cycle is stepped, whoever started it (the daily tick steps only its own)
  -- CF-247 s2261 (release 430 s2): a cycle another caller holds (the workflow dispatcher steps them too) is left for the next tick, never waited on
  for r in select y.id from pipeline.mdg_cycles y where y.state = 'admitted' order by y.started_at for update skip locked loop
    v_steps := v_steps || jsonb_build_array(jsonb_build_object('cycle', r.id, 'step', security.mdg_cycle_step_v1(r.id) - 'bursts'));
  end loop;
  return jsonb_build_object('ok', true, 'fees', v_f, 'intakes', v_i, 'cycles_stepped', v_steps,
                            'held_closed', security.mdg_held_cycle_close_v1(null));  -- CF-247 s2086
end $function$
;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.mdg_evaluate_tick_v1()'::regprocedure) is distinct from '651829c0877eb37ec5b55fcc3d61e5de' then
    raise exception 's2261 read-back: security.mdg_evaluate_tick_v1 is not the definition of this change'; end if;
end $post$;
