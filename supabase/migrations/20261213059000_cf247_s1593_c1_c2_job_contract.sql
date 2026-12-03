-- CF-247 s1593 (S1-Build, 4 Dec 2026; overnight brief WP4; consolidated handover Part C, PC-20261203-PILOT-CONTAINER-FIRST): the C1 input manifest
-- and the C2 per-item output for every reader container job, and one allocator view across domains.
--   C1 (pipeline.reader_job_manifests): one row per job, written by svc_ondemand_submit_v1 as it dispatches: route, domains, reader version label,
--      fee year, per university the mapping version, state and sha256, year_context, the university's academic calendar evidence ids, and per
--      item the evidence id and its content sha256. The reader build and text-prep version are set by the container, so the C1 view shows them
--      as the job's results report them (more than one seen in a job is shown, never hidden).
--   C2 (pipeline.reader_job_c2_v1): one row per item result: evidence id and sha256, mapping version and hash, reader build, text-prep version,
--      and per field (fee, intakes, CRICOS, English, delivery, closing date, link; AER, description, page meta, calendar for their routes)
--      the value, status, quote and year basis.
--   Allocator (pipeline.reader_allocator_v1, pipeline.reader_slots_v1): every container job of every domain through the one slot allocator
--      (security.reader_slot_choose_v1), with its claim, items new, reused, failed and remaining, renewals, build and cost.
-- Replaces: public.svc_ondemand_submit_v1 in place (it now writes the C1 row for each job it dispatches).
-- Retires: nothing.
-- No cron, job or switch; nothing admitted. Nothing dropped or deleted. Consumer APIs untouched.

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure)) <> '1f34fcadf7bb67bc8e88f48c4134d89d' then
    raise exception 's1593 pre-check: svc_ondemand_submit_v1 is not the s1592 definition'; end if;
end $pre$;

create table if not exists pipeline.reader_job_manifests (
  job_id uuid primary key,
  route text not null,
  domains text[] not null,
  pilot_tag text,
  reader_version text not null,
  fee_year integer,
  mappings jsonb not null default '[]'::jsonb,
  year_context jsonb not null default '{}'::jsonb,
  calendar_refs uuid[] not null default '{}'::uuid[],
  items jsonb not null,
  items_count integer not null,
  settings_json_sha256 text not null,
  created_at timestamptz not null default now()
);
comment on table pipeline.reader_job_manifests is 'CF-247 s1593 (WP4, Part C): C1, the input manifest of each reader container job: route, domains, reader version label, fee year, per university mapping version, state and sha256, year_context, calendar evidence ids, and per item evidence id and content sha256. Written by svc_ondemand_submit_v1 when it dispatches the job; never updated.';
alter table pipeline.reader_job_manifests enable row level security;
revoke all on pipeline.reader_job_manifests from public, anon, authenticated;

-- the domains a route serves (a pdf_tables job takes its domain from the pilot tag)
create or replace function pipeline.reader_route_domains_v1(p_route text, p_tag text)
returns text[] language sql immutable set search_path to '' as $f$
  select case p_route
    when 'fields_v1' then array['fees', 'intakes', 'english', 'cricos', 'delivery', 'links']
    when 'calendar_v1' then array['intakes']
    when 'entry_tables_v1' then array['aer']
    when 'description_v1' then array['descriptions']
    when 'page_meta_v1' then array['discovery']
    when 'crawl_page' then array['discovery']
    when 'pdf_tables' then case when coalesce(p_tag, '') ~* 'schol' then array['scholarships'] when coalesce(p_tag, '') ~* 'aer|entry' then array['aer']
                                when coalesce(p_tag, '') ~* 'fee' then array['fees'] else array['tables'] end
    else array[coalesce(p_route, 'unknown')] end
$f$;
revoke all on function pipeline.reader_route_domains_v1(text, text) from public, anon, authenticated;

