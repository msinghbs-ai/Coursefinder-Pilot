-- CF-247 s1590 (3 Dec 2026, S1-BrainMap-AER&SCh pilot): AER provider entry tables read in the reader container (route entry_tables_v1).
-- Platform Admin, in chat: PC-20261203-PILOT-CONTAINER-FIRST (20:32 AEDT: move heavy processing, mapping, extraction and tables to the Cloudflare
-- OnDemand container; independently develop missing container parser capabilities; keep Supabase for evidence, durable results, canonical admission and
-- consumer verification; record usage, time, cost, mapping versions, failures, retries, admissions and consumer outcomes) and
-- PC-20261203-CONTAINER-MAPPING-ALIGNMENT (20:34: develop AER mappings against the common container execution contract; reuse shared PDF, HTML and table
-- processing; keep domain extraction and admission rules). Gate Upgrades charter item 1: AER v2 proven-structure sources (HTML_TABLE) are pre-authorised.
-- What this adds, all through the existing contract (signed manifest, security.reader_job_open_v2 slot claim, ondemand-reader-callback, reader_job_results):
--   route entry_tables_v1                    accepted by security.reader_job_open_v2 (one route name added; the rest of the function unchanged, md5-checked)
--   cloudflare_reader.route_ondemand_entry_tables_v1   the route's switch (G2), on: the heartbeat stops a job whose route switch is off
--   pipeline.aer_table_mappings              AER table mappings: data (a shape, the table, the label and level columns or the rank and score columns),
--                                            versioned, with their qualification result; never code
--   pipeline.aer_container_outcomes          per item: job, evidence, source, run, reader, mapping version, rows, what the platform writer did, and later the
--                                            admitted rows and consumer read-back (learning record)
--   security.aer_table_mapping_save_v1       save a mapping version (checked shape; state trial)
--   security.aer_container_submit_v1         one container job for stored entry sources: the reference lists, parse options and each source's mapping
--                                            are the job's settings snapshot; the reader version carries the mapping set's hash, so a changed mapping is
--                                            never answered from an earlier result (v7.1 review P0, result identity)
--   security.aer_container_admit_v1          a finished job's proven readings go to the unchanged platform writer public.svc_entry_matrix_record on the
--                                            source's current run; its completeness guard, Layer 4 and the machine rule decide. Nothing is admitted here.
-- No cron, no job, no dispatcher route, no consumer object. Nothing dropped or deleted.
-- Replaces: nothing (the edge entry_ai deterministic read stays; a run the container recorded is not leased again)
-- Retires: nothing

do $pre$
begin
  if md5(pg_get_functiondef('security.reader_job_open_v2(uuid,text,integer,text,text,text,text)'::regprocedure)) <> 'd260119610c935d4c69a8639d36e931c' then
    raise exception 's1590 pre-check: reader_job_open_v2 is not the expected definition (md5 %)',
      md5(pg_get_functiondef('security.reader_job_open_v2(uuid,text,integer,text,text,text,text)'::regprocedure));
  end if;
  if to_regprocedure('public.svc_entry_matrix_record(uuid,jsonb,numeric,text)') is null then raise exception 's1590 pre-check: svc_entry_matrix_record is missing'; end if;
end $pre$;

-- 1. the route name, and only that, added to the open gate
do $route$
declare d text := pg_get_functiondef('security.reader_job_open_v2(uuid,text,integer,text,text,text,text)'::regprocedure);
begin
  if position($q$p_route not in ('pdf_tables', 'fields_v1', 'calendar_v1', 'crawl_page', 'reparse')$q$ in d) = 0 then raise exception 's1590: route list not found'; end if;
  execute replace(d, $q$p_route not in ('pdf_tables', 'fields_v1', 'calendar_v1', 'crawl_page', 'reparse')$q$,
                     $q$p_route not in ('pdf_tables', 'fields_v1', 'calendar_v1', 'crawl_page', 'reparse', 'entry_tables_v1')$q$);
end $route$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'cloudflare_reader.route_ondemand_entry_tables_v1', 'Reader container: AER entry tables',
        'Lets container batch jobs read stored provider entry pages with the AER table readers (route entry_tables_v1). The job heartbeat stops a job whose route switch is off.',
        'number', to_jsonb(1), 0, 1, 'switch', 3488, 'Job sizes', 'security.reader_job_open_v2, public.svc_reader_job_heartbeat_v1 (s1590)',
        'CF-247 s1590 (Platform Admin 3 Dec 2026 20:32 AEDT, PC-20261203-PILOT-CONTAINER-FIRST): AER table reading moves to the container')
