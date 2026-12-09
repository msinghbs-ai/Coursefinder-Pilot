-- CF-247 v7.2 PR-A item A8 (9 Dec 2026, COORD build agent; PR-A approved by name by the Platform Admin 9 Dec 2026 17:45 AEDT; closes A6/F3 of the
-- alignment matrix: "D74 admissions record no C23 receipt").
-- C23 receipts for D74 admissions, reusing the C23 machinery of the MDG cycles (security.mdg_cycle_c23_evidence_v1): for every D74 batch that
-- wrote at least one value, once its read-back is settled (done or stopped), the four C23 parts are recorded in pipeline.d74_c23_receipts:
--   (a) a complete receipt for the batch's reader job (pipeline.reader_job_receipts_v1, as for a cycle's jobs);
--   (b) a source outcome per key: every row the batch judged has its recorded disposition (a ROW_VERIFIED row left without an outcome fails);
--   (c) an acknowledged refresh revision per admitted course (pipeline.refresh_revisions, contract courses, the batch's publication scope,
--       requested at or after the batch);
--   (d) a read-back showing on Website v3 and Zoho v3 per admitted row: fees by security.fee_readback_v2, intake rows (intakes and closing
--       dates) by security.intake_readback_v1, as the cycles do; other fields by the write validator's consumer read-back outcome.
-- A batch that does not pass yet is evaluated again each run until d74.c23_recheck_hours after it ended; the record keeps the latest verdict.
-- Rollup target d74-c23-receipts (catalogued); public.admin_d74_c23_v1 reads the records.
-- G1: one rollup target, no cron job. G2: every number is a pipeline setting. G3: no consumer object (the read-back functions are only read).
-- No catalogue value. Nothing dropped or deleted.
-- Replaces: nothing (D74 admissions had no C23 receipt). Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the table changes

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,section,used_by,sort,reason) values
('pipeline','d74.c23_batches_per_run','C23 receipts: D74 batches a run',
  'How many D74 batches with written values one C23 receipt run records or re-evaluates.',
  'number','50'::jsonb,1,1000,'batches','D74','security.d74_c23_record_v1 (rollup target d74-c23-receipts)',3618,'CF-247 PR-A A8'),
('pipeline','d74.c23_recheck_hours','C23 receipts: re-evaluate a failing batch for',
  'Hours after a D74 batch ends during which a C23 receipt that does not pass yet is evaluated again (a refresh or read-back may still be catching up).',
  'number','48'::jsonb,1,720,'hours','D74','security.d74_c23_record_v1',3619,'CF-247 PR-A A8'),
('pipeline','d74.c23_detail_max','C23 receipts: rows listed per failing part',
  'How many failing rows a C23 receipt lists for each part.',
  'number','25'::jsonb,0,500,'rows','D74','security.d74_batch_c23_v1',3620,'CF-247 PR-A A8')
on conflict (toolset_key,key) do nothing;

create table if not exists pipeline.d74_c23_receipts (
  batch_id uuid primary key references pipeline.d74_field_batches(id),
  provider_id uuid not null,
  field text not null,
  reporting_year integer not null,
  job_id uuid,
  batch_state text not null,
  receipts jsonb not null,
  sources jsonb not null,
  refresh jsonb not null,
  readback jsonb not null,
  all_pass boolean not null,
  evaluations integer not null default 1,
  first_recorded_at timestamptz not null default now(),
  recorded_at timestamptz not null default now()
);
comment on table pipeline.d74_c23_receipts is 'CF-247 PR-A A8: the C23 acceptance of each D74 batch that wrote values: (a) a complete receipt for its reader job, (b) a recorded outcome for every row it judged, (c) an acknowledged refresh revision per admitted course, (d) a read-back showing on Website v3 and Zoho v3 per admitted row. Written by security.d74_c23_record_v1; the latest verdict is kept.';
create index if not exists d74_c23_receipts_pass_idx on pipeline.d74_c23_receipts (all_pass, recorded_at);
alter table pipeline.d74_c23_receipts enable row level security;
revoke all on table pipeline.d74_c23_receipts from public, anon, authenticated;

-- the four C23 parts of one D74 batch
create or replace function security.d74_batch_c23_v1(p_batch uuid)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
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
end $function$;
revoke all on function security.d74_batch_c23_v1(uuid) from public, anon, authenticated, service_role;

-- record (and re-evaluate) the C23 receipts of settled D74 batches that wrote values
create or replace function security.d74_c23_record_v1()
returns jsonb language plpgsql security definer set search_path to ''
as $function$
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
end $function$;
revoke all on function security.d74_c23_record_v1() from public, anon, authenticated, service_role;

-- read: one batch, or the latest receipts with a count of passing and failing by field
create or replace function public.admin_d74_c23_v1(p_batch uuid)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 3 then raise exception 'assigned StudySearch role required' using errcode = '42501'; end if;
  if p_batch is not null then return security.d74_batch_c23_v1(p_batch); end if;
  return jsonb_build_object(
    'by_field', coalesce((select jsonb_object_agg(z.field, jsonb_build_object('batches', z.n, 'passed', z.p)) from
                          (select x.field, count(*) n, count(*) filter (where x.all_pass) p from pipeline.d74_c23_receipts x group by 1) z), '{}'::jsonb),
    'latest', coalesce((select jsonb_agg(to_jsonb(y) order by y.recorded_at desc) from
                        (select * from pipeline.d74_c23_receipts order by recorded_at desc limit 50) y), '[]'::jsonb));  -- fixed: the screen's latest receipts
end $function$;
revoke all on function public.admin_d74_c23_v1(uuid) from public, anon;
grant execute on function public.admin_d74_c23_v1(uuid) to authenticated, service_role;

insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values('d74-c23-receipts',null,'select security.d74_c23_record_v1()',md5('select security.d74_c23_record_v1()'),
 '8-59/10 * * * *','A',12,true,'live',20000,interval '1 hour','PR-A A8: C23 receipts (job receipt, outcome per row, acknowledged revision, consumer read-back) for D74 batches that wrote values.')
on conflict do nothing;
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('d74-c23-receipts','Platform upkeep',31,'C23 receipts for D74 admissions',
 'Records, for every settled D74 batch that wrote values, the C23 acceptance: a complete reader job receipt, an outcome for every row, an acknowledged refresh revision per admitted course and a read-back showing on Website v3 and Zoho v3 per admitted row.',6,true,null)
on conflict do nothing;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('table', 'pipeline.d74_c23_receipts', 'L4 admit', 'Admission', 'C23 acceptance per D74 batch', 'active', '{}'::text[], 'PR-A A8', 'v7.2'),
  ('function', 'security.d74_batch_c23_v1', 'L4 admit', 'Admission', 'The four C23 parts of one D74 batch', 'active', '{}'::text[], 'PR-A A8', 'v7.2'),
  ('function', 'security.d74_c23_record_v1', 'L4 admit', 'Admission', 'Records C23 receipts of settled D74 batches (rollup target)', 'active', '{}'::text[], 'PR-A A8', 'v7.2'),
  ('job', 'd74-c23-receipts', 'L4 admit', 'Admission', 'Rollup target: C23 receipts for D74 admissions, every 10 minutes', 'active', '{}'::text[], 'PR-A A8', 'v7.2')
on conflict do nothing;
