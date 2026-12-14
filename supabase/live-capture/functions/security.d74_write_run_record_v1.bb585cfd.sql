CREATE OR REPLACE FUNCTION security.d74_write_run_record_v1(p_tick text, p_started timestamp with time zone, p_admissions jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_ids uuid[]; v_rows int; v_ms int := round(extract(epoch from clock_timestamp() - p_started) * 1000)::int; v_lag numeric; v_share numeric; v_stops jsonb;
  v_year int := extract(year from (now() at time zone 'Australia/Melbourne'))::int + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int;
  v_since timestamptz := now() - make_interval(hours => security.pipeline_num_v1('d74.write_stop_window_hours', 24)::int);
begin
  v_ids := array(select distinct x::uuid from jsonb_array_elements(coalesce(p_admissions, '[]'::jsonb)) a
                   cross join lateral jsonb_array_elements_text(case when jsonb_typeof(a->'batch_ids') = 'array' then a->'batch_ids' else '[]'::jsonb end) x
                  where pg_input_is_valid(x, 'uuid'));
  select coalesce(jsonb_agg(jsonb_build_object('provider_id', s.provider_id, 'field', s.field, 'reason', s.why)), '[]'::jsonb) into v_stops
    from (select b.provider_id, b.field, security.d74_write_stop_v1(b.provider_id, b.field, v_year) why
            from (select distinct b.provider_id, b.field from pipeline.d74_field_batches b where b.reporting_year = v_year and b.created_at >= v_since) b) s
   where s.why is not null;
  if cardinality(v_ids) = 0 and jsonb_array_length(v_stops) = 0 then return; end if;
  select count(*) into v_rows from pipeline.d74_row_dispositions d where d.batch_id = any (v_ids) and d.reason = 'ADMITTED';
  select round(100.0 * count(*) filter (where o.st = 'invalid') / nullif(count(*), 0), 2) into v_share
    from pipeline.d74_field_batches b join pipeline.d74_row_dispositions d on d.batch_id = b.id and d.receipt_id is not null
    left join lateral (select v.state st from pipeline.pilot_write_outcomes v where v.receipt_event_id = d.receipt_id order by v.id desc limit 1) o on true
   where b.reporting_year = v_year and b.created_at >= v_since;
  select extract(epoch from now() - min(b.created_at)) into v_lag
    from pipeline.d74_field_batches b join pipeline.d74_row_dispositions d on d.batch_id = b.id and d.receipt_id is not null
   where b.reporting_year = v_year and b.created_at >= v_since
     and not exists (select from pipeline.pilot_write_outcomes v where v.receipt_event_id = d.receipt_id);
  insert into pipeline.d74_write_runs(tick, started_at, ms, batches, rows_written, seconds_per_1000_rows, validator_lag_seconds, invalid_share_pct, stops, detail)
  values (p_tick, p_started, v_ms, cardinality(v_ids), v_rows, case when v_rows > 0 then round(v_ms / 1000.0 * 1000 / v_rows, 2) end, round(v_lag, 1), v_share, v_stops,
          jsonb_build_object('batch_ids', to_jsonb(v_ids)));
end $function$