on conflict (toolset_key, key) do nothing;
-- PC-20261203-CONTAINER-ALIGNMENT-V1.1 (20:39 AEDT): at most 500 items a job until claim renewal and shared allocation are proven (a 20 to 25 minute execution target)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'aer_container.job_items_max', 'Reader container: AER entry pages a job',
        'Most stored entry pages one AER container job takes; a larger submission is split into several jobs. Also bounded by cloudflare_reader.job_items_max.',
        'number', to_jsonb(500), 1, 2000, 'pages', 3489, 'Job sizes', 'security.aer_container_submit_v1 (s1590)',
        'CF-247 s1590 (Platform Admin 3 Dec 2026 20:39 AEDT, PC-20261203-CONTAINER-ALIGNMENT-V1.1): at most 500 items a job')
on conflict (toolset_key, key) do nothing;

-- 2. mappings (data) and the learning record
create table if not exists pipeline.aer_table_mappings (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references catalogue.providers(id),
  source_id uuid references pipeline.entry_matrix_sources(id),
  url_like text,
  version int not null,
  mapping jsonb not null,
  state text not null default 'trial' check (state in ('trial', 'qualified', 'active', 'retired')),
  qualification jsonb,
  reason text not null,
  created_by text not null,
  created_at timestamptz not null default now(),
  unique (provider_id, version)
);
comment on table pipeline.aer_table_mappings is 'CF-247 s1590: AER table mappings for the reader container (route entry_tables_v1, reader aer-table-map-v1): data that names a table shape (label_by_level or band_ladder), the table, and the label and level columns or the rank and score columns of one provider''s entry page (a source or an address pattern). Versioned; state trial, qualified, active or retired; never code.';
alter table pipeline.aer_table_mappings enable row level security;

create table if not exists pipeline.aer_container_outcomes (
  id bigint generated always as identity primary key,
  job_id uuid not null,
  evidence_id uuid not null,
  source_id uuid,
  run_id uuid,
  provider_id uuid,
  reader text,
  mapping_version text,
  proven boolean,
  rows_read int,
  record_status text,
  record jsonb,
  wall_ms int,
  admitted_rows int,
  consumer_checked_at timestamptz,
  consumer jsonb,
  created_at timestamptz not null default now(),
  unique (job_id, evidence_id)
);
comment on table pipeline.aer_container_outcomes is 'CF-247 s1590: what each container entry-table reading became: job, evidence, source, run, reader, mapping version, rows read, what public.svc_entry_matrix_record answered, and later the admitted rows and the consumer read-back. The learning record of the container AER pilot.';
alter table pipeline.aer_container_outcomes enable row level security;
create index if not exists aer_container_outcomes_source_idx on pipeline.aer_container_outcomes (source_id, created_at desc);

-- 3. save a mapping version
create or replace function security.aer_table_mapping_save_v1(p_provider uuid, p_source uuid, p_url_like text, p_mapping jsonb, p_reason text, p_by text)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare v_ver int; v_id uuid; v_shape text := p_mapping->>'shape';
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'PIM Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required'; end if;
  if v_shape not in ('label_by_level', 'band_ladder') then raise exception 'INVALID_INPUT: shape is label_by_level or band_ladder'; end if;
  if v_shape = 'label_by_level' and jsonb_typeof(p_mapping->'levels') is distinct from 'array' then raise exception 'INVALID_INPUT: label_by_level needs levels'; end if;
  if v_shape = 'band_ladder' and (p_mapping->'country'->>'from' not in ('url_slug', 'fixed') or coalesce(p_mapping->>'band_header', '') = '' or coalesce(p_mapping->>'value_header', '') = '') then
    raise exception 'INVALID_INPUT: band_ladder needs country.from, band_header and value_header';
  end if;
  if p_source is null and coalesce(btrim(p_url_like), '') !~ '^https?://' then raise exception 'INVALID_INPUT: a source or an address pattern'; end if;
  if p_source is not null and not exists (select 1 from pipeline.entry_matrix_sources s where s.id = p_source and s.provider_id = p_provider) then
    raise exception 'INVALID_INPUT: the source is not the provider''s';
  end if;
  select coalesce(max(version), 0) + 1 into v_ver from pipeline.aer_table_mappings where provider_id = p_provider;
  insert into pipeline.aer_table_mappings (provider_id, source_id, url_like, version, mapping, reason, created_by)
  values (p_provider, p_source, nullif(btrim(p_url_like), ''), v_ver, p_mapping || jsonb_build_object('reader', 'aer-table-map-v1'), p_reason, left(coalesce(p_by, 'unknown'), 120))
  returning id into v_id;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('aer_container', 'mapping_saved', 'pipeline.aer_table_mappings', jsonb_build_object('id', v_id, 'provider', p_provider, 'source', p_source, 'version', v_ver, 'by', p_by, 'reason', p_reason), null);
  return jsonb_build_object('saved', true, 'id', v_id, 'version', v_ver);