-- C2: one result's fields as value, status, quote and year basis
create or replace function pipeline.reader_c2_fields_v1(p_route text, o jsonb)
returns jsonb language sql immutable set search_path to '' as $f$
  select case
    when o is null then jsonb_build_object('result', jsonb_build_object('status', 'no_result'))
    when p_route = 'fields_v1' then jsonb_build_object(
      'fee', jsonb_build_object('value', o->'fee'->'amount', 'status', coalesce(o->>'fee_status', case when o->'fee' is null or o->'fee' = 'null'::jsonb then 'no_match' else 'read' end),
                                'quote', o->'fee'->'quote', 'year_basis', jsonb_build_object('year', o->'fee'->'year', 'period', o->'fee_period'), 'refused', o->'fee_refused'),
      'intakes', jsonb_build_object('value', o->'intakes', 'status', coalesce(o->>'intake_status', case when jsonb_typeof(o->'intakes') = 'array' and jsonb_array_length(o->'intakes') > 0 then 'read' else 'no_match' end),
                                'quote', (select jsonb_agg(i->'quote') from jsonb_array_elements(case when jsonb_typeof(o->'intakes') = 'array' then o->'intakes' else '[]'::jsonb end) i),
                                'year_basis', jsonb_build_object('years', (select jsonb_agg(distinct i->'year') from jsonb_array_elements(case when jsonb_typeof(o->'intakes') = 'array' then o->'intakes' else '[]'::jsonb end) i),
                                                                 'month_only_seen', o->'intake_month_only_seen')),
      'cricos', jsonb_build_object('value', o->'cricos_codes', 'status', case when jsonb_typeof(o->'cricos_codes') = 'array' and jsonb_array_length(o->'cricos_codes') > 0 then 'read' else 'no_match' end),
      'english', jsonb_build_object('value', o->'ielts', 'status', case when o->'ielts' is null or o->'ielts' = 'null'::jsonb then 'no_match' else 'read' end, 'quote', o->'ielts'->'quote'),
      'delivery', jsonb_build_object('value', o->'delivery', 'status', case when jsonb_typeof(o->'delivery') = 'array' and jsonb_array_length(o->'delivery') > 0 then 'read' else 'no_match' end),
      'closing_date', jsonb_build_object('value', o->'closing_date', 'status', case when o->'closing_date' is null or o->'closing_date' = 'null'::jsonb then 'no_match' else 'read' end,
                                'quote', o->'closing_date'->'quote'),
      'link', jsonb_build_object('value', o->'official_link', 'status', case when coalesce(o->>'official_link', '') = '' then 'no_match' else 'read' end))
    when p_route = 'description_v1' then jsonb_build_object('description', jsonb_build_object('value', o->'passage', 'status', o->>'status', 'quote', o->'sentences',
                                'heading', o->'heading', 'passage_sha256', o->'passage_sha256'))
    when p_route = 'page_meta_v1' then jsonb_build_object('page_meta', jsonb_build_object('value', jsonb_build_object('title', o->'title', 'h1', o->'h1', 'codes', o->'codes'),
                                'status', o->>'codes_status', 'links', jsonb_array_length(case when jsonb_typeof(o->'links') = 'array' then o->'links' else '[]'::jsonb end)))
    when p_route = 'entry_tables_v1' then jsonb_build_object('aer', jsonb_build_object('value', o - 'request_id', 'status', coalesce(o->>'status', case when (o->>'ok')::boolean then 'read' else 'failed' end)))
    when p_route = 'calendar_v1' then jsonb_build_object('calendar', jsonb_build_object('value', o->'rows', 'status', case when jsonb_typeof(o->'rows') = 'array' and jsonb_array_length(o->'rows') > 0 then 'read' else 'no_match' end))
    when p_route = 'pdf_tables' then jsonb_build_object('tables', jsonb_build_object('status', case when (o->>'ok')::boolean then 'read' else 'failed' end, 'method', o->'method', 'read_pages', o->'read_pages'))
    else jsonb_build_object('result', jsonb_build_object('status', case when (o->>'ok')::boolean then 'read' else 'failed' end)) end
$f$;
revoke all on function pipeline.reader_c2_fields_v1(text, jsonb) from public, anon, authenticated;

