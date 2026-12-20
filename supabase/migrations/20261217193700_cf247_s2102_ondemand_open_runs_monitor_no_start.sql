-- CF-247 s2102 Engine-ReaderGateMaintenance: open runs no longer refuse on-demand reads; a monitor event never starts a run (COORD-S1 release 91
-- §1 (a) to (c), P0; release 92 item 1.1; S1-Build standing order v7.4.3 §2; MANDATE-V743 rule 6, on demand, not schedules).
--   * Defect: security.ondemand_start_one_v1 took the newest non-terminal run of the university as its open run, and refused every on-demand
--     read (INCOMPATIBLE_OPEN_RUN) when that run was not an on-demand run. Two kinds blocked about 16 universities: (A) stale runs whose ended_at is
--     set but whose state never became terminal; (B) changed_pages runs started automatically by Firecrawl monitor events
--     (security.monitor_attach_v1), an automatic start that v7.4.3 switches off.
--   * Fix (a): a run with ended_at set is never an open run.
--   * Fix (c): only an open on-demand run is joined (same steps) or refuses (other steps): one writer. Any other open run is left to the run start's
--     existing governed supersede (security.university_run_start_v1): a run that has fetched nothing ('mapping' or 'planned') is ended with its stop
--     recorded ('SUPERSEDED by run …'); a run fetching, reading or admitting within the day still refuses, so there are never two writers.
--   * Fix (b): security.monitor_attach_v1 starts no run. The caller (public.svc_monitor_route_v1) has already stored the changed page as evidence;
--     the event records the adapter sources on that page as marked for the next on-demand read (outcome marked_for_ondemand). The automatic start
--     is switched off here and marked retiring in pipeline.component_register.
--   * No run is ended by this migration: the 32 changed_pages runs and the stale runs are ended by the governed supersede when an on-demand read of
--     their university starts.
-- G3 untouched. Nothing dropped. No catalogue value in code. No job or spend.
-- Replaces: the non-on-demand INCOMPATIBLE_OPEN_RUN refusal; the monitor event's automatic changed_pages run start
-- Retires: the monitor event run start (component_register, retiring)
-- Guards: tests/uat/cf-247-s2102-ondemand-open-runs-contract.spec.mjs; rolled-back database test supabase/tests/s2102_ondemand_open_runs.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2102 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2102 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.ondemand_start_one_v1(uuid,uuid)'::regprocedure, '84f5b0255c90e217c7efce47aa7a3ef3',
  array[$o1$     where u.provider_id = p_provider and not u.sandbox and u.state not in ('done', 'failed', 'refused') order by u.started_at desc limit 1;$o1$],
  array[$n1$     where u.provider_id = p_provider and not u.sandbox and u.state not in ('done', 'failed', 'refused')
       -- CF-247 s2102 (release 91 §1a, §1c): a run that has ended is never an open run, and only an open on-demand run is joined or refuses (one
       -- writer). Any other open run is left to the run start's governed supersede (security.university_run_start_v1).
       and u.ended_at is null and u.template_key is not null and jsonb_typeof(u.stage_state->'ondemand') = 'object'
     order by u.started_at desc limit 1;$n1$]);

select pg_temp.cf_edit_def('security.monitor_attach_v1(pipeline.monitor_events,uuid)'::regprocedure, '4653d272fbc82cf39b61d556b7990e87',
  array[$o2$declare x record; work uuid; runs jsonb:='[]'; build_id text;
begin
 select value#>>'{}' into build_id from pipeline.platform_toolset_settings where toolset_key='pipeline' and key='cycle.intended_reader_build';
 for x in select a.*,r.action,r.module from pipeline.monitor_adapter_sources a join pipeline.monitor_routes r using(source_class)
   where a.provider_id=ev.provider_id and a.url=split_part(ev.url,'#',1) order by a.source_class,a.registration,a.fee_year loop
   -- The locked event row serialises deliveries for a shared page and preserves every edition.
   select run_id into work from pipeline.monitor_refresh_runs t where t.event_id=ev.id and t.source_class=x.source_class
     and t.registration=coalesce(x.registration,'') and t.fee_year is not distinct from x.fee_year;
   if work is null then
     insert into pipeline.university_runs(provider_id,trigger,reason,build,requested_by)
       values(ev.provider_id,'changed_pages','Firecrawl monitor event '||ev.id,build_id,'monitor-refresh') returning id into work;
     insert into pipeline.monitor_refresh_runs(run_id,event_id,source_class,url,registration,fee_year,mapping_version,action,module,archive_id)
       values(work,ev.id,x.source_class,x.url,coalesce(x.registration,''),x.fee_year,x.version,x.action,x.module,archive);
     perform security.workflow_attach_v1(work,'university.standard','D66 evidenced change, event '||ev.id);
   end if;
   runs:=runs||to_jsonb(work);
 end loop;
 return jsonb_build_object('runs',runs,'evidence_id',archive,'outcome',case when jsonb_array_length(runs)>0 then 'workflow_attached' else 'source_removed' end);$o2$],
  array[$n2$declare x record; marked jsonb:='[]';
begin
 -- CF-247 s2102 (release 91 §1b; MANDATE-V743 rule 6): a monitor event never starts a university run. The caller has stored the changed page as
 -- evidence (archive); each adapter source on that page is marked for the next on-demand read, recorded on the event's outcome.
 for x in select a.*,r.action,r.module from pipeline.monitor_adapter_sources a join pipeline.monitor_routes r using(source_class)
   where a.provider_id=ev.provider_id and a.url=split_part(ev.url,'#',1) order by a.source_class,a.registration,a.fee_year loop
   marked:=marked||jsonb_build_object('source_class',x.source_class,'registration',coalesce(x.registration,''),'fee_year',x.fee_year,
                                      'mapping_version',x.version,'action',x.action,'module',x.module);
 end loop;
 return jsonb_build_object('runs','[]'::jsonb,'evidence_id',archive,'marked_for_ondemand',marked,
                           'outcome',case when jsonb_array_length(marked)>0 then 'marked_for_ondemand' else 'source_removed' end);$n2$]);

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaced_by, introduced_in, retire_after, note)
values ('function', 'monitor event changed_pages run start', 'Platform', 'Scheduled admission',
        'security.monitor_attach_v1 started a changed_pages university run for each Firecrawl monitor event', 'retiring',
        'on-demand read of the stored changed page (marked_for_ondemand)', 'CF-247 s2102',
        current_date + security.pipeline_num_v1('hygiene.retire_after_days', 14)::int,
        'COORD-S1 release 91 §1b: switched off; on demand, not schedules (MANDATE-V743 rule 6)')
on conflict (kind, name) do update set status = excluded.status, replaced_by = excluded.replaced_by, retire_after = excluded.retire_after, note = excluded.note;

-- read-back
do $rb$
begin
  if strpos(pg_get_functiondef('security.ondemand_start_one_v1(uuid,uuid)'::regprocedure), 'and u.ended_at is null and u.template_key is not null and jsonb_typeof(u.stage_state->''ondemand'') = ''object''') = 0 then
    raise exception 's2102 read-back: the open-run check is not fixed'; end if;
  if strpos(pg_get_functiondef('security.monitor_attach_v1(pipeline.monitor_events,uuid)'::regprocedure), 'insert into pipeline.university_runs') > 0 then
    raise exception 's2102 read-back: a monitor event still starts a run'; end if;
  if not exists (select 1 from pipeline.component_register where kind = 'function' and name = 'monitor event changed_pages run start' and status = 'retiring') then
    raise exception 's2102 read-back: the retired start is not registered'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2102 read-back: build drift is not empty'; end if;
end $rb$;