end $fn$;
revoke all on function security.aer_table_mapping_save_v1(uuid, uuid, text, jsonb, text, text) from public, anon, authenticated;
comment on function security.aer_table_mapping_save_v1(uuid, uuid, text, jsonb, text, text) is 'CF-247 s1590: save an AER table mapping version (state trial) for a provider''s entry source or address pattern.';

-- 4. submit stored entry sources to the container
create or replace function security.aer_container_submit_v1(p_source_ids uuid[], p_reason text, p_by text default null)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare v_ev uuid[]; v_maps jsonb; v_settings jsonb; v_ver text; v_job uuid; v_quals jsonb; v_provs uuid[]; v_max int; v_jobs jsonb := '[]'::jsonb; v_chunk uuid[]; i int := 1;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'PIM Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required'; end if;
  select array_agg(distinct s.evidence_id), array_agg(distinct s.provider_id) into v_ev, v_provs
    from pipeline.entry_matrix_sources s join pipeline.evidence_artifacts e on e.id = s.evidence_id
   where s.id = any (coalesce(p_source_ids, '{}'::uuid[])) and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
     and coalesce(e.mime_type, '') !~* 'pdf' and e.storage_path !~* '\.pdf';
  if coalesce(cardinality(v_ev), 0) = 0 then return jsonb_build_object('jobs', '[]'::jsonb, 'items', 0, 'note', 'no stored HTML copy among the sources'); end if;
  -- each source's newest mapping that is not retired: by its source, else by an address pattern of its provider
  select coalesce(jsonb_object_agg(s.evidence_id::text, jsonb_build_object('mapping', m.mapping, 'version', m.provider_id::text || ':v' || m.version,
                                                                        'provider_country', k.iso_alpha2)), '{}'::jsonb)
    into v_maps
    from pipeline.entry_matrix_sources s
    join catalogue.providers p on p.id = s.provider_id left join ref.countries k on k.id = p.country_id
    cross join lateral (select m0.* from pipeline.aer_table_mappings m0
                         where m0.provider_id = s.provider_id and m0.state <> 'retired' and (m0.source_id = s.id or (m0.source_id is null and s.url like m0.url_like))
                         order by (m0.source_id = s.id) desc nulls last, m0.version desc limit 1) m
   where s.evidence_id = any (v_ev) and s.id = any (p_source_ids);
  v_quals := public.svc_aer_qualifications_v1();
  v_settings := jsonb_build_object(
    'refs', public.svc_entry_country_refs_v1(),
    'quals', case when coalesce((v_quals->>'on')::boolean, false) then coalesce(v_quals->'qualifications', '[]'::jsonb) else '[]'::jsonb end,
    'aliases', case when security.pipeline_num_v1('reading.entry_country_aliases_on', 0) >= 1 then coalesce(security.toolset_setting('pipeline', 'reading.entry_country_aliases'), '{}'::jsonb) else '{}'::jsonb end,
    'opts', jsonb_build_object('minRows', security.pipeline_num_v1('reading.entry_html_table_min_rows', 5)),
    'mappings_by_evidence', v_maps);
  v_ver := 'entry-tables-v1@' || left(md5(v_maps::text), 8);  -- the mapping set is part of the result identity
  v_max := least(security.pipeline_num_v1('aer_container.job_items_max', 500), security.pipeline_num_v1('cloudflare_reader.job_items_max', 2000))::int;
  while i <= cardinality(v_ev) loop
    v_chunk := v_ev[i : i + v_max - 1]; v_job := gen_random_uuid();
    insert into pipeline.reader_submissions (job_id, provider_ids, route, pilot_tag, items, reader_version, requested_by, reason)
    values (v_job, v_provs, 'entry_tables_v1', 'aer-entry-tables', cardinality(v_chunk), v_ver, coalesce(p_by, current_user), p_reason);
    perform pipeline.svc_pilot_submit_nonce('ondemand-reader-callback', jsonb_build_object('action', 'dispatch', 'job_id', v_job, 'route', 'entry_tables_v1',
      'evidence_ids', to_jsonb(v_chunk), 'settings', v_settings, 'reader_version', v_ver, 'requested_by', coalesce(p_by, 'aer-container'), 'reason', p_reason));
    v_jobs := v_jobs || to_jsonb(v_job); i := i + v_max;
  end loop;
  return jsonb_build_object('jobs', v_jobs, 'items', cardinality(v_ev), 'reader_version', v_ver, 'mapped', (select count(*) from jsonb_object_keys(v_maps)),
                            'status', 'select public.svc_ondemand_jobs_v1(<job id>)');