-- C1 as recorded, with the build and text-prep version the job's results report
create or replace view pipeline.reader_job_c1_v1 with (security_invoker = true) as
select m.job_id, m.route, m.domains, m.pilot_tag, m.reader_version, j.reader_build,
       (select array_agg(distinct r.reader_build) from pipeline.reader_job_item_results r where r.job_id = m.job_id and r.reader_build is not null) as builds_seen,
       (select array_agg(distinct r.output->>'text_prep') from pipeline.reader_job_item_results r where r.job_id = m.job_id and r.output ? 'text_prep') as text_prep_seen,
       j.settings_sha256 as signed_settings_sha256, m.settings_json_sha256, m.fee_year, m.mappings, m.year_context, m.calendar_refs, m.items_count, m.items, m.created_at
  from pipeline.reader_job_manifests m left join pipeline.reader_jobs j on j.id = m.job_id;
comment on view pipeline.reader_job_c1_v1 is 'CF-247 s1593: C1 per job, with the reader builds and text-prep versions its results report.';
revoke all on pipeline.reader_job_c1_v1 from public, anon, authenticated;

create or replace view pipeline.reader_job_c2_v1 with (security_invoker = true) as
select r.job_id, r.evidence_id, r.evidence_sha256, r.route, p.provider_id,
       mp->>'mapping_version' as mapping_version, mp->>'mapping_sha256' as mapping_sha256,
       r.reader_build, r.output->>'text_prep' as text_prep, r.status, r.outcome, pipeline.reader_c2_fields_v1(r.route, r.output) as fields, r.recorded_at
  from pipeline.reader_job_item_results r
  left join pipeline.evidence_artifacts e on e.id = r.evidence_id
  left join catalogue.courses c on c.id = e.entity_id
  left join lateral (select coalesce(c.provider_id, case when e.metadata->>'provider_id' ~ '^[0-9a-f-]{36}$' then (e.metadata->>'provider_id')::uuid end) as provider_id) p on true
  left join pipeline.reader_job_manifests m on m.job_id = r.job_id
  left join lateral (select x from jsonb_array_elements(m.mappings) x where x->>'provider_id' = p.provider_id::text limit 1) q(mp) on true;
comment on view pipeline.reader_job_c2_v1 is 'CF-247 s1593: C2 per item result: evidence and sha256, mapping version and hash, reader build, text-prep version, and per field value, status, quote and year basis.';
revoke all on pipeline.reader_job_c2_v1 from public, anon, authenticated;

-- one allocator across domains
create or replace view pipeline.reader_allocator_v1 with (security_invoker = true) as
select j.id as job_id, coalesce(m.domains, pipeline.reader_route_domains_v1(j.route, s.pilot_tag)) as domains, j.route, s.pilot_tag, j.state, j.refused, j.slot,
       w.state as claim_state, w.physical_state, w.lease_until, j.items_total, j.items_done, j.items_failed, coalesce(j.items_reused, 0) as items_reused,
       coalesce(j.items_repeated, 0) as items_repeated, greatest(j.items_total - j.items_done - j.items_failed, 0) as items_remaining,
       coalesce(j.claim_renewals, 0) as claim_renewals, j.reader_build, j.estimated_usd, j.wall_ms, (m.job_id is not null) as has_c1,
       j.created_at, j.heartbeat_at, j.finished_at
  from pipeline.reader_jobs j
  left join pipeline.reader_submissions s on s.job_id = j.id
  left join pipeline.reader_job_manifests m on m.job_id = j.id
  left join pipeline.work_resource_claims w on w.resource_key = 'reader_job:' || j.id::text;
comment on view pipeline.reader_allocator_v1 is 'CF-247 s1593: every reader container job of every domain through the one slot allocator, with its claim, items and cost.';
revoke all on pipeline.reader_allocator_v1 from public, anon, authenticated;

create or replace view pipeline.reader_slots_v1 with (security_invoker = true) as
select greatest(1, least(security.pipeline_num_v1('cloudflare_reader.slots', 16)::int, 16)) as configured_slots,  -- fixed: the gateway lists 16 slots
       count(*) filter (where j.state in ('open', 'running') and coalesce(w.physical_state, 'ACTIVE') = 'ACTIVE') as busy,
       count(*) filter (where w.physical_state = 'UNKNOWN_RUNNING') as unknown,
       greatest(1, least(security.pipeline_num_v1('cloudflare_reader.slots', 16)::int, 16))
         - count(*) filter (where j.state in ('open', 'running') or w.physical_state = 'UNKNOWN_RUNNING') as free,
       (select coalesce(sum(estimated_usd), 0) from pipeline.reader_jobs where created_at >= date_trunc('day', now() at time zone 'Australia/Melbourne') at time zone 'Australia/Melbourne') as usd_today  -- fixed: the platform day
  from pipeline.reader_jobs j left join pipeline.work_resource_claims w on w.resource_key = 'reader_job:' || j.id::text
 where j.state in ('open', 'running') or w.physical_state = 'UNKNOWN_RUNNING';
