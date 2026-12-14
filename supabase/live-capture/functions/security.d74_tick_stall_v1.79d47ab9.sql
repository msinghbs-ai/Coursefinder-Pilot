CREATE OR REPLACE FUNCTION security.d74_tick_stall_v1(p_tick text, p_candidates integer, p_batched integer, p_readbacks integer, p_started timestamp with time zone, p_detail jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_ms integer := round(extract(epoch from clock_timestamp() - p_started) * 1000)::integer;
begin
  insert into pipeline.d74_tick_stalls (tick, candidates, batched, readbacks, elapsed_ms, detail)
  values (p_tick, coalesce(p_candidates, 0), coalesce(p_batched, 0), coalesce(p_readbacks, 0), v_ms, coalesce(p_detail, '{}'::jsonb));
  perform security.platform_alerts_add_v1(null, 'd74_tick_timed_out:' || p_tick, 'raised', 'warning',
    '[StudySearch] ' || p_tick || ' ran out of time and batched nothing',
    p_tick || ' had ' || coalesce(p_candidates, 0) || ' job(s) to judge but its time ran out after ' || v_ms || ' ms with nothing batched ('
      || coalesce(p_readbacks, 0) || ' read-back(s) checked). See pipeline.d74_tick_stalls.',
    'd74-tick-timeout:' || p_tick || ':' || to_char(date_trunc('hour', now(), 'UTC'), 'YYYYMMDDHH24'));
end $function$
