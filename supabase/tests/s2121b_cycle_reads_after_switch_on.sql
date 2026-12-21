-- CF-247 s2121b the cycle reads a held page after its module's switch-on (COORD (S2-COORD) release 105 §1 B1), rolled back. Part 2 of 2
-- (s2121 proves the read gate). The shape is taken from the live store, none named: of the universities with an active intakes module, the one
-- with the fewest active courses that has a held course page (an active dated intake row, every future dated intake its last good read prints
-- held, no reader rule changed since) read after the module's switch-on and an intakes completeness key. The key's last comparable check is
-- planted as this content hash (and its fees key's, if any), so its source outcome is UNCHANGED_EVIDENCE. Each part is rolled back in its own sub-block.
--   (1) control: the page's last good read used the switched-on version (its job's manifest): the cycle start reads the page in no intakes job;
--   (2) another version is switched on now: the key is counted intakes:UNCHANGED_EVIDENCE_READ_DUE (or enters as a marked key) and the stored page
--       is an item of an intakes (or fees-and-intakes) reader job of the cycle.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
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

  -- (1) control
  begin
    insert into pipeline.source_check_outcomes (entity_type, entity_id, domain, scope_key, outcome, routed, reason, field_mask, evidence_id, content_sha256, checked_at)
    select k.entity_type, k.entity_id, k.domain, k.scope_key, 'changed', 'READY', 'changed', k.target_mask, ev, e.content_hash, now()
      from pipeline.entity_completeness k, pipeline.evidence_artifacts e where k.entity_type = 'course' and k.entity_id = c and k.domain in ('fees', 'intakes') and e.id = ev;
    v := security.mdg_cycle_start_v1(array[p], 's2121b rolled-back test (control)');
    jobs := array(select (x #>> '{}')::uuid from jsonb_array_elements(v -> 'jobs') x);
    dom := v -> 'job_domains';
    if exists (select 1 from pipeline.reader_job_manifests m cross join lateral jsonb_array_elements(m.items) x
                where m.job_id = any (jobs) and x ->> 'evidence_id' = ev::text and dom ->> (m.job_id::text) in ('intakes', 'both'))
       or exists (select 1 from pipeline.reader_job_items i where i.job_id = any (jobs) and i.evidence_id = ev and dom ->> (i.job_id::text) in ('intakes', 'both')) then
      raise exception '(1) a held page read after its module''s switch-on was read again: %', left(v::text, 900); end if;
    raise exception 's2121b-undo';
  exception when raise_exception then if sqlerrm <> 's2121b-undo' then raise; end if;
  end;

  -- (2) switched on now
  begin
    -- a fresh stored version whose intakes block differs (no read of these bytes ever used it) is switched on
    insert into pipeline.uni_adapter_mapping_versions select * from jsonb_populate_record(null::pipeline.uni_adapter_mapping_versions,
      (select to_jsonb(mv) || jsonb_build_object('version', (select max(w.version) + 1 from pipeline.uni_adapter_mapping_versions w where w.provider_id = p), 'state', 'qualified',
                                                  'mapping', mv.mapping || jsonb_build_object('intake_block_re', 's2121b switched-on block'))
         from pipeline.uni_adapter_mapping_versions mv join pipeline.mapping_module_state ms on ms.provider_id = mv.provider_id and ms.module = 'intakes' and ms.active_version = mv.version
        where mv.provider_id = p));
    update pipeline.mapping_module_state s set active_version = (select max(w.version) from pipeline.uni_adapter_mapping_versions w where w.provider_id = p),
           updated_at = clock_timestamp()
     where s.provider_id = p and s.module = 'intakes';
    insert into pipeline.source_check_outcomes (entity_type, entity_id, domain, scope_key, outcome, routed, reason, field_mask, evidence_id, content_sha256, checked_at)
    select k.entity_type, k.entity_id, k.domain, k.scope_key, 'changed', 'READY', 'changed', k.target_mask, ev, e.content_hash, now()
      from pipeline.entity_completeness k, pipeline.evidence_artifacts e where k.entity_type = 'course' and k.entity_id = c and k.domain in ('fees', 'intakes') and e.id = ev;
    v := security.mdg_cycle_start_v1(array[p], 's2121b rolled-back test (switched on)');
    n_due := coalesce((v #>> '{sources,intakes:UNCHANGED_EVIDENCE_READ_DUE}')::int, 0);
    jobs := array(select (x #>> '{}')::uuid from jsonb_array_elements(v -> 'jobs') x);
    dom := v -> 'job_domains';
    hit := exists (select 1 from pipeline.reader_job_manifests m cross join lateral jsonb_array_elements(m.items) x
                    where m.job_id = any (jobs) and x ->> 'evidence_id' = ev::text and dom ->> (m.job_id::text) in ('intakes', 'both'))
        or exists (select 1 from pipeline.reader_job_items i where i.job_id = any (jobs) and i.evidence_id = ev and dom ->> (i.job_id::text) in ('intakes', 'both'));
    if n_due < 1 then raise exception '(2) no intakes key was counted UNCHANGED_EVIDENCE_READ_DUE after the switch-on: %', v -> 'sources'; end if;
    if not hit then raise exception '(2) no intakes reader job of the cycle reads the stored page after the switch-on: %', left(v::text, 900); end if;
    raise exception 's2121b-undo:%', n_due;
  exception when raise_exception then
    if sqlerrm not like 's2121b-undo:%' then raise; end if;
    n_due := split_part(sqlerrm, ':', 2)::int;
  end;

  raise exception 'CF-DBTEST-PASSED s2121b (page %, % intakes keys read after the switch-on)', ev, n_due;
end $t$;