comment on view pipeline.reader_slots_v1 is 'CF-247 s1593: configured, busy, unknown and free reader slots, and the day''s container estimate.';
revoke all on pipeline.reader_slots_v1 from public, anon, authenticated;

-- submit writes the C1 row for each job it dispatches
do $edit$
declare d text; o text;
begin
  d := pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure);
  o := $o$    v_jobs := v_jobs || to_jsonb(v_job);$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1593: submit anchor does not occur exactly once'; end if;
  d := replace(d, o, $n$    -- s1593 (C1): the job's input manifest
    insert into pipeline.reader_job_manifests (job_id, route, domains, pilot_tag, reader_version, fee_year, mappings, year_context, calendar_refs, items, items_count, settings_json_sha256)
    select v_job, p_route, pipeline.reader_route_domains_v1(p_route, p_pilot_tag), nullif(btrim(p_pilot_tag), ''), v_ver, v_year,
           coalesce((select jsonb_agg(jsonb_build_object('provider_id', pv.pid, 'mapping_version', mv.version, 'mapping_state', mv.state,
                                                         'mapping_sha256', case when pv.mp is not null then encode(sha256(convert_to(pv.mp::text, 'UTF8')), 'hex') end) order by pv.pid)
                       from (select x.pid, coalesce(v_settings->'mappings'->(x.pid::text), v_settings->'mapping') mp from unnest(z.provs) x(pid)) pv
                       left join lateral (select v.version, v.state from pipeline.uni_adapter_mapping_versions v
                                           where v.provider_id = pv.pid and v.mapping = pv.mp order by v.version desc limit 1) mv on true), '[]'::jsonb),
           coalesce((select jsonb_object_agg(x.pid::text, coalesce(v_settings->'mappings'->(x.pid::text), v_settings->'mapping')->'year_context')
                       from unnest(z.provs) x(pid) where coalesce(v_settings->'mappings'->(x.pid::text), v_settings->'mapping') ? 'year_context'), '{}'::jsonb),
           coalesce((select array_agg(ce.id order by ce.id) from pipeline.evidence_artifacts ce
                      where ce.metadata->>'source_kind' = 'academic_calendar' and ce.storage_path is not null
                        and ce.metadata->>'provider_id' = any (select x::text from unnest(z.provs) x)), '{}'::uuid[]),
           z.items, cardinality(v_chunk), encode(sha256(convert_to(v_settings::text, 'UTF8')), 'hex')
      from (select jsonb_agg(jsonb_build_object('evidence_id', e.id, 'sha256', e.content_hash) order by e.id) items,
                   array_remove(array_agg(distinct coalesce(c.provider_id, case when e.metadata->>'provider_id' ~ '^[0-9a-f-]{36}$' then (e.metadata->>'provider_id')::uuid end)), null) provs
              from pipeline.evidence_artifacts e left join catalogue.courses c on c.id = e.entity_id where e.id = any (v_chunk)) z
    on conflict (job_id) do nothing;
$n$ || o);
  execute d;
end $edit$;

do $post$
begin
  if position('reader_job_manifests' in pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure)) = 0 then
    raise exception 's1593 post-check: submit does not write C1'; end if;
  perform 1 from pipeline.reader_allocator_v1 limit 1;
  perform 1 from pipeline.reader_slots_v1;
  if pipeline.reader_c2_fields_v1('fields_v1', '{"fee":{"amount":1,"year":2027,"quote":"q"},"fee_status":"read"}'::jsonb)->'fee'->>'status' <> 'read' then
    raise exception 's1593 post-check: C2 fields'; end if;
end $post$;