end $fn$;
revoke all on function security.aer_container_submit_v1(uuid[], text, text) from public, anon, authenticated;
comment on function security.aer_container_submit_v1(uuid[], text, text) is 'CF-247 s1590: one reader container job (route entry_tables_v1) for stored HTML entry sources, with reference lists, parse options and each source''s AER table mapping as the settings snapshot; the reader version carries the mapping set''s hash.';

-- 5. admit a finished job's proven readings through the unchanged platform writer
create or replace function security.aer_container_admit_v1(p_job uuid)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare x record; s pipeline.entry_matrix_sources%rowtype; r pipeline.entry_matrix_runs%rowtype; v_rec jsonb; v_out jsonb := '{}'::jsonb; v_k text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'PIM Admin or the service required' using errcode = '42501';
  end if;
  for x in select res.evidence_id, res.status, res.output, res.wall_ms from pipeline.reader_job_results res
            where res.job_id = p_job and res.route = 'entry_tables_v1'
              and not exists (select 1 from pipeline.aer_container_outcomes o where o.job_id = p_job and o.evidence_id = res.evidence_id) loop
    v_rec := null; r := null;
    select * into s from pipeline.entry_matrix_sources s0 where s0.evidence_id = x.evidence_id order by s0.updated_at desc limit 1;
    if s.id is not null then
      -- the run on the source's current stored copy (W28); a run the edge worker holds is left to it
      select * into r from pipeline.entry_matrix_runs r0 where r0.source_id = s.id and r0.content_hash is not distinct from s.content_hash
       order by r0.created_at desc limit 1;
    end if;
    if x.status <> 'ok' then v_k := 'container_failed';
    elsif not coalesce((x.output->>'proven')::boolean, false) then v_k := 'not_proven';
    elsif s.id is null or r.id is null then v_k := 'no_current_run';
    elsif r.state = 'leased' and r.leased_until > now() then v_k := 'run_leased';
    else
      v_rec := public.svc_entry_matrix_record(r.id, x.output->'result' || jsonb_build_object('container_job', p_job), 0, null);
      v_k := 'recorded:' || coalesce(v_rec->>'status', case when coalesce((v_rec->>'ok')::boolean, true) then 'ok' else 'refused' end);
    end if;
    insert into pipeline.aer_container_outcomes (job_id, evidence_id, source_id, run_id, provider_id, reader, mapping_version, proven, rows_read, record_status, record, wall_ms)
    values (p_job, x.evidence_id, s.id, r.id, s.provider_id, x.output->>'reader', x.output->'result'->>'mapping_version', coalesce((x.output->>'proven')::boolean, false),
            coalesce(jsonb_array_length(x.output->'result'->'rows'), 0), v_k, v_rec, x.wall_ms)
    on conflict (job_id, evidence_id) do nothing;
    v_out := jsonb_set(v_out, array[v_k], to_jsonb(coalesce((v_out->>v_k)::int, 0) + 1));
  end loop;
  return jsonb_build_object('job', p_job, 'outcomes', v_out);
end $fn$;
revoke all on function security.aer_container_admit_v1(uuid) from public, anon, authenticated;
comment on function security.aer_container_admit_v1(uuid) is 'CF-247 s1590: a finished container entry-table job''s proven readings go to public.svc_entry_matrix_record on each source''s current run (its completeness guard, Layer 4 and the machine rule decide); each item''s outcome is kept in pipeline.aer_container_outcomes. Admits nothing itself.';

do $post$
begin
  if position('''entry_tables_v1''' in pg_get_functiondef('security.reader_job_open_v2(uuid,text,integer,text,text,text,text)'::regprocedure)) = 0 then raise exception 's1590 post-check: route not added'; end if;
  if security.pipeline_num_v1('cloudflare_reader.route_ondemand_entry_tables_v1', 0) < 1 then raise exception 's1590 post-check: route switch is not on'; end if;
  raise notice 's1590 post-check: open_v2 md5 %', md5(pg_get_functiondef('security.reader_job_open_v2(uuid,text,integer,text,text,text,text)'::regprocedure));
end $post$;
