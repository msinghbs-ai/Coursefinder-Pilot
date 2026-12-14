CREATE OR REPLACE FUNCTION security.d74_job_batches_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_limit integer, p_cutoff timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r jsonb; n int := 0; ids jsonb := '[]'::jsonb; v_max int := greatest(1, security.pipeline_num_v1('d74.batches_per_job_per_tick', 20)::int);
begin
  if p_field not in ('fees', 'english', 'intakes') then raise exception 'INVALID_INPUT: field %', p_field using errcode = '22023'; end if;
  loop
    r := case p_field when 'fees' then security.d74_fee_batch_v1(p_provider, p_job, p_year, p_limit)
                      when 'english' then security.d74_english_batch_v1(p_provider, p_job, p_year, p_limit)
                      else security.d74_intake_batch_v1(p_provider, p_job, p_year, p_limit) end;
    if r ? 'batch' then n := n + 1; ids := ids || jsonb_build_array(r->>'batch'); end if;
    exit when not (r ? 'batch') or coalesce(r->>'state', '') not in ('done', 'awaiting_readback') or n >= v_max or clock_timestamp() >= p_cutoff;
  end loop;
  return r || jsonb_build_object('batches', n, 'batch_ids', ids);
end $function$
