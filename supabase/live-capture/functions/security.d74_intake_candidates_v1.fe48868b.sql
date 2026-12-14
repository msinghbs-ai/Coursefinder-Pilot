CREATE OR REPLACE FUNCTION security.d74_intake_candidates_v1(p_year integer, p_limit integer)
 RETURNS TABLE(provider_id uuid, job_id uuid, priority_rank integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_limit integer := greatest(0, least(coalesce(p_limit, 0), security.pipeline_num_v1('d74.intake_jobs_per_tick', 2)::integer));
  v_since timestamptz := now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer);
  v_build text;
  v_found integer := 0;
  v_key text;
  v_default boolean;
  v_job uuid;
  v_pids uuid[];
  v_jobs uuid[];
  v_fins timestamptz[];
  v_countries text[] := array(select jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'd74.countries'), '[]'::jsonb)));  -- Rule 0 item 7
  uni record;
begin
  if v_limit = 0 then return; end if;
  -- gold1-fix item 1: one pass over the reader jobs in the look-back; each job's universities are read once from its manifest
  select coalesce(array_agg(x.pid), '{}'), coalesce(array_agg(x.jid), '{}'), coalesce(array_agg(x.fin), '{}') into v_pids, v_jobs, v_fins
    from (select distinct (map->>'provider_id')::uuid pid, j.id jid, coalesce(j.finished_at, j.created_at) fin
            from pipeline.reader_jobs j
            join pipeline.reader_job_manifests manifest on manifest.job_id = j.id and manifest.fee_year = p_year
            cross join lateral jsonb_array_elements(case when jsonb_typeof(manifest.mappings) = 'array' then manifest.mappings else '[]'::jsonb end) map
           where j.route = 'fields_v1' and j.state = 'done' and coalesce(j.finished_at, j.created_at) >= v_since
             and pg_input_is_valid(map->>'provider_id', 'uuid')) x;
  if cardinality(v_pids) = 0 then return; end if;
  v_build := security.d74_build_key_v1();
  -- the universities with a job in the look-back, in the existing priority order
  for uni in
    select u.* from (
      select p.id pid, priority.priority_rank rnk,
             greatest((select b.created_at from pipeline.d74_field_batches b where (b.reporting_year, b.field, b.provider_id) = (p_year, 'intakes', p.id)
               order by b.created_at desc limit 1),
               (select max(j.last_judged_at) from pipeline.d74_job_judgements j where j.provider_id = p.id and j.field = 'intakes' and j.reporting_year = p_year)) last_batch_at  /* CF-247 PR O: the last attempt (batch or judgement) */
        from (select distinct x.pid from unnest(v_pids) x(pid)) r
        join catalogue.providers p on p.id = r.pid and p.lifecycle_status = 'active'
        join ref.countries c on c.id = p.country_id and c.iso_alpha2 = any (v_countries)
        join ref.provider_types t on t.id = p.provider_type_id and t.code in ('university', 'university_college')
        left join pipeline.d74_intake_priority priority on priority.provider_id = p.id
       where security.d74_write_stop_v1(p.id, 'intakes', p_year) is null and security.engine_pick_ok_v1(p.id)) u  /* s1888 Engine control: paused or not the kicked university */  -- CF-247 PR N: a pending read-back gates nothing; only the stop rule
     order by (u.last_batch_at is null and u.rnk is not null) desc, u.last_batch_at nulls first, u.rnk nulls last, u.pid
  loop
    v_key := security.d74_job_inputs_key_v1(uni.pid, 'intakes', p_year, v_build);
    v_default := coalesce(security.d74_active_mapping_v1(uni.pid, 'intakes')->'calendar'->>'default_intakes', '') = 'true';  -- s1767 (D80)
    -- the one job to judge next: a pending official-link re-check first, then a job never judged, then the job judged longest ago; newest first
    -- among equals (PR-A A6). The other tests run after the order is set, job by job, and stop at the first job that passes.
    v_job := null;
    select cand.jid into v_job from (
      select u.jid, u.fin,
             security.d74_official_link_recheck_ready_v1(uni.pid, u.jid, p_year, 'intakes') ready,
             security.d74_ready_rows_v1(uni.pid, u.jid, 'intakes', p_year, v_key) ready_rows,  -- CF-247 PR O: proved rows not yet written
             (select max(b.created_at) from pipeline.d74_field_batches b
               where (b.reporting_year, b.field, b.provider_id, b.job_id) = (p_year, 'intakes', uni.pid, u.jid)) last_job_batch_at
        from unnest(v_pids, v_jobs, v_fins) u(pid, jid, fin)
       where u.pid = uni.pid
       order by ready desc, ready_rows desc, last_job_batch_at nulls first, u.fin desc, u.jid
      offset 0) cand
     where security.d74_job_mapping_qualified_v1(uni.pid, cand.jid)  -- s1811 (item 9): only jobs on a qualified or active mapping version
       and (cand.ready or not security.d74_job_settled_v1(uni.pid, cand.jid, 'intakes', p_year, v_key))  -- gold1-fix item 2
       and exists (select from pipeline.reader_job_item_results r where r.job_id = cand.jid and r.status = 'ok'
                     and (v_default or case when jsonb_typeof(r.output->'intakes') = 'array' then jsonb_array_length(r.output->'intakes') > 0 else false end))
     limit 1;
    if v_job is not null then
      provider_id := uni.pid; job_id := v_job; priority_rank := uni.rnk;
      return next;
      v_found := v_found + 1;
      exit when v_found >= v_limit;
    end if;
  end loop;
end $function$
