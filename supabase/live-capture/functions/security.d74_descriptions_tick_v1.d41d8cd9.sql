CREATE OR REPLACE FUNCTION security.d74_descriptions_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_year integer := security.d74_reporting_year_v1();
  v_started timestamptz := clock_timestamp();
  v_cutoff timestamptz := clock_timestamp() + make_interval(secs => security.pipeline_num_v1('d74.description_tick_seconds', 25));
  v_countries text[] := array(select jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'd74.countries'), '[]'::jsonb)));
  v_qualified text; w record; v_checked jsonb := '[]'::jsonb; v_runs jsonb := '[]'::jsonb;
begin
  if security.pipeline_num_v1('d74.description_enabled', 1) <> 1 then return jsonb_build_object('skipped', 'd74.description_enabled is 0'); end if;
  if not pg_try_advisory_xact_lock(hashtext('d74-descriptions-tick')) then return jsonb_build_object('busy', true); end if;
  select q.validator_md5 into v_qualified from pipeline.pilot_write_validator_qualifications q where q.verdict = 'pass' order by q.id desc limit 1;
  if v_qualified is distinct from security.pilot_write_validator_md5_v1() then
    return jsonb_build_object('status', 'held', 'reason', 'VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  for w in select b.id from pipeline.d74_field_batches b where b.field = 'description' and b.state = 'awaiting_readback'
            order by b.last_readback_at nulls first, b.created_at limit security.pipeline_num_v1('d74.description_readback_batches', 4)::integer loop
    exit when clock_timestamp() >= v_cutoff;
    v_checked := v_checked || jsonb_build_array(security.d74_validate_pending_v1(w.id, security.pipeline_num_v1('d74.link_readbacks_per_batch', 60)::integer));
  end loop;
  perform set_config('cf.d74_description_deadline', v_cutoff::text, true);
  for w in
    with gaps as (
      select c.provider_id from catalogue.courses c
       where c.lifecycle_status = 'active' and nullif(btrim(coalesce(c.description, '')), '') is null
         and exists (select 1 from catalogue.course_links l where l.course_id = c.id and l.link_type = 'official_course' and l.status = 'active')
       group by c.provider_id),
    last_run as (select b.provider_id, max(b.created_at) at from pipeline.d74_field_batches b where b.field = 'description' group by b.provider_id)
    select pr.id from catalogue.providers pr join ref.countries k on k.id = pr.country_id and k.iso_alpha2 = any (v_countries)
      join gaps g on g.provider_id = pr.id left join last_run lr on lr.provider_id = pr.id
     where pr.lifecycle_status = 'active' and security.engine_pick_ok_v1(pr.id)
     order by lr.at nulls first, pr.id
     limit security.pipeline_num_v1('d74.description_providers_per_tick', 4)::integer
  loop
    exit when clock_timestamp() >= v_cutoff;
    v_runs := v_runs || jsonb_build_array(security.d74_description_batch_v1(w.id, v_year, security.pipeline_num_v1('d74.description_rows_per_batch', 60)::integer));
  end loop;
  perform security.d74_write_run_record_v1('d74-descriptions', v_started, v_runs);
  return jsonb_build_object('runs', v_runs, 'checked', v_checked);
end $function$
