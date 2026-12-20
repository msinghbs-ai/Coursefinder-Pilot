-- CF-247 s2082 stored-result reuse only from the current intended reader build, under Engine-OnDemandRunAPI (named by the Platform Admin 20 Dec 2026
-- 12:48 AEDT; COORD-S1 release 69 §6: "Reuse of stored reader results is allowed only when they came from the current intended build. Otherwise the
-- item is re-read in the container").
--   * public.svc_ondemand_submit_v1 (guarded edit): the build whose earlier identical results may be reused is the confirmed intended build
--     (security.reader_build_intended_v1, the setting cycle.intended_reader_build matched to its confirmation), no longer the build of the latest job that
--     did work on the route. With no confirmed intended build nothing is reused and every item is read in the container. Found 20 Dec 2026: at 13:06
--     AEDT, five minutes after the intended build was deployed, two unpinned fields_v1 jobs reused results of the held build because the latest worked
--     job was still on it.
-- Generic: no catalogue value. G3 untouched. No setting changed. Nothing dropped or deleted. Spend: none (a re-read is a stored-page container read).
-- Replaces: reuse keyed to the latest worked job's build
-- Retires: nothing
-- Guards: md5 pre-check; the edit point found exactly once. Spec: tests/uat/cf-247-s2082-reuse-intended-build-only-contract.spec.mjs.
-- Rolled-back proof: supabase/tests/s2082_reuse_intended_build_only.sql.

set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2082 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2082 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure, '1fbc7412d72670dce9c8d4f248ffb6ab',
  array[
$o1$  select j.reader_build into v_build from pipeline.reader_jobs j
   where j.route = p_route and j.slot <> '-' and nullif(j.reader_build, 'unknown') is not null and j.items_done > j.items_reused
   order by j.created_at desc limit 1;$o1$
  ],
  array[
$n1$  -- CF-247 s2082 (COORD-S1 release 69 §6): only results of the confirmed intended build are reused; with none confirmed, every item is read again
  v_build := security.reader_build_intended_v1()->>'build';$n1$
  ]);
