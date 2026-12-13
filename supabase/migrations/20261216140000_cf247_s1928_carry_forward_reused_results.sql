-- CF-247 s1928: design change part I: carry-forward accepts sample pages already read OK on the confirmed build, and the re-read queue does the newest
-- qualified version per module first and skips superseded versions.
-- Approval by name, Platform Admin, 12 Dec 2026 07:59 AEDT, in the S1-Build-Admission chat: "the eight-part pull request in COORD-S1's 07:40 line (A to H),
-- plus part I: carry-forward accepts sample pages already read OK on the confirmed build instead of needing a fresh read (the submit route reuses those
-- results, so a fresh read never happens: Newcastle v41 stuck at 6 of 20), and the re-read queue does the newest qualified version per module first and
-- skips superseded versions."
-- Cause: carry-forward and the re-read queue looked for a result row stored BY a job of the version; when the submit route reuses a result already read on
-- the confirmed build, the version's job holds it only through reader_job_items.result_reader_version, so it was never counted and the page was asked again
-- and reused again. Now a result counts when a job of the university and version holds it that way. Carry-forward still requires every sampled output to
-- be identical (unchanged rule). security.mapping_requalify_wanted_v1: a version is wanted when it is a module's active version or the newest qualified
-- version holding that module's block; both functions skip the rest and take the newest version first.
-- Replaces: re-read requests a reused result could never answer; re-reads of superseded qualified versions
-- Retires: nothing
-- G1: no job. G2: no new value. G3: no consumer object. Nothing dropped or deleted. No security.d74_ function changed (D74 build key unchanged).

do $$
begin
  if (select md5(prosrc) from pg_proc where proname = 'mapping_qualification_carry_forward_v1' and pronamespace = 'security'::regnamespace) <> 'e9b03dd186db7521f4835e57f315678c' then
    raise exception 's1928: security.mapping_qualification_carry_forward_v1 is not the expected live body';
  end if;
  if (select md5(prosrc) from pg_proc where proname = 'mapping_requalify_reads_v1' and pronamespace = 'security'::regnamespace) <> 'ec9bd24817871bfa4d8a90bbe031b01e' then
    raise exception 's1928: security.mapping_requalify_reads_v1 is not the expected live body';
  end if;
end $$;

-- the reused-result lookup goes by stored page and route
create index if not exists reader_job_items_evidence_route_idx on pipeline.reader_job_items (evidence_id, route);

create or replace function security.mapping_requalify_wanted_v1(p_provider uuid, p_version integer)
returns boolean
language sql
stable
security definer
set search_path to ''
as $function$
  -- CF-247 s1928 (part I): the version is a module's active version, or the newest qualified or active version that holds a module's block
  select exists (select 1 from pipeline.mapping_module_state s where s.provider_id = p_provider and s.active_version = p_version)
      or exists (
        select 1 from unnest(array['fees', 'intakes', 'english', 'entry', 'scholarships']) m(module)  -- fixed: the module names security.workflow_requalify_block_v1 reads
         where (select max(v.version) from pipeline.uni_adapter_mapping_versions v
                 where v.provider_id = p_provider and v.state in ('qualified', 'active')
                   and security.workflow_requalify_block_v1(v.mapping, m.module) is not null) = p_version)
