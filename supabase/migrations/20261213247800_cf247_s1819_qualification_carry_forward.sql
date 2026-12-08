-- CF-247 s1819 (S2-Dev-B, 8 Dec 2026; COORD-20261208-427 item 7; Platform Admin "Yes to all", 8 Dec 2026 09:24): a reader build that COORD
--   confirms no longer strands qualified mappings. Activation (security.mapping_module_activate_service_v1) refuses a version whose
--   qualification is bound to another build (BOUND_TO_OTHER_BUILD) or was saved before the build's confirmation
--   (QUALIFIED_BEFORE_BUILD_CONFIRMATION): live 8 Dec, 33 latest qualified or active versions are bound to earlier builds (27 on 8a2ea87ea80b).
--   security.mapping_qualification_carry_forward_v1(p_limit) carries a qualification forward to the confirmed intended build
--   (cycle.intended_reader_build with a current reader_build_confirmations row) only when the sample output is unchanged:
--   - every item the qualifying job read has a result on the confirmed build, for the same stored evidence (same sha256), from a reader job
--     whose manifest names the same university and mapping version;
--   - each output is identical to the qualifying one (the request id and reader stamp aside).
--   It then saves, per module the qualification passed, a pipeline.mapping_module_qualifications row bound to the confirmed build (saved
--   after the confirmation), carrying the same figures plus the carry-forward proof, and logs qualification_carry_forward. Anything else is
--   left as it is and reported (items not yet read on the build, or output changed: that version needs a new qualification).
--   A rollup target runs it (mapping-carry-forward, catalogued, every 30 minutes) with batch.mapping_carry_forward versions a run.
--   The english, entry and scholarships comparison results (pipeline.module_comparison_results) are not carried; they are reported.
-- Replaces: nothing.
-- Retires: nothing.
-- G1: one rollup target, catalogued. G2: one setting. G3: no consumer object. Nothing dropped or deleted. No spend (stored results only).

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
('pipeline','batch.mapping_carry_forward','Mapping qualifications carried to a confirmed build: versions a run',
  'How many qualified or active mapping versions bound to an earlier reader build are checked a run. A qualification is carried only when the sample output on the confirmed build is unchanged.',
  'number','20',1,200,'versions',3680,'D74','security.mapping_qualification_carry_forward_v1 (rollup target mapping-carry-forward)','s1819 COORD-20261208-427 item 7')
on conflict do nothing;

