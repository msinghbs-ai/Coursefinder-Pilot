-- CF-247 s1830 (S2-Dev-B, 8 Dec 2026; COORD-20261208-463, P0 after COORD-460; COORD-20261208-441 "carry-forward or re-qualify automatically, with
--   the row rule unchanged"): at 14:07 only 2 of 27 universities had an active version on build 938882a64e28. The carry-forward itself works (it
--   carried 4 at 14:17), but (a) 145 versions had items not yet read on the new build (requalify reads 20 versions an hour; a run by hand at 14:30
--   submitted the rest: 135 jobs, 12,606 items), and (b) 15 versions read differently on the new build ("output changed", 7 of them at 95% or more
--   identical) and were only reported, never re-qualified.
--   security.mapping_qualification_carry_forward_v1 now re-qualifies such a version at once: when its sampled items were read on the confirmed
--   build in exactly one job, it calls security.uni_adapter_mapping_qualify_v2(provider, version, that job, reason, 'sample_only') (the same row
--   rule; a pass saves module results bound to the build, a fail saves nothing), once per version and job, logged
--   (qualification_auto_requalify). A passing qualification switches nothing on by itself (autoswitch decides). Guarded edit.
-- Replaces: nothing.
-- Retires: nothing.
-- G1: no new job (the carry-forward target). G2: one setting, batch.mapping_auto_requalify (3 a run; each runs the full sample check). G3: no consumer object. Nothing dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
('pipeline','batch.mapping_auto_requalify','Carry-forward: automatic re-qualifications a run',
  'How many versions whose sample reads differently on the confirmed build the carry-forward re-qualifies in one run (each runs the full sample check).',
  'number','3',0,50,'versions',3684,'D74','security.mapping_qualification_carry_forward_v1 (rollup target mapping-carry-forward)','s1830 COORD-20261208-463')
on conflict do nothing;

do $edit$
declare
  v_sig regprocedure := 'security.mapping_qualification_carry_forward_v1(integer)'::regprocedure;
  v_def text := pg_get_functiondef('security.mapping_qualification_carry_forward_v1(integer)'::regprocedure);
  e record;
begin
  if md5((select prosrc from pg_proc where oid = v_sig)) <> '6a298170ecea16ce261b943034701fb7' then
    raise exception 's1830: security.mapping_qualification_carry_forward_v1 is not the body this change was written for';
  end if;
  for e in select * from (values
    (1, $a$v_job uuid; v_settings text; v_jobs jsonb;$a$,
        $a$v_job uuid; v_settings text; v_jobs jsonb; v_rq jsonb; v_rq_n integer := 0;  -- s1830
  v_rq_max integer := greatest(0, security.pipeline_num_v1('batch.mapping_auto_requalify', 3)::integer);  -- s1830: re-qualifications a run$a$),
    (2, $a$                                                             'why', 'output changed on the confirmed build: a new qualification is needed', 'items', v_n, 'identical', v_same));
$a$,
        $a$                                                             'why', 'output changed on the confirmed build: a new qualification is needed', 'items', v_n, 'identical', v_same));
      -- s1830 (COORD-20261208-463): re-qualify at once on the job that read every sampled item on the confirmed build (same row rule), once per job
      if v_rq_n < v_rq_max and jsonb_array_length(v_jobs) = 1 and not exists (select 1 from pipeline.admin_control_events ex where ex.action = 'qualification_auto_requalify'
                       and ex.detail->>'provider_id' = c.provider_id::text and ex.detail->>'version' = c.version::text and ex.detail->>'job' = v_job::text) then
        begin
          v_rq := security.uni_adapter_mapping_qualify_v2(c.provider_id, c.version, v_job,
                    'COORD-20261208-441/463: automatic re-qualification on the confirmed build (output changed; row rule unchanged)', 'sample_only');
        exception when others then
          v_rq := jsonb_build_object('error', left(sqlerrm, 300));
        end;
        insert into pipeline.admin_control_events(area, action, target, detail, actor)
        values ('mapping', 'qualification_auto_requalify', format('%s v%s', c.provider_id, c.version),
                jsonb_build_object('decision', 'COORD-20261208-441/463: re-qualify automatically, row rule unchanged', 'provider_id', c.provider_id,
                                   'version', c.version, 'job', v_job, 'build', v_build, 'items', v_n, 'identical', v_same,
                                   'passed', v_rq->'passed', 'saved', v_rq->'saved', 'error', v_rq->'error'), null);
        v_rq_n := v_rq_n + 1;
        v_out := v_out || jsonb_build_array(jsonb_build_object('provider_id', c.provider_id, 'version', c.version, 'requalified_on', v_job,
                                                               'saved', v_rq->'saved', 'error', v_rq->'error'));
      end if;
$a$)
  ) x(n, a, b) order by n loop
    if (length(v_def) - length(replace(v_def, e.a, ''))) / length(e.a) <> 1 then raise exception 's1830: anchor % not found exactly once', e.n; end if;
    v_def := replace(v_def, e.a, e.b);
  end loop;
  execute v_def;
  if position('qualification_auto_requalify' in pg_get_functiondef(v_sig)) = 0 then raise exception 's1830: edit not applied'; end if;
end $edit$;
