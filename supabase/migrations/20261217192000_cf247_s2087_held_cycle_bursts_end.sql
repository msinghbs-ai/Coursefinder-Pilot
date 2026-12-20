-- CF-247 s2087 a held cycle's burst ends with it (COORD-S1 release 84, P0, follow-up to s2086, 20 Dec 2026). After s2086 ended the three held
-- cycles, the read stage of the waiting university answered "read waits: a burst of this domain and country is draining": each held cycle's
-- burst was still draining, days past its max_until, because a burst is stepped only by its cycle's step and a held cycle is never stepped.
--   * security.mdg_held_cycle_close_v1 also steps (security.mdg_burst_step_v1, unchanged) every draining burst started by a cycle that is no
--     longer running (held or ended). The burst step keeps its own rules: a burst ends only when drained or past its max_until
--     (mdg.burst_max_minutes); its pending cohort is handed over and the checkpoint written, as for any burst that reaches its limit.
--   * It runs where s2086 runs it: the read stage for the run's university, and every mdg-evaluate firing.
-- No table shape, setting, job or schedule change. G3 untouched. Nothing dropped or deleted. Spend: none.
-- Replaces: the s2086 close function, which ended the held cycle but left its burst draining
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2087-held-cycle-bursts-end-contract.spec.mjs; rolled-back database test supabase/tests/s2087_held_cycle_bursts.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2087 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2087 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.mdg_held_cycle_close_v1(uuid)'::regprocedure, '931b7428d599152411adcf9e61ad52bd',
  array[$oa$declare v_hours numeric := greatest(security.pipeline_num_v1('mdg.held_cycle_close_hours', 1), 1); r record; v_ids jsonb := '[]'::jsonb;$oa$,
        $ob$  return jsonb_build_object('closed', jsonb_array_length(v_ids), 'cycles', v_ids);$ob$],
  array[$na$declare v_hours numeric := greatest(security.pipeline_num_v1('mdg.held_cycle_close_hours', 1), 1); r record; v_ids jsonb := '[]'::jsonb;
        v_bursts jsonb := '[]'::jsonb;  -- s2087$na$,
        $nb$  -- s2087: a burst started by a cycle that is no longer running is stepped by its own rules (ends when drained or past max_until)
  for r in
    select b.id from pipeline.mdg_bursts b
     where b.state = 'draining' and b.requested_by like 'mdg_cycle:%'
       and (p_provider is null or p_provider = any (b.provider_ids))
       and exists (select 1 from pipeline.mdg_cycles y where b.requested_by = 'mdg_cycle:' || y.id::text and y.state in ('held', 'ended'))
     order by b.started_at
  loop
    v_bursts := v_bursts || jsonb_build_object('burst', r.id, 'step', security.mdg_burst_step_v1(r.id, null) - 'checkpoint');
  end loop;
  return jsonb_build_object('closed', jsonb_array_length(v_ids), 'cycles', v_ids, 'bursts', v_bursts);$nb$]);

do $rb$
declare d text := pg_get_functiondef('security.mdg_held_cycle_close_v1(uuid)'::regprocedure);
begin
  if strpos(d, 'security.mdg_burst_step_v1(r.id, null)') = 0 or strpos(d, $x$y.state in ('held', 'ended')$x$) = 0 then
    raise exception 's2087 read-back: the close function does not step the bursts of cycles that are not running'; end if;
end $rb$;
