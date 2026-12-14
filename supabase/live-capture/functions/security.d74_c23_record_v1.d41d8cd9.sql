CREATE OR REPLACE FUNCTION security.d74_c23_record_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record; v jsonb; v_new integer := 0; v_again integer := 0; v_pass integer := 0;
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-c23-record')) then return jsonb_build_object('busy', true); end if;
  for r in
    select b.id, (c.batch_id is null) is_new from pipeline.d74_field_batches b
      left join pipeline.d74_c23_receipts c on c.batch_id = b.id
     where b.state in ('done', 'stopped')
       and exists (select from pipeline.d74_row_dispositions d where d.batch_id = b.id and d.receipt_id is not null)
       and (c.batch_id is null
            or (not c.all_pass and coalesce(b.completed_at, b.created_at)
                  > now() - make_interval(hours => security.pipeline_num_v1('d74.c23_recheck_hours', 48)::integer)))
     order by (c.batch_id is null) desc, c.recorded_at nulls first, b.created_at
     limit security.pipeline_num_v1('d74.c23_batches_per_run', 50)::integer
  loop
    v := security.d74_batch_c23_v1(r.id);
    insert into pipeline.d74_c23_receipts as x (batch_id, provider_id, field, reporting_year, job_id, batch_state, receipts, sources, refresh, readback, all_pass)
    values (r.id, (v->>'provider_id')::uuid, v->>'field', (v->>'reporting_year')::integer, (v->>'job_id')::uuid, v->>'state',
            v->'receipts', v->'sources', coalesce(v->'refresh', '{}'::jsonb), coalesce(v->'readback', '{}'::jsonb), (v->>'all_pass')::boolean)
    on conflict (batch_id) do update set batch_state = excluded.batch_state, receipts = excluded.receipts, sources = excluded.sources,
           refresh = excluded.refresh, readback = excluded.readback, all_pass = excluded.all_pass, evaluations = x.evaluations + 1, recorded_at = now();
    if r.is_new then v_new := v_new + 1; else v_again := v_again + 1; end if;
    if (v->>'all_pass')::boolean then v_pass := v_pass + 1; end if;
  end loop;
  return jsonb_build_object('recorded', v_new, 're_evaluated', v_again, 'passed', v_pass);
end $function$
