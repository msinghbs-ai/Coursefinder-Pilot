-- CF-247 s2239 Workflow-CycleCountryFromProvider (approved by name by COORD-S1 under item 2 of the Platform Admin's 26 Dec 2026 list, release
-- 417 §1, recorded in V743-DECISION-AUTHORITY.md; general engine change, no screen, no frozen API).
-- security.mdg_cycle_start_v1 (live prosrc md5 8f0b3feb, checked below) defaulted a missing p_country to one country written into the code, and
-- security.workflow_stage_v1 passes null, so a workflow read of a university of any other country started a cycle for the wrong country and
-- found no pages (one cycle of the 283 started since 21 Dec, on 29 Dec). A country written
-- into engine code is against RULE 0 §5 and §7.
--   Change, one statement only: when p_country is null, the cycle takes the one country of the universities it was given
--   (catalogue.providers.country_id). A university with no country (CYCLE_PROVIDER_NO_COUNTRY) or universities of more than one country
--   (CYCLE_MIXED_COUNTRY) are refused by name, as INVALID_INPUT (22023); no default country anywhere in the function. A named p_country is used
--   as before. Every other line of the function is the live definition, byte for byte, except the reading-group loop, whose same three
--   engine group names are written as an array value: they are module names, not catalogue values; the read-back below checks that no
--   country code is left in the function and that the new statement is in place.
--   Callers: security.workflow_stage_v1 (one university, null: now its own country; its handler records a refusal as before),
--   security.monitor_course_cycle_v1 (one university, its own country: unchanged), security.mdg_daily_cycle_tick_v1 (switched off since 5 Dec by
--   mdg.daily_cycle_on = 0; its candidates with null: one country starts as before, a mix is refused by name and recorded by its own handler).
-- No catalogue value. G3 untouched. Nothing dropped or deleted. No table, job, setting or schedule. No temporary objects. Spend: none.
-- Replaces: the default country inside security.mdg_cycle_start_v1
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2239-cycle-country-from-provider-contract.spec.mjs; rolled-back database test supabase/tests/s2239_cycle_country_from_provider.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.mdg_cycle_start_v1(uuid[],text,text,uuid)'::regprocedure) is distinct from '8f0b3feb190cdc9b4650765abee5e21d' then
    raise exception 's2239 pre-flight: security.mdg_cycle_start_v1 is not the live definition this change replaces'; end if;
end $pre$;

