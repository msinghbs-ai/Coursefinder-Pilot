-- CF-247 s1651 (S2-Build, 5 Dec 2026; renumbered from s1649, COORD-20261205-182; COORD-20261205-180 top item, COORD-20261205-170 (4)): the cycle runs each active module on its own, and the
--   daily cycle takes only modules bound to the confirmed intended build.
--   Why: s1648 activates one module at a time, so a university can have fees and intakes at different versions or only one active. The cycle start
--   needed both at one version, and the daily cycle's candidates took versions active from before the build was confirmed (Sydney v5, ANU v3;
--   COORD switched the daily cycle off at 22:59, events 95902 and 95903).
--   (a) New security.mdg_cycle_module_plan_v1(provider, build): read-only. For fees and intakes, the active version that runs, or null with the
--       reason it is skipped: NOT_ACTIVE; and when a build is named, NOT_BOUND_TO_BUILD (the version's qualification names another build or none),
--       BUILD_NOT_CONFIRMED (no live row in pipeline.reader_build_confirmations) or BOUND_BEFORE_CONFIRMATION (D53).
--   (b) security.mdg_cycle_start_v1 runs each university's modules from (a), with the build of p_reader_version: a burst per module over the
--       universities that run it; reader jobs grouped by what they read (a university whose fees and intakes run at one version reads once for
--       both, 'both'; otherwise one job group per module with that module's mapping version). It records the modules run (pipeline.mdg_cycles
--       domains, report.modules) and each job's module (new column job_domains). A named university with no module to run is refused, as before.
--   (c) security.mdg_cycle_admit_v1 admits from each job only the module it was started for (job_domains; a job without one, as in a cycle started
--       before this release, admits both, as now). Patched in place after an md5 pre-check; nothing else in it changes.
--   (d) security.mdg_daily_cycle_due_v1 takes as candidates the universities with at least one module that runs on cycle.intended_reader_build by
--       (a), and lists the universities left out with their reasons (excluded).
-- Replaces: security.mdg_cycle_start_v1 (md5 55d4abd1…), security.mdg_cycle_admit_v1 (md5 8f425294…), security.mdg_daily_cycle_due_v1 (md5 40e2830e…),
--   in place (same signatures).
-- Retires: the rule that a cycle needs fees and intakes active at one version.
-- One new column (pipeline.mdg_cycles.job_domains) and one new read-only function. No table, setting, cron or edge function. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.mdg_cycle_start_v1(uuid[],text,text,uuid)'::regprocedure)) <> '55d4abd13ad1791641a1f7d2aeec93c4' then raise exception 's1651 pre-check: security.mdg_cycle_start_v1'; end if;
  if md5(pg_get_functiondef('security.mdg_cycle_admit_v1(uuid)'::regprocedure)) <> '8f425294031d1e13f9c5f1baf6c227d3' then raise exception 's1651 pre-check: security.mdg_cycle_admit_v1'; end if;
  if md5(pg_get_functiondef('security.mdg_daily_cycle_due_v1()'::regprocedure)) <> '40e2830efa0418236e1fb81b87c1d6bd' then raise exception 's1651 pre-check: security.mdg_daily_cycle_due_v1'; end if;
end $pre$;

alter table pipeline.mdg_cycles add column if not exists job_domains jsonb not null default '{}'::jsonb;
comment on column pipeline.mdg_cycles.job_domains is 'CF-247 s1651: reader job id -> the module it was started for (fees, intakes or both); a job not named admits both';

create or replace function security.mdg_cycle_module_plan_v1(p_provider uuid, p_build text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m text; v integer; q jsonb; c timestamptz; v_out jsonb := '{}'::jsonb; v_skip jsonb := '{}'::jsonb; v_why text;
begin
  if p_build is not null then
    select k.confirmed_at into c from pipeline.reader_build_confirmations k where k.build = p_build and k.superseded_at is null order by k.confirmed_at desc limit 1;
  end if;
  foreach m in array array['fees', 'intakes'] loop
    v := null; q := null; v_why := null;
    select s.active_version into v from pipeline.mapping_module_state s where s.provider_id = p_provider and s.module = m;
    if v is null then v_why := 'NOT_ACTIVE';
    elsif p_build is not null then
      select coalesce(x.qualification, '{}'::jsonb) into q from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider and x.version = v;
      v_why := case when coalesce(q->>'reader_build', '') <> p_build then 'NOT_BOUND_TO_BUILD: v' || v || ' ' || coalesce(q->>'reader_build', 'none')
                    when c is null then 'BUILD_NOT_CONFIRMED: ' || p_build
                    when nullif(q->>'bound_at', '')::timestamptz is null or nullif(q->>'bound_at', '')::timestamptz < c then 'BOUND_BEFORE_CONFIRMATION: v' || v end;
    end if;
    if v_why is null then v_out := v_out || jsonb_build_object(m, v);
    else v_out := v_out || jsonb_build_object(m, null); v_skip := v_skip || jsonb_build_object(m, v_why); end if;
  end loop;
  return v_out || jsonb_build_object('skipped', v_skip);
end $function$;
comment on function security.mdg_cycle_module_plan_v1(uuid, text) is
  'CF-247 s1651: the fees and intakes mapping versions a cycle runs for a university (null with the reason when skipped; with a build named, only versions bound to it after its confirmation)';
revoke all on function security.mdg_cycle_module_plan_v1(uuid, text) from public, anon, authenticated;
grant execute on function security.mdg_cycle_module_plan_v1(uuid, text) to service_role;

create or replace function security.mdg_cycle_start_v1(p_providers uuid[], p_reason text, p_reader_version text DEFAULT NULL::text, p_country uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_cycle uuid := gen_random_uuid(); v_country uuid; p uuid; d text; g text; v_b jsonb; v_bursts jsonb := '{}'::jsonb; k record; v_o jsonb;
        v_src jsonb := '{}'::jsonb; v_build text; v_plan jsonb; v_plans jsonb := '{}'::jsonb; v_doms text[] := '{}'; v_pd uuid[];
        v_ready jsonb := '[]'::jsonb; v_ev uuid[]; v_gp uuid[]; v_maps jsonb; v_sub jsonb; v_jobs jsonb := '[]'::jsonb; v_jobdom jsonb := '{}'::jsonb;
        j jsonb; v_pages int := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  if coalesce(cardinality(p_providers), 0) = 0 then raise exception 'INVALID_INPUT: name the universities' using errcode = '22023'; end if;
  if p_reader_version is not null and p_reader_version !~ '^[a-z0-9-]+@[0-9a-f]{12}$' then raise exception 'INVALID_INPUT: reader version is <route>@<12-hex build>' using errcode = '22023'; end if;
  v_country := coalesce(p_country, (select c.id from ref.countries c where c.iso_alpha2 = 'AU'));
  v_build := substring(p_reader_version from '@([0-9a-f]{12})$');
  -- s1651: each university runs the modules that are active (and, with a build named, bound to it after its confirmation), each at its own version
  foreach p in array p_providers loop
    v_plan := security.mdg_cycle_module_plan_v1(p, v_build);
    if jsonb_typeof(v_plan->'fees') <> 'number' and jsonb_typeof(v_plan->'intakes') <> 'number' then
      raise exception 'INVALID_INPUT: university % has no module to run (%)', p, v_plan->'skipped' using errcode = '22023';
    end if;
    v_plans := v_plans || jsonb_build_object(p::text, v_plan);
  end loop;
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
    v_src := jsonb_set(v_src, array[k.domain || ':' || (v_o->>'routed')], to_jsonb(coalesce((v_src->>(k.domain || ':' || (v_o->>'routed')))::int, 0) + 1));
    if v_o->>'routed' = 'READY' and k.evidence_id is not null and k.provider_id is not null then
      v_ready := v_ready || jsonb_build_array(jsonb_build_object('e', k.evidence_id, 'p', k.provider_id, 'd', k.domain));
    end if;
  end loop;
  -- s1651: reader jobs by what they read: 'both' where a university runs fees and intakes at one version, else one group per module and version
  foreach g in array array['both', 'fees', 'intakes'] loop
    select array_agg(distinct (r->>'e')::uuid), array_agg(distinct (r->>'p')::uuid) into v_ev, v_gp
      from jsonb_array_elements(v_ready) r
     where case when v_plans->(r->>'p')->'fees' = v_plans->(r->>'p')->'intakes' then 'both' else r->>'d' end = g;
    continue when coalesce(cardinality(v_ev), 0) = 0;
    select jsonb_object_agg(x::text, (select v.mapping from pipeline.uni_adapter_mapping_versions v
                                       where v.provider_id = x and v.version = (v_plans->x::text->>(case when g = 'both' then 'fees' else g end))::int))
      into v_maps from unnest(v_gp) x;
    v_sub := public.svc_ondemand_submit_v1(null, 'fields_v1', v_ev, null, jsonb_build_object('by_provider', v_maps), null,
                                           'mdg cycle ' || v_cycle || ' (' || g || '): ' || p_reason, p_reader_version, v_gp);
    for j in select x from jsonb_array_elements(coalesce(v_sub->'jobs', '[]'::jsonb)) x loop
      v_jobs := v_jobs || jsonb_build_array(j);
      v_jobdom := v_jobdom || jsonb_build_object(j #>> '{}', g);
    end loop;
    v_pages := v_pages + cardinality(v_ev);
  end loop;
  insert into pipeline.mdg_cycles (id, country_id, provider_ids, domains, reader_version, state, bursts, sources, jobs, job_domains, report, requested_by, reason)
  values (v_cycle, v_country, p_providers, v_doms, p_reader_version, 'reading', v_bursts, v_src, v_jobs, v_jobdom, jsonb_build_object('modules', v_plans),
          coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user), p_reason);
  return jsonb_build_object('cycle', v_cycle, 'modules', v_plans, 'bursts', v_bursts, 'sources', v_src, 'pages', v_pages, 'jobs', v_jobs, 'job_domains', v_jobdom,
                            'next', 'select security.mdg_cycle_admit_v1(''' || v_cycle || ''') once every job is done');
end $function$;

-- (c) the admit takes from each job only the module it was started for
do $adm$
declare d text := pg_get_functiondef('security.mdg_cycle_admit_v1(uuid)'::regprocedure); o text;
begin
  o := $o$v_wrong int := 0; v_step jsonb;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1651: admit declare not found once'; end if;
  d := replace(d, o, $n$v_wrong int := 0; v_step jsonb; v_dom text;$n$);
  o := $o$    v_f := security.reader_job_admit_fees_governed_v1(jb::uuid, 'mdg_cycle:' || p_cycle);
    v_i := security.reader_job_admit_intakes_governed_v1(jb::uuid, 'mdg_cycle:' || p_cycle);$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1651: admit calls not found once'; end if;
  d := replace(d, o, $n$    v_dom := coalesce(cy.job_domains->>jb, 'both');  -- s1651: a job admits the module it was started for (a job not named: both)
    v_f := case when v_dom in ('fees', 'both') then security.reader_job_admit_fees_governed_v1(jb::uuid, 'mdg_cycle:' || p_cycle) end;
    v_i := case when v_dom in ('intakes', 'both') then security.reader_job_admit_intakes_governed_v1(jb::uuid, 'mdg_cycle:' || p_cycle) end;$n$);
  o := $o$    v_fees := v_fees || jsonb_build_array(jsonb_build_object('job', jb,$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1651: admit fees append not found once'; end if;
  d := replace(d, o, $n$    v_fees := v_fees || case when v_f is null then '[]'::jsonb else jsonb_build_array(jsonb_build_object('job', jb,$n$);
  o := $o$'readback', v_f->'admit'->'readback'));$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1651: admit fees append end not found once'; end if;
  d := replace(d, o, $n$'readback', v_f->'admit'->'readback')) end;$n$);
  o := $o$    v_int := v_int || jsonb_build_array(jsonb_build_object('job', jb,$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1651: admit intakes append not found once'; end if;
  d := replace(d, o, $n$    v_int := v_int || case when v_i is null then '[]'::jsonb else jsonb_build_array(jsonb_build_object('job', jb,$n$);
  o := $o$'readback', v_i->'admit'->'readback'));$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1651: admit intakes append end not found once'; end if;
  d := replace(d, o, $n$'readback', v_i->'admit'->'readback')) end;$n$);
  execute d;
end $adm$;

create or replace function security.mdg_daily_cycle_due_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_on boolean := security.pipeline_num_v1('mdg.daily_cycle_on', 0) >= 1;
        v_hour int := security.pipeline_num_v1('mdg.daily_cycle_hour', 2)::int;
        v_max int := security.pipeline_num_v1('mdg.daily_cycle_max_universities', 60)::int;
        v_now timestamp := now() at time zone 'Australia/Melbourne';  -- fixed: the platform day
        v_build text := (select s.value #>> '{}' from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.intended_reader_build');
        v_today boolean; v_provs uuid[] := '{}'; v_excl jsonb := '{}'::jsonb;
begin
  v_today := exists (select 1 from pipeline.mdg_cycles y where y.requested_by = 'mdg-daily-cycle'
                      and (y.started_at at time zone 'Australia/Melbourne')::date = v_now::date);
  if coalesce(v_build, '') ~ '^[0-9a-f]{12}$' then
    -- s1651: a university is a candidate when at least one of its modules runs on the intended build (bound to it after its confirmation)
    with u as (select s.provider_id, security.mdg_cycle_module_plan_v1(s.provider_id, v_build) plan
                 from (select distinct m.provider_id from pipeline.mapping_module_state m where m.active_version is not null) s
                where not exists (select 1 from pipeline.mdg_cycles y where y.state in ('reading', 'admitted', 'held') and s.provider_id = any (y.provider_ids)))
    select coalesce((select array_agg(z.provider_id order by z.n desc, z.provider_id) from (
                       select u.provider_id, (select count(*) from catalogue.courses c where c.provider_id = u.provider_id and c.lifecycle_status = 'active') n
                         from u where jsonb_typeof(u.plan->'fees') = 'number' or jsonb_typeof(u.plan->'intakes') = 'number'
                        order by 2 desc, 1 limit v_max) z), '{}'::uuid[]),
           coalesce((select jsonb_object_agg(u.provider_id::text, u.plan->'skipped') from u
                      where jsonb_typeof(u.plan->'fees') <> 'number' and jsonb_typeof(u.plan->'intakes') <> 'number'), '{}'::jsonb)
      into v_provs, v_excl;
  end if;
  return jsonb_build_object('on', v_on, 'hour', v_hour, 'melbourne_now', v_now, 'started_today', v_today, 'build', v_build,
                            'candidates', to_jsonb(v_provs), 'excluded', v_excl,
                            'due', v_on and extract(hour from v_now) >= v_hour and not v_today
                                   and cardinality(v_provs) > 0 and coalesce(v_build, '') ~ '^[0-9a-f]{12}$');
end $function$;
