CREATE OR REPLACE FUNCTION security.d74_links_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_year integer := security.d74_reporting_year_v1();
  v_started timestamptz := clock_timestamp();
  v_cutoff timestamptz := clock_timestamp() + make_interval(secs => security.pipeline_num_v1('d74.link_tick_seconds', 25));
  v_countries text[] := array(select jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'd74.countries'), '[]'::jsonb)));
  v_qualified text; w record; v_checked jsonb := '[]'::jsonb; v_runs jsonb := '[]'::jsonb; r jsonb;
begin
  if security.pipeline_num_v1('d74.link_enabled', 1) <> 1 then return jsonb_build_object('skipped', 'd74.link_enabled is 0'); end if;
  if not pg_try_advisory_xact_lock(hashtext('d74-official-links-tick')) then return jsonb_build_object('busy', true); end if;
  select q.validator_md5 into v_qualified from pipeline.pilot_write_validator_qualifications q where q.verdict = 'pass' order by q.id desc limit 1;
  if v_qualified is distinct from security.pilot_write_validator_md5_v1() then
    return jsonb_build_object('status', 'held', 'reason', 'VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  for w in select b.id from pipeline.d74_field_batches b where b.field = 'official_link' and b.state = 'awaiting_readback'
            order by b.last_readback_at nulls first, b.created_at limit security.pipeline_num_v1('d74.link_readback_batches', 4)::integer loop
    exit when clock_timestamp() >= v_cutoff;
    v_checked := v_checked || jsonb_build_array(security.d74_validate_pending_v1(w.id, security.pipeline_num_v1('d74.link_readbacks_per_batch', 60)::integer));
  end loop;
  perform set_config('cf.d74_link_deadline', v_cutoff::text, true);
  for w in
    with refused as (
      select b.provider_id, count(distinct d.course_id) n
        from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
       where d.reason = 'OFFICIAL_COURSE_BINDING_MISSING' and b.field <> 'official_link'
         and b.created_at >= now() - make_interval(days => security.pipeline_num_v1('d74.link_refusal_lookback_days', 7)::integer)
       group by b.provider_id),
    last_run as (
      select b.provider_id, max(b.created_at) at from pipeline.d74_field_batches b where b.field = 'official_link' and b.reporting_year = v_year group by b.provider_id),
    gaps as (
      select c.provider_id from catalogue.courses c
       where c.lifecycle_status = 'active'
         and (nullif(btrim(coalesce(c.course_url, '')), '') is null
              or not exists (select 1 from catalogue.course_links l where l.course_id = c.id and l.link_type = 'official_course' and l.status = 'active'))
       group by c.provider_id),
    p as (
      select pr.id, coalesce(rf.n, 0) refused, lr.at last_run
        from catalogue.providers pr join ref.countries k on k.id = pr.country_id and k.iso_alpha2 = any (v_countries)
        left join refused rf on rf.provider_id = pr.id
        left join last_run lr on lr.provider_id = pr.id
       where pr.lifecycle_status = 'active' and (pr.id in (select g.provider_id from gaps g) or rf.n > 0) and security.engine_pick_ok_v1(pr.id))
    select p.id from p
     order by (p.last_run is null or p.last_run < now() - make_interval(hours => security.pipeline_num_v1('d74.link_retry_hours', 24)::integer)) desc,
              (p.refused > 0) desc, p.last_run nulls first, p.refused desc, p.id
     limit security.pipeline_num_v1('d74.link_providers_per_tick', 6)::integer
  loop
    exit when clock_timestamp() >= v_cutoff;
    r := security.d74_link_batch_v1(w.id, v_year, security.pipeline_num_v1('d74.link_rows_per_batch', 100)::integer);
    v_runs := v_runs || jsonb_build_array(r);
  end loop;
  perform security.d74_write_run_record_v1('d74-official-links', v_started, v_runs);
  return jsonb_build_object('runs', v_runs, 'checked', v_checked);
end $function$