create or replace function security.mapping_qualification_carry_forward_v1(p_limit integer default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_build text := (select s.value #>> '{}' from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.intended_reader_build');
  v_conf record;
  v_limit integer := greatest(1, coalesce(p_limit, security.pipeline_num_v1('batch.mapping_carry_forward', 20)::integer));
  c record; it record;
  v_n integer; v_cov integer; v_same integer; v_job uuid; v_settings text; v_jobs jsonb;
  v_modules text[]; m text; v_saved integer;
  v_out jsonb := '[]'::jsonb; v_carried integer := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if coalesce(v_build, '') !~ '^[0-9a-f]{12}$' then return jsonb_build_object('held', 'NO_INTENDED_BUILD'); end if;  -- fixed: a reader build id is 12 hex
  select * into v_conf from pipeline.reader_build_confirmations x where x.build = v_build and x.superseded_at is null order by x.confirmed_at desc limit 1;
  if v_conf.id is null then return jsonb_build_object('held', 'BUILD_NOT_CONFIRMED', 'build', v_build); end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247.mapping_carry_forward')) then return jsonb_build_object('skipped', 'another run is in progress'); end if;

  for c in
    select v.provider_id, v.version, v.state, v.mapping,
           -- the qualification activation reads: the newest saved module result when newer than the version's own qualification
           coalesce((select x.result from pipeline.mapping_module_qualifications x where x.provider_id = v.provider_id and x.version = v.version
                      and (v.qualified_at is null or x.saved_at > v.qualified_at) order by x.saved_at desc limit 1),
                    v.qualification->'against_admitted', v.qualification->'against_pilot') r,
           coalesce((select x.reader_build from pipeline.mapping_module_qualifications x where x.provider_id = v.provider_id and x.version = v.version
                      and (v.qualified_at is null or x.saved_at > v.qualified_at) order by x.saved_at desc limit 1), v.qualification->>'reader_build') b0
      from pipeline.uni_adapter_mapping_versions v
     where v.state in ('qualified', 'active')
       and not exists (select 1 from pipeline.mapping_module_qualifications x where x.provider_id = v.provider_id and x.version = v.version
                        and x.reader_build = v_build and x.saved_at >= v_conf.confirmed_at)
       and (coalesce(v.qualification->>'reader_build', '') <> v_build or nullif(v.qualification->>'bound_at', '')::timestamptz < v_conf.confirmed_at)
     order by (v.state = 'active') desc, v.provider_id, v.version desc
     limit v_limit
  loop
    if c.r is null or not pg_input_is_valid(c.r->>'job', 'uuid') or coalesce((c.r->>'passed')::boolean, false) is not true then
      v_out := v_out || jsonb_build_array(jsonb_build_object('provider_id', c.provider_id, 'version', c.version, 'carried', false, 'why', 'no passed qualification with a job'));
      continue;
    end if;
    -- every item the qualifying job read, against a result on the confirmed build for the same stored evidence, university and mapping version
    select count(*), count(nb.job_id), count(*) filter (where nb.o = q0.o),
           (select x from unnest(array_agg(nb.job_id order by nb.recorded_at desc) filter (where nb.job_id is not null)) x limit 1),
           coalesce(jsonb_agg(distinct nb.job_id) filter (where nb.job_id is not null), '[]'::jsonb)
      into v_n, v_cov, v_same, v_job, v_jobs
      -- the base tables of pipeline.reader_job_item_results, by their keys (the view has no index)
      from (select r0.evidence_id, r0.evidence_sha256, r0.route, r0.output - 'request_id' - 'reader' o
              from pipeline.reader_job_items i0
              join pipeline.reader_job_results r0 on r0.evidence_id = i0.evidence_id and r0.route = i0.route and r0.reader_version = i0.result_reader_version
             where i0.job_id = (c.r->>'job')::uuid and r0.status = 'ok') q0
      left join lateral (
        select r1.job_id, r1.recorded_at, r1.output - 'request_id' - 'reader' o
          from pipeline.reader_job_results r1
          join pipeline.reader_job_manifests mf on mf.job_id = r1.job_id
         where r1.evidence_id = q0.evidence_id and r1.route = q0.route and r1.evidence_sha256 is not distinct from q0.evidence_sha256
           and r1.status = 'ok' and r1.reader_build = v_build
           and exists (select 1 from jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) mp
                        where mp->>'provider_id' = c.provider_id::text and mp->>'mapping_version' = c.version::text)
         order by r1.recorded_at desc limit 1) nb on true;
    if coalesce(v_n, 0) = 0 then
      v_out := v_out || jsonb_build_array(jsonb_build_object('provider_id', c.provider_id, 'version', c.version, 'carried', false, 'why', 'the qualifying job has no stored items'));
    elsif v_cov < v_n then
      v_out := v_out || jsonb_build_array(jsonb_build_object('provider_id', c.provider_id, 'version', c.version, 'carried', false,
                                                             'why', 'items not yet read on the confirmed build', 'items', v_n, 'read_on_build', v_cov));
    elsif v_same < v_n then
      v_out := v_out || jsonb_build_array(jsonb_build_object('provider_id', c.provider_id, 'version', c.version, 'carried', false,
                                                             'why', 'output changed on the confirmed build: a new qualification is needed', 'items', v_n, 'identical', v_same));
    else
      select j.settings_sha256 into v_settings from pipeline.reader_jobs j where j.id = v_job;
      v_modules := array(select x from jsonb_array_elements_text(case when jsonb_typeof(c.r->'modules_passed') = 'array' then c.r->'modules_passed' else '["fees","intakes"]'::jsonb end) x
                          where x in ('fees', 'intakes', 'english', 'entry'));  -- fixed: the modules pipeline.mapping_module_qualifications holds
      v_saved := 0;
      foreach m in array v_modules loop
        insert into pipeline.mapping_module_qualifications(provider_id, version, module, baseline, job_id, reader_build, settings_sha256, result, saved_by)
        values (c.provider_id, c.version, m, coalesce(c.r->>'baseline', 'carried'), v_job, v_build, v_settings,
                c.r || jsonb_build_object('carried_forward', jsonb_build_object('from_build', c.b0, 'from_job', c.r->>'job', 'to_build', v_build, 'to_jobs', v_jobs,
                                                                               'items', v_n, 'identical', v_same, 'confirmation', v_conf.id, 'rule', 's1819 unchanged sample output')),
                'carry_forward');
        v_saved := v_saved + 1;
      end loop;
      insert into pipeline.admin_control_events(area, action, target, detail, actor)
      values ('mapping', 'qualification_carry_forward', c.provider_id::text || ':v' || c.version,
              jsonb_build_object('decision', 'COORD-20261208-427 item 7: qualification carried to the confirmed build, sample output unchanged', 'provider_id', c.provider_id,
                                 'version', c.version, 'modules', to_jsonb(v_modules), 'from_build', c.b0, 'to_build', v_build, 'confirmation', v_conf.id,
                                 'from_job', c.r->>'job', 'to_jobs', v_jobs, 'items', v_n, 'identical', v_same), null);
      v_carried := v_carried + 1;
      v_out := v_out || jsonb_build_array(jsonb_build_object('provider_id', c.provider_id, 'version', c.version, 'carried', true, 'modules', to_jsonb(v_modules), 'items', v_n));
    end if;
  end loop;
  return jsonb_build_object('build', v_build, 'confirmation', v_conf.id, 'checked', jsonb_array_length(v_out), 'carried', v_carried, 'versions', v_out);
end $function$;
comment on function security.mapping_qualification_carry_forward_v1(integer) is
  'CF-247 s1819 (COORD-20261208-427 item 7): carries a mapping qualification to the confirmed intended reader build when every sampled item reads identically on it (same evidence, university and mapping version); otherwise reports what is missing.';
revoke all on function security.mapping_qualification_carry_forward_v1(integer) from public, anon, authenticated;
grant execute on function security.mapping_qualification_carry_forward_v1(integer) to service_role;

insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values('mapping-carry-forward',null,'select security.mapping_qualification_carry_forward_v1()',md5('select security.mapping_qualification_carry_forward_v1()'),
 '17,47 * * * *','A',30,true,'live',30000,interval '90 minutes','s1819 (item 7): carries qualifications to the confirmed reader build when the sample output is unchanged.')
on conflict do nothing;
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('mapping-carry-forward','Platform upkeep',25,'Qualifications carried to a confirmed build',
 'When COORD confirms a reader build, carries each qualified mapping''s qualification to it if every sampled item reads the same; otherwise reports what needs reading or a new qualification.',6,true,null)
on conflict do nothing;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.mapping_qualification_carry_forward_v1', 'L4 admit', 'Admission', 'Carries mapping qualifications to the confirmed reader build when the sample output is unchanged', 'active', '{}'::text[], 's1819', 'COORD-20261208-427 item 7'),
  ('job', 'mapping-carry-forward', 'L4 admit', 'Admission', 'Rollup target: qualification carry-forward, twice an hour', 'active', '{}'::text[], 's1819', 'COORD-20261208-427 item 7'),
  ('setting', 'batch.mapping_carry_forward', 'L4 admit', 'Admission', 'Versions checked a carry-forward run', 'active', '{}'::text[], 's1819', 'COORD-20261208-427 item 7')
on conflict do nothing;
