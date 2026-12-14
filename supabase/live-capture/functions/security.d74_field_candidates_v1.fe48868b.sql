CREATE OR REPLACE FUNCTION security.d74_field_candidates_v1(p_year integer, p_limit integer)
 RETURNS TABLE(provider_id uuid, job_id uuid, field text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_limit integer := greatest(0, least(coalesce(p_limit, 0), 2 * security.pipeline_num_v1('d74.field_jobs_per_tick', 2)::integer));  -- v7.2 close: for each of the two fields (fixed: fees and English)
  v_per_field integer := security.pipeline_num_v1('d74.field_jobs_per_tick', 2)::integer;  -- v7.2 close
  v_fee_n integer := 0; v_eng_n integer := 0;  -- v7.2 close
  v_since timestamptz := now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer);
  v_build text;
  v_found integer := 0;
  v_key text;
  v_job uuid;
  v_pids uuid[];
  v_jobs uuid[];
  v_fins timestamptz[];
  v_countries text[] := array(select jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'd74.countries'), '[]'::jsonb)));  -- Rule 0 item 7
  pair record;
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
  -- each (university, field) with a job in the look-back, in the existing priority order
  for pair in
    select x.* from (
      select p.id pid, f.fld, f.okey, priority.priority_rank rnk,
             greatest((select b.created_at from pipeline.d74_field_batches b where (b.reporting_year, b.field, b.provider_id) = (p_year, f.fld, p.id)
               order by b.created_at desc limit 1),
               (select max(j.last_judged_at) from pipeline.d74_job_judgements j where j.provider_id = p.id and j.field = f.fld and j.reporting_year = p_year)) last_batch_at  /* CF-247 PR O: the last attempt (batch or judgement) */
        from (select distinct x.pid from unnest(v_pids) x(pid)) r
        join catalogue.providers p on p.id = r.pid and p.lifecycle_status = 'active'
        join ref.countries country on country.id = p.country_id and country.iso_alpha2 = any (v_countries)
        join ref.provider_types typ on typ.id = p.provider_type_id and typ.code in ('university', 'university_college')
        left join pipeline.d74_intake_priority priority on priority.provider_id = p.id
        cross join (values ('fees', 'fee'), ('english', 'ielts')) f(fld, okey)
       where security.d74_write_stop_v1(p.id, f.fld, p_year) is null and security.engine_pick_ok_v1(p.id)) x  /* s1888 Engine control */  -- CF-247 PR N: a pending read-back gates nothing; only the stop rule
     order by case
         when x.last_batch_at is not null then 3
         when x.rnk is not null then 0
         when x.fld = 'fees' and exists (select from pipeline.mapping_module_state m
           where m.provider_id = x.pid and m.module = 'intakes' and m.active_version is not null)
           and not exists (select from pipeline.mapping_module_state m
             where m.provider_id = x.pid and m.module = 'fees' and m.active_version is not null) then 1
         else 2 end,
       x.last_batch_at nulls first, x.rnk nulls last, (x.fld = 'fees') desc, x.pid, x.fld
  loop
    continue when (case pair.fld when 'fees' then v_fee_n else v_eng_n end) >= v_per_field;  -- v7.2 close: a field whose share is full looks no further
    v_key := security.d74_job_inputs_key_v1(pair.pid, pair.fld, p_year, v_build);
    v_job := null;
    select cand.jid into v_job from (
      select u.jid, u.fin, security.d74_official_link_recheck_ready_v1(pair.pid, u.jid, p_year, pair.fld) ready,
             security.d74_ready_rows_v1(pair.pid, u.jid, pair.fld, p_year, v_key) ready_rows  -- CF-247 PR O: proved rows not yet written
        from unnest(v_pids, v_jobs, v_fins) u(pid, jid, fin)
       where u.pid = pair.pid
       order by ready desc, ready_rows desc, u.fin desc, u.jid
      offset 0) cand
     where security.d74_job_mapping_qualified_v1(pair.pid, cand.jid)  -- s1811 (item 9): only jobs on a qualified or active mapping version
       and (cand.ready or not security.d74_job_settled_v1(pair.pid, cand.jid, pair.fld, p_year, v_key))  -- gold1-fix item 2
       and exists (select from pipeline.reader_job_item_results r where r.job_id = cand.jid and r.status = 'ok'
                     and jsonb_typeof(r.output->pair.okey) = 'object')
     limit 1;
    if v_job is not null and (case pair.fld when 'fees' then v_fee_n else v_eng_n end) < v_per_field then  -- v7.2 close: at most the setting a field
      if pair.fld = 'fees' then v_fee_n := v_fee_n + 1; else v_eng_n := v_eng_n + 1; end if;
      provider_id := pair.pid; job_id := v_job; field := pair.fld;
      return next;
      v_found := v_found + 1;
      exit when v_found >= v_limit;
    end if;
  end loop;
end $function$
