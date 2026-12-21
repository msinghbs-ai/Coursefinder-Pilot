set local statement_timeout = '95s';  -- fixed: below the Management API answer limit
do $t$
declare c uuid; p uuid; ev uuid; v jsonb; jobs uuid[]; dom jsonb; n_due int; hit boolean; z record;
begin
  for z in
    select g.course_id, cc.provider_id, g.evidence_id,
           (select count(*) from catalogue.courses o where o.provider_id = cc.provider_id and o.lifecycle_status = 'active') n
      from pipeline.mapping_module_state s
      join catalogue.courses cc on cc.provider_id = s.provider_id and cc.lifecycle_status = 'active'
      join lateral (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = cc.id and g.status = 'bound' and g.evidence_id is not null
                     order by g.bound_at desc nulls last limit 1) g0 on true
      join pipeline.coverage_course_pages g on g.course_id = cc.id and g.evidence_id = g0.evidence_id and g.status = 'bound'
      join pipeline.evidence_artifacts e on e.id = g.evidence_id and e.storage_path is not null
      cross join lateral (select r.recorded_at, r.output, r.job_id from pipeline.reader_job_results r
                           where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
                           order by r.recorded_at desc limit 1) rr
     where s.module = 'intakes' and s.active_version is not null
       -- QA 21 Dec 14:47: the read's configuration is its job's manifest (the switched-on version), not a timestamp
       and exists (select 1 from pipeline.reader_job_manifests m cross join lateral jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) a
                    where m.job_id = rr.job_id and a ->> 'provider_id' = cc.provider_id::text and a ->> 'mapping_version' = s.active_version::text
                      and a ->> 'mapping_sha256' = (select encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') from pipeline.uni_adapter_mapping_versions v
                                                     where v.provider_id = cc.provider_id and v.version = s.active_version))
       and exists (select 1 from pipeline.uni_adapter_mapping_versions v where v.provider_id = cc.provider_id and v.version <> s.active_version
                    and security.mapping_module_digest_v1(cc.provider_id, v.version, 'intakes') is distinct from security.mapping_module_digest_v1(cc.provider_id, s.active_version, 'intakes'))
       and jsonb_typeof((security.mdg_cycle_module_plan_v1(cc.provider_id, null)) -> 'intakes') = 'number'
       and exists (select 1 from pipeline.entity_completeness k where k.entity_type = 'course' and k.entity_id = cc.id and k.domain = 'intakes')
       and not exists (select 1 from pipeline.reader_rules x where x.provider_id = cc.provider_id
                         and greatest(x.created_at, coalesce(x.retired_at, x.created_at)) > (select j.created_at from pipeline.reader_jobs j where j.id = rr.job_id))
       and exists (select 1 from catalogue.course_intakes x where x.course_id = cc.id and x.status = 'active' and x.start_date >= current_date)
       and not exists (select 1 from jsonb_array_elements(case when jsonb_typeof(rr.output -> 'intakes') = 'array' then rr.output -> 'intakes' else '[]'::jsonb end) i
                        where i ->> 'kind' = 'dated' and pg_input_is_valid(i ->> 'date', 'date') and (i ->> 'date')::date >= current_date
                          and not exists (select 1 from catalogue.course_intakes x where x.course_id = cc.id and x.status = 'active' and x.start_date = (i ->> 'date')::date))
     order by n, rr.recorded_at desc limit 40
  loop
    -- the control must be a page the read gate skips today (its read's field fingerprint current, QA 15:31), checked here, not in the scan
    if coalesce((security.read_due_v1(z.course_id, z.evidence_id, 'fields_v1', 'intakes') ->> 'due')::boolean, true) = false then
      c := z.course_id; p := z.provider_id; ev := z.evidence_id; exit;
    end if;
  end loop;
  if c is null then raise exception 'test setup: no held intakes page read after its module''s switch-on'; end if;


  declare v_mig text; r1 jsonb; r2 jsonb; nv int; oldv int;
  begin
    select active_version into oldv from pipeline.mapping_module_state where provider_id = p and module = 'intakes';
    r1 := security.read_due_v1(c, ev, 'fields_v1', 'intakes');
    update pipeline.mapping_module_state s set active_version = (select max(v.version) from pipeline.uni_adapter_mapping_versions v where v.provider_id = p and v.version <> s.active_version
                                                                    and security.mapping_module_digest_v1(p, v.version, 'intakes') is distinct from security.mapping_module_digest_v1(p, s.active_version, 'intakes')),
           updated_at = clock_timestamp()
     where s.provider_id = p and s.module = 'intakes' returning active_version into nv;
    r2 := security.read_due_v1(c, ev, 'fields_v1', 'intakes');
    raise exception 'PROBE c % ev % old % new % before % after %', c, ev, oldv, nv, r1, r2;
  end;
  raise exception 'CF-DBTEST-PASSED unreachable';
end $t$;
