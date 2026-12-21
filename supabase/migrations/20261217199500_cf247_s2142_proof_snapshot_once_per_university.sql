-- CF-247 s2142 Engine-ReaderGateMaintenance: a fields_v1 submission builds each university's proof snapshot once, not twice per page, so a whole
-- university's first admission cycle no longer takes the workflow dispatcher past its time limit (COORD-S1 release 122 §7, P0; UNSW, 22 Dec 2026).
--   * Fault (measured live, rolled back, 22 Dec 2026 03:10–03:25 AEDT): public.svc_ondemand_submit_v1 builds the job's proof block with
--     `… from (select distinct <provider of each page> pid …) x … ) s where s.snap is not null and octet_length(s.snap::text) <= …`. The snapshot
--     function is STABLE, so the planner pushes that filter below the DISTINCT and computes security.d74_proof_snapshot_v1 twice for every page
--     instead of once per university: 50 UNSW pages took 6.1 s in this one statement, the whole university (497 pages) about 100 s. A new run's
--     admission cycle submits all its pages from inside the workflow dispatcher (mdg_cycle_start_v1 / workflow_stage_v1), so UNSW's first tick
--     ran past the dispatcher's 120 s statement limit, was cancelled and rolled back whole, and every on-demand run of every university waited
--     (22 Dec 02:32 to 02:52 AEDT); the tick that fitted took 112.7 s.
--   * Fix: an optimisation fence (OFFSET 0) on both subqueries keeps the filter above the DISTINCT, so each university's snapshot is built once.
--     Measured: 50 pages 225 ms, 494 pages 105 ms, the same proof block as before (compared equal).
-- No value is written by this migration. G3 untouched. Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: the per-page proof snapshot build of svc_ondemand_submit_v1
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2142-proof-snapshot-once-contract.spec.mjs; rolled-back database test supabase/tests/s2142_proof_snapshot_once.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2142 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2142 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure, '2db7d7bf30734f6043be5ca12c082b45',
  array[
$oa$                    from (select distinct pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) pid from pipeline.evidence_artifacts e where e.id = any (v_ids)) x
                   where x.pid is not null) s$oa$],
  array[
$na$                    -- CF-247 s2142 (release 122 §7): OFFSET 0 fences keep the snapshot filter above the DISTINCT, so the snapshot is built once a
                    -- university, not twice a page (the planner pushed the STABLE filter below the DISTINCT)
                    from (select distinct pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) pid from pipeline.evidence_artifacts e where e.id = any (v_ids) offset 0) x
                   where x.pid is not null offset 0) s$na$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure);
begin
  if strpos(d, 'e.id = any (v_ids) offset 0) x') = 0 or strpos(d, 'where x.pid is not null offset 0) s') = 0 then
    raise exception 's2142 read-back: the proof block is not fenced'; end if;
end $rb$;
