CREATE OR REPLACE FUNCTION security.d74_batch_c23_v1(p_batch uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  b pipeline.d74_field_batches%rowtype; v_n integer := greatest(security.pipeline_num_v1('d74.c23_detail_max', 25)::integer, 0);
  v_scope text; a jsonb; s jsonb; c jsonb; d jsonb; v_rb jsonb;
begin
  select * into b from pipeline.d74_field_batches x where x.id = p_batch;
  if b.id is null then raise exception 'INVALID_INPUT: no D74 batch' using errcode = '22023'; end if;
  -- the publication scope the batch's writes request (gdam_publish_v1): an intake row's closing date is published with the intakes
  v_scope := case b.field when 'deadline' then 'intakes' when 'duration' then 'course_facts' else b.field end;

  -- (a) a complete receipt for the batch's reader job
  select jsonb_build_object('job', b.job_id, 'route', r.route, 'state', r.state, 'items', r.items_total, 'results_ok', coalesce(r.results_ok, 0),
           'results_failed', coalesce(r.results_failed, 0), 'recorded_missing', coalesce(r.recorded_missing, 0), 'unaccounted', coalesce(r.unaccounted, 0),
           'results_unfenced', coalesce(r.results_unfenced, 0), 'pass', coalesce(r.complete, false))
    into a from (select 1) one left join pipeline.reader_job_receipts_v1 r on r.job_id = b.job_id;

  -- (b) a recorded outcome for every row judged (a verified row the batch did not carry to an outcome fails)
  select jsonb_build_object('rows', count(*), 'with_outcome', count(*) filter (where d0.reason is not null and d0.reason <> 'ROW_VERIFIED'),
           'admitted', count(*) filter (where d0.receipt_id is not null),
           'by_reason', coalesce((select jsonb_object_agg(z.reason, z.n) from (select d1.reason, count(*) n from pipeline.d74_row_dispositions d1
                                    where d1.batch_id = p_batch group by 1) z), '{}'::jsonb),
           'pass', count(*) > 0 and bool_and(d0.reason is not null and d0.reason <> 'ROW_VERIFIED'),
           'missing', coalesce((select jsonb_agg(jsonb_build_object('evidence_id', y.evidence_id, 'row', y.row_number)) from (select * from pipeline.d74_row_dispositions y
                                  where y.batch_id = p_batch and (y.reason is null or y.reason = 'ROW_VERIFIED') limit v_n) y), '[]'::jsonb))
    into s from pipeline.d74_row_dispositions d0 where d0.batch_id = p_batch;

  -- (c) an acknowledged refresh revision per admitted course
  with courses as (select distinct d2.course_id from pipeline.d74_row_dispositions d2 where d2.batch_id = p_batch and d2.receipt_id is not null and d2.course_id is not null),
  rev as (select k.course_id, r.state, r.acknowledged_at is not null acknowledged
            from courses k left join lateral (select x.state, x.acknowledged_at from pipeline.refresh_revisions x
                                               where x.course_id = k.course_id and x.projection_contract = 'courses' and x.scope_key = v_scope
                                                 and x.requested_at >= b.created_at order by x.input_revision desc limit 1) r on true)
  select jsonb_build_object('courses', count(*), 'acknowledged', count(*) filter (where acknowledged), 'scope', v_scope,
           'pass', case when count(*) = 0 then null else bool_and(acknowledged) end,
           'not_acknowledged', coalesce((select jsonb_agg(jsonb_build_object('course', y.course_id, 'state', coalesce(y.state, 'no revision')))
                                           from (select * from rev y where not y.acknowledged limit v_n) y), '[]'::jsonb))
    into c from rev;

  -- (d) read-back on Website v3 and Zoho v3 per admitted row
  select coalesce(jsonb_agg(jsonb_build_object('row_id', z.row_id, 'course_id', z.course_id, 'read_back', z.cls, 'reason', z.reason)), '[]'::jsonb) into v_rb
    from (select e.detail->>'row_id' row_id, d3.course_id, coalesce(rb.v->>'class', '?') cls, rb.v->>'reason' reason
            from pipeline.d74_row_dispositions d3
            join pipeline.admin_control_events e on e.id = d3.receipt_id
            left join lateral (select v.state, v.reason from pipeline.pilot_write_outcomes v where v.receipt_event_id = d3.receipt_id order by v.id desc limit 1) o on true
            cross join lateral (select case when b.field = 'fees' then security.fee_readback_v2((e.detail->>'row_id')::uuid)
                                            when b.field in ('intakes', 'deadline') then security.intake_readback_v1((e.detail->>'row_id')::uuid)
                                            else jsonb_build_object('class', case when o.state in ('valid', 'recovered') then 'showing' else coalesce(o.state, 'not_validated') end,
                                                                    'reason', o.reason) end v) rb
           where d3.batch_id = p_batch and d3.receipt_id is not null and coalesce(e.detail->>'row_id', '') ~ '^[0-9a-f-]{36}$') z;
  select jsonb_build_object('values', count(*), 'showing', count(*) filter (where y->>'read_back' = 'showing'),
           'pass', case when count(*) = 0 then null else bool_and(y->>'read_back' = 'showing') end,
           'not_showing', coalesce((select jsonb_agg(q.y) from (select y from jsonb_array_elements(v_rb) y where y->>'read_back' is distinct from 'showing' limit v_n) q), '[]'::jsonb))
    into d from jsonb_array_elements(v_rb) y;

  return jsonb_build_object('batch', p_batch, 'provider_id', b.provider_id, 'field', b.field, 'reporting_year', b.reporting_year, 'job_id', b.job_id,
    'state', b.state, 'receipts', a, 'sources', s, 'refresh', c, 'readback', d,
    'all_pass', coalesce((a->>'pass')::boolean, false) and coalesce((s->>'pass')::boolean, false) and coalesce((c->>'pass')::boolean, false)
                and coalesce((d->>'pass')::boolean, false) and b.state in ('done', 'stopped'));
end $function$