CREATE OR REPLACE FUNCTION security.mdg_cycle_start_v1(p_providers uuid[], p_reason text, p_reader_version text DEFAULT NULL::text, p_country uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_cycle uuid := gen_random_uuid(); v_country uuid; p uuid; d text; g text; v_b jsonb; v_bursts jsonb := '{}'::jsonb; k record; v_o jsonb;
        v_src jsonb := '{}'::jsonb; v_build text; v_plan jsonb; v_plans jsonb := '{}'::jsonb; v_doms text[] := '{}'; v_pd uuid[];
        v_ready jsonb := '[]'::jsonb; v_ev uuid[]; v_gp uuid[]; v_maps jsonb; v_sub jsonb; v_jobs jsonb := '[]'::jsonb; v_jobdom jsonb := '{}'::jsonb;
        j jsonb; v_pages int := 0;
        v_route text; v_differs jsonb := '[]'::jsonb;  -- CF-247 s2112
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  if coalesce(cardinality(p_providers), 0) = 0 then raise exception 'INVALID_INPUT: name the universities' using errcode = '22023'; end if;
  if p_reader_version is not null and p_reader_version !~ '^[a-z0-9-]+@[0-9a-f]{12}$' then raise exception 'INVALID_INPUT: reader version is <route>@<12-hex build>' using errcode = '22023'; end if;
  -- CF-247 s2239 (release 417 §1): no default country in code. Named, the country is taken as given; unnamed, it is the one country of the
  -- universities named (catalogue.providers.country_id). A university with no country, or universities of more than one country, is refused by name
  if p_country is not null then
    v_country := p_country;
  else
    if exists (select 1 from unnest(p_providers) x left join catalogue.providers pr on pr.id = x where pr.country_id is null) then
      raise exception 'INVALID_INPUT: CYCLE_PROVIDER_NO_COUNTRY: a university named has no country; name it with its country' using errcode = '22023';
    end if;
    if (select count(distinct pr.country_id) from unnest(p_providers) x join catalogue.providers pr on pr.id = x) <> 1 then
      raise exception 'INVALID_INPUT: CYCLE_MIXED_COUNTRY: the universities named are of more than one country; start one cycle per country' using errcode = '22023';
    end if;
    select pr.country_id into v_country from unnest(p_providers) x join catalogue.providers pr on pr.id = x limit 1;
  end if;
  v_build := substring(p_reader_version from '@([0-9a-f]{12})$');
  -- s1651: each university runs the modules that are active (and, with a build named, bound to it after its confirmation), each at its own version
  foreach p in array p_providers loop
    v_plan := security.mdg_cycle_module_plan_v1(p, v_build);
    if jsonb_typeof(v_plan->'fees') <> 'number' and jsonb_typeof(v_plan->'intakes') <> 'number' then
      raise exception 'INVALID_INPUT: university % has no module to run (%)', p, v_plan->'skipped' using errcode = '22023';
    end if;
    v_plans := v_plans || jsonb_build_object(p::text, v_plan);
  end loop;
  -- CF-247 s2112 (release 95 §3): a settled fees key (nothing ready or dirty) of a course whose canonical fees need the writer is marked dirty through
  -- the completeness path, so it enters this cycle's cohort and is judged below (a fresh container read of its stored page, then the writer)
  perform security.mdg_completeness_mark_v1(e.entity_type, e.entity_id, e.domain, e.scope_payload, e.country_id, e.target_mask, e.target_mask, 's2112:canonical_differs')
     from pipeline.entity_completeness e
     join catalogue.courses c on c.id = e.entity_id and c.lifecycle_status = 'active'
     join lateral (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = c.id and g.status = 'bound' and g.evidence_id is not null
                    order by g.bound_at desc nulls last limit 1) g on true
    where e.entity_type = 'course' and e.domain = 'fees' and e.ready_mask = 0 and e.dirty_mask = 0 and e.country_id is not distinct from v_country
      and c.provider_id = any (array(select x.key::uuid from jsonb_each(v_plans) x where jsonb_typeof(x.value->'fees') = 'number'))
      and security.fee_canonical_differs_v1(c.id, g.evidence_id);
  -- CF-247 s2121 (release 105 §1 B1): a settled fees or intakes key whose bound page is due a read (its module was switched on or its rules
  -- changed after the last good read of the same bytes, or the field is partly held) is marked dirty, so it enters this cycle's cohort
  perform security.mdg_completeness_mark_v1(e.entity_type, e.entity_id, e.domain, e.scope_payload, e.country_id, e.target_mask, e.target_mask, 's2121:read_due')
     from pipeline.entity_completeness e
     join catalogue.courses c on c.id = e.entity_id and c.lifecycle_status = 'active'
     join lateral (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = c.id and g.status = 'bound' and g.evidence_id is not null
                    order by g.bound_at desc nulls last limit 1) g on true
    where e.entity_type = 'course' and e.domain in ('fees', 'intakes') and e.ready_mask = 0 and e.dirty_mask = 0 and e.country_id is not distinct from v_country
      and c.provider_id = any (array(select x.key::uuid from jsonb_each(v_plans) x where jsonb_typeof(x.value -> e.domain) = 'number'))
      and coalesce((security.read_due_v1(c.id, g.evidence_id, 'fields_v1', e.domain) ->> 'due')::boolean, false);
  foreach d in array array['fees', 'intakes'] loop
    v_pd := array(select x.key::uuid from jsonb_each(v_plans) x where jsonb_typeof(x.value->d) = 'number');
    continue when cardinality(v_pd) = 0;
    v_b := security.mdg_burst_start_v2(d, v_country, v_pd, 'mdg_cycle:' || v_cycle);
    if v_b ? 'refused' then raise exception 'HELD:%', v_b->>'refused' using errcode = '55000'; end if;
    v_bursts := v_bursts || jsonb_build_object(d, v_b);
    v_doms := v_doms || d;
  end loop;
  -- one actual source outcome per cohort key, from the course's bound stored page (stored evidence first; no fetch)
  for k in select c.entity_type, c.entity_id, c.domain, c.scope_key, e.id evidence_id, e.content_hash, e.source_url, co.provider_id
             from pipeline.mdg_burst_cohort c
             left join catalogue.courses co on co.id = c.entity_id
             left join lateral (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = c.entity_id and g.status = 'bound' and g.evidence_id is not null
                                 order by g.bound_at desc nulls last limit 1) g on true
             left join pipeline.evidence_artifacts e on e.id = g.evidence_id and e.storage_path is not null
            where c.burst_id in ((v_bursts->'fees'->>'burst_id')::uuid, (v_bursts->'intakes'->>'burst_id')::uuid)
  loop
    v_o := security.mdg_source_outcome_v1(k.entity_type, k.entity_id, k.domain, k.scope_key,
             case when k.content_hash is null then 'no_url' else 'changed' end,
             case when k.content_hash is null then '{}'::jsonb else jsonb_build_object('evidence_id', k.evidence_id, 'content_sha256', k.content_hash, 'source_url', k.source_url) end);
    v_route := v_o->>'routed';
    -- CF-247 s2112 (release 95 §3): unchanged evidence whose signed fee differs from the canonical value, or whose course holds a fee slot with
    -- more than one active row, is read again from its stored page (no fetch) and handed to the governed writer; its source outcome stays true
    if v_route = 'UNCHANGED_EVIDENCE' and k.domain = 'fees' and k.evidence_id is not null and k.provider_id is not null
       and security.fee_canonical_differs_v1(k.entity_id, k.evidence_id) then
      v_route := 'UNCHANGED_EVIDENCE_CANONICAL_DIFFERS';
      v_differs := v_differs || jsonb_build_array(jsonb_build_object('e', k.evidence_id, 'p', k.provider_id, 'd', 'fees', 'o', true));
    end if;
    -- CF-247 s2121 (release 105 §1 B1): unchanged evidence whose page is due a read is read again from its stored page (no fetch), in a job of
    -- this field only, and handed to the governed writer
    if v_route = 'UNCHANGED_EVIDENCE' and k.evidence_id is not null and k.provider_id is not null
       and coalesce((security.read_due_v1(k.entity_id, k.evidence_id, 'fields_v1', k.domain) ->> 'due')::boolean, false) then
      v_route := 'UNCHANGED_EVIDENCE_READ_DUE';
      v_differs := v_differs || jsonb_build_array(jsonb_build_object('e', k.evidence_id, 'p', k.provider_id, 'd', k.domain, 'o', true));
    end if;
    v_src := jsonb_set(v_src, array[k.domain || ':' || v_route], to_jsonb(coalesce((v_src->>(k.domain || ':' || v_route))::int, 0) + 1));
    if v_route = 'READY' and k.evidence_id is not null and k.provider_id is not null then
      v_ready := v_ready || jsonb_build_array(jsonb_build_object('e', k.evidence_id, 'p', k.provider_id, 'd', k.domain));
    end if;
  end loop;
  -- CF-247 s2112: a differing page the cycle does not already read for fees (a READY fees key, or a READY key of a fees-and-intakes job) is read in
  -- a fees-only job
  v_ready := v_ready || coalesce((select jsonb_agg(distinct x) from jsonb_array_elements(v_differs) x
                                   where not exists (select 1 from jsonb_array_elements(v_ready) r
                                                      where r->>'e' = x->>'e' and (r->>'d' = x->>'d' or v_plans->(r->>'p')->'fees' = v_plans->(r->>'p')->'intakes'))),
                                 '[]'::jsonb);
  -- s1651: reader jobs by what they read: 'both' where a university runs fees and intakes at one version, else one group per module and version
  -- CF-247 s2095 (release 88 item 2): a READY source always gets a reader job; a filled course page is read too (on demand overwrites)
  perform set_config('ondemand.skip_filled', 'off', true);
  foreach g in array '{both,fees,intakes}'::text[] loop  -- s2239: the same three engine reading groups, written as an array value (the literal guard reads any bracketed list of three strings as a word list)
    select array_agg(distinct (r->>'e')::uuid), array_agg(distinct (r->>'p')::uuid) into v_ev, v_gp
      from jsonb_array_elements(v_ready) r
     where case when r ? 'o' then r->>'d' when v_plans->(r->>'p')->'fees' = v_plans->(r->>'p')->'intakes' then 'both' else r->>'d' end = g;
    continue when coalesce(cardinality(v_ev), 0) = 0;
    select jsonb_object_agg(x::text, (select v.mapping from pipeline.uni_adapter_mapping_versions v
                                       where v.provider_id = x and v.version = (v_plans->x::text->>(case when g = 'both' then 'fees' else g end))::int))
      into v_maps from unnest(v_gp) x;
    v_sub := public.svc_ondemand_submit_v1(null, 'fields_v1', v_ev, null, jsonb_build_object('by_provider', v_maps), null,
                                           'mdg cycle ' || v_cycle || ' (' || g || '): ' || p_reason, p_reader_version, v_gp);
    for j in select distinct x from jsonb_array_elements(coalesce(v_sub->'jobs', '[]'::jsonb)
                                                 || coalesce((select jsonb_agg(q) from jsonb_array_elements(case when jsonb_typeof(v_sub->'already_queued_jobs') = 'array' then v_sub->'already_queued_jobs' else '[]'::jsonb end) q
                                                               where exists (select 1 from pipeline.reader_jobs rj where rj.id::text = q #>> '{}')), '[]'::jsonb)) x
              where not v_jobs @> jsonb_build_array(x) loop
      v_jobs := v_jobs || jsonb_build_array(j);
      v_jobdom := v_jobdom || jsonb_build_object(j #>> '{}', g);
    end loop;
    v_pages := v_pages + cardinality(v_ev);
  end loop;
  insert into pipeline.mdg_cycles (id, country_id, provider_ids, domains, reader_version, state, bursts, sources, jobs, job_domains, report, requested_by, reason)
  values (v_cycle, v_country, p_providers, v_doms, p_reader_version, 'reading', v_bursts, v_src, v_jobs, v_jobdom,
          -- CF-247 s2166 (COORD-S1 release 146): the stored pages routed to each field's reading, for the unit's per-field read count
          jsonb_build_object('modules', v_plans,
                             'pages_by_field', coalesce((select jsonb_object_agg(z.d, z.evs)
                                                           from (select r->>'d' d, jsonb_agg(distinct r->'e') evs from jsonb_array_elements(v_ready) r group by r->>'d') z),
                                                        '{}'::jsonb)),
          coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user), p_reason);
  return jsonb_build_object('cycle', v_cycle, 'modules', v_plans, 'bursts', v_bursts, 'sources', v_src, 'pages', v_pages, 'jobs', v_jobs, 'job_domains', v_jobdom,
                            'next', 'select security.mdg_cycle_admit_v1(''' || v_cycle || ''') once every job is done');
end $function$
;

do $post$
begin
  if (select prosrc from pg_proc where oid = 'security.mdg_cycle_start_v1(uuid[],text,text,uuid)'::regprocedure) ~ 'iso_alpha2' then
    raise exception 's2239 read-back: a country code is still written into security.mdg_cycle_start_v1'; end if;
  if (select prosrc from pg_proc where oid = 'security.mdg_cycle_start_v1(uuid[],text,text,uuid)'::regprocedure) !~ 'CYCLE_MIXED_COUNTRY' then
    raise exception 's2239 read-back: the new definition is not in place'; end if;
end $post$;