$function$;
revoke all on function security.mapping_requalify_wanted_v1(uuid, integer) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION security.mapping_qualification_carry_forward_v1(p_limit integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_build text := (select s.value #>> '{}' from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.intended_reader_build');
  v_conf record;
  v_limit integer := greatest(1, coalesce(p_limit, security.pipeline_num_v1('batch.mapping_carry_forward', 20)::integer));
  c record; it record;
  v_n integer; v_cov integer; v_same integer; v_job uuid; v_settings text; v_jobs jsonb; v_rq jsonb; v_rq_n integer := 0;  -- s1830
  v_rq_max integer := greatest(0, security.pipeline_num_v1('batch.mapping_auto_requalify', 3)::integer);  -- s1830: re-qualifications a run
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
       and security.mapping_requalify_wanted_v1(v.provider_id, v.version)  -- CF-247 s1928 (part I): the newest qualified version per module, or the active one
       and not exists (select 1 from pipeline.mapping_module_qualifications x where x.provider_id = v.provider_id and x.version = v.version
                        and x.reader_build = v_build and x.saved_at >= v_conf.confirmed_at)
       and (coalesce(v.qualification->>'reader_build', '') <> v_build or nullif(v.qualification->>'bound_at', '')::timestamptz < v_conf.confirmed_at)
     order by v.version desc, (v.state = 'active') desc, v.provider_id  -- CF-247 s1928: newest first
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
        -- CF-247 s1928 (part I): a result on the confirmed build counts when a job of this university and version holds it, whether that job read the page
        -- itself or the submit route gave it the result already read (reader_job_items.result_reader_version); the output must still be identical below
        select i1.job_id, r1.recorded_at, r1.output - 'request_id' - 'reader' o
          from pipeline.reader_job_items i1
          join pipeline.reader_job_results r1 on r1.evidence_id = i1.evidence_id and r1.route = i1.route and r1.reader_version = i1.result_reader_version
          join pipeline.reader_job_manifests mf on mf.job_id = i1.job_id
         where i1.evidence_id = q0.evidence_id and i1.route = q0.route and r1.evidence_sha256 is not distinct from q0.evidence_sha256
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

CREATE OR REPLACE FUNCTION security.mapping_requalify_reads_v1(p_limit integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_build text := (select s.value #>> '{}' from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.intended_reader_build');
  v_conf record;
  v_limit integer := greatest(1, coalesce(p_limit, security.pipeline_num_v1('batch.mapping_requalify_reads', 20)::integer));
  v_hours numeric := security.pipeline_num_v1('mapping.requalify_resubmit_hours', 24);
  v_secs numeric := security.pipeline_num_v1('mapping.requalify_run_seconds', 40);
  v_t0 timestamptz := clock_timestamp(); v_t1 timestamptz; v_more boolean := false;
  c record; g record; v_year integer; r jsonb;
  v_out jsonb := '[]'::jsonb; v_jobs integer := 0; v_items integer := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if coalesce(v_build, '') !~ '^[0-9a-f]{12}$' then return jsonb_build_object('held', 'NO_INTENDED_BUILD'); end if;  -- fixed: a reader build id is 12 hex
  select * into v_conf from pipeline.reader_build_confirmations x where x.build = v_build and x.superseded_at is null order by x.confirmed_at desc limit 1;
  if v_conf.id is null then return jsonb_build_object('held', 'BUILD_NOT_CONFIRMED', 'build', v_build); end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247.mapping_requalify_reads')) then return jsonb_build_object('skipped', 'another run is in progress'); end if;

  for c in
    select v.provider_id, v.version, v.mapping,
           coalesce((select x.result from pipeline.mapping_module_qualifications x where x.provider_id = v.provider_id and x.version = v.version
                      and (v.qualified_at is null or x.saved_at > v.qualified_at) order by x.saved_at desc limit 1),
                    v.qualification->'against_admitted', v.qualification->'against_pilot') r
      from pipeline.uni_adapter_mapping_versions v
     where v.state in ('qualified', 'active')
       and security.mapping_requalify_wanted_v1(v.provider_id, v.version)  -- CF-247 s1928 (part I): superseded qualified versions are skipped
       and v.mapping ? 'patterns'  -- a field mapping; a page-text-only version has nothing for the field reader to compare and needs a new qualification
       and not exists (select 1 from pipeline.mapping_module_qualifications x where x.provider_id = v.provider_id and x.version = v.version
                        and x.reader_build = v_build and x.saved_at >= v_conf.confirmed_at)
       and (coalesce(v.qualification->>'reader_build', '') <> v_build or nullif(v.qualification->>'bound_at', '')::timestamptz < v_conf.confirmed_at)
       and not exists (select 1 from pipeline.mapping_requalify_reads q where q.provider_id = v.provider_id and q.version = v.version and q.build = v_build
                        and q.submitted_at > now() - make_interval(hours => v_hours::integer))
     order by v.version desc, (v.state = 'active') desc, v.provider_id  -- CF-247 s1928: the newest version first
     limit v_limit
  loop
    if clock_timestamp() - v_t0 > make_interval(secs => v_secs::double precision) then v_more := true; exit; end if;
    if c.r is null or not pg_input_is_valid(c.r->>'job', 'uuid') or coalesce((c.r->>'passed')::boolean, false) is not true then continue; end if;
    select m.fee_year into v_year from pipeline.reader_job_manifests m where m.job_id = (c.r->>'job')::uuid;
    -- the qualifying job's items with no result on the confirmed build from a job on this university and version (as s1819 compares)
    for g in
      select q0.route, array_agg(distinct q0.evidence_id) ids
        from (select r0.evidence_id, r0.evidence_sha256, r0.route
                from pipeline.reader_job_items i0
                join pipeline.reader_job_results r0 on r0.evidence_id = i0.evidence_id and r0.route = i0.route and r0.reader_version = i0.result_reader_version
               where i0.job_id = (c.r->>'job')::uuid and r0.status = 'ok') q0
       where not exists (  -- CF-247 s1928 (part I): a result the submit route reused for a job of this version counts as read
               select 1 from pipeline.reader_job_items i1
                 join pipeline.reader_job_results r1 on r1.evidence_id = i1.evidence_id and r1.route = i1.route and r1.reader_version = i1.result_reader_version
                 join pipeline.reader_job_manifests mf on mf.job_id = i1.job_id
                where i1.evidence_id = q0.evidence_id and i1.route = q0.route and r1.evidence_sha256 is not distinct from q0.evidence_sha256
                  and r1.status = 'ok' and r1.reader_build = v_build
                  and exists (select 1 from jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) mp
                               where mp->>'provider_id' = c.provider_id::text and mp->>'mapping_version' = c.version::text))
         and q0.route in ('fields_v1', 'pdf_tables', 'calendar_v1', 'page_text_v1')  -- fixed: the stored-page routes public.svc_ondemand_submit_v1 reads
       group by q0.route
    loop
      begin
        v_t1 := clock_timestamp();
        perform set_config('ondemand.skip_filled', 'off', true);  -- PR M: a qualification read is never skipped
        r := public.svc_ondemand_submit_v1(c.provider_id, g.route, g.ids, null,
               jsonb_build_object('by_provider', jsonb_build_object(c.provider_id::text, c.mapping)), v_year,
               format('s1820 item 7: read sampled items of mapping v%s on confirmed build %s for carry-forward', c.version, v_build));
        insert into pipeline.mapping_requalify_reads(provider_id, version, build, from_job, route, items, submitted)
        values (c.provider_id, c.version, v_build, (c.r->>'job')::uuid, g.route, cardinality(g.ids), r);
        v_jobs := v_jobs + coalesce(jsonb_array_length(r->'jobs'), 0); v_items := v_items + cardinality(g.ids);
        v_out := v_out || jsonb_build_array(jsonb_build_object('provider_id', c.provider_id, 'version', c.version, 'route', g.route, 'items', cardinality(g.ids), 'jobs', r->'jobs',
                                                     'ms', (extract(epoch from clock_timestamp() - v_t1) * 1000)::integer));
      exception when others then
        -- kept, so a refused version waits the resubmit window like a submitted one
        insert into pipeline.mapping_requalify_reads(provider_id, version, build, from_job, route, items, submitted)
        values (c.provider_id, c.version, v_build, (c.r->>'job')::uuid, g.route, cardinality(g.ids), jsonb_build_object('refused', left(sqlerrm, 300)));
        v_out := v_out || jsonb_build_array(jsonb_build_object('provider_id', c.provider_id, 'version', c.version, 'route', g.route, 'refused', left(sqlerrm, 300)));
      end;
    end loop;
  end loop;
  if v_items > 0 then
    insert into pipeline.admin_control_events(area, action, target, detail, actor)
    values ('mapping', 'qualification_requalify_reads', 'build ' || v_build,
            jsonb_build_object('decision', 'COORD-20261208-441: sampled items read on the confirmed build for carry-forward', 'build', v_build, 'confirmation', v_conf.id,
                               'items', v_items, 'jobs', v_jobs, 'submissions', v_out), null);
  end if;
  return jsonb_build_object('build', v_build, 'items', v_items, 'jobs', v_jobs, 'stopped_for_time', v_more, 'submissions', v_out);
end $function$;
