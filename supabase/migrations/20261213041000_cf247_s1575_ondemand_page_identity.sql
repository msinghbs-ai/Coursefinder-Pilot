-- CF-247 s1575 (S1-Build, 3 Dec 2026). OnDemand engine: reads only the university's own course pages, and a CRICOS code the engine reads on a
-- course's own bound page proves the course's identity for C28 (Platform Admin direction 13:15 AEDT, Stage 4b trial finding; identity option (a)).
-- Replaces: public.svc_ondemand_next_v1 (adds in_pattern), public.svc_ondemand_admit_v1 (records page identity reads), security.fee_source_identity_proof_v1
--           (accepts a recorded page read beside the page basis cricos_code_on_page).
-- Retires: nothing.
--
--   The Murdoch trial (run 21dc3253, 40 credits, 0 admitted) showed two defects: the engine fetched bound pages outside the mapping's url_pattern
--   (handbook and school pages, 39 of 40 fetches with no fee block), and C28 held every course whose code the engine read on its own page because the
--   proof looked only at the page binding's basis (Murdoch has no binding with basis cricos_code_on_page). pipeline.page_identity_reads keeps each read:
--   the course, the code, the bound page's address, the stored copy it was read from, the reader and the run. Identity records are not changed.
-- No cron, job, dispatcher route or switch is turned on. Nothing dropped or deleted.

do $pre$
begin
  if md5(pg_get_functiondef('security.fee_source_identity_proof_v1(uuid,uuid,text,text)'::regprocedure)) <> '547282668e3af9d9cabbe7b3d1b435ae' then
    raise exception 's1575 pre-check: fee_source_identity_proof_v1 is not the expected definition (md5 %)',
      md5(pg_get_functiondef('security.fee_source_identity_proof_v1(uuid,uuid,text,text)'::regprocedure));
  end if;
  if md5(pg_get_functiondef('public.svc_ondemand_admit_v1(uuid,text,jsonb,uuid,numeric,jsonb)'::regprocedure)) <> '23f1b8f7e508d8d931fd38458c8559b5' then
    raise exception 's1575 pre-check: svc_ondemand_admit_v1 is not the expected definition (md5 %)',
      md5(pg_get_functiondef('public.svc_ondemand_admit_v1(uuid,text,jsonb,uuid,numeric,jsonb)'::regprocedure));
  end if;
  if md5(pg_get_functiondef('public.svc_ondemand_next_v1(uuid,text,integer)'::regprocedure)) <> '1e5bc1326c7953eaead502985db18a77' then
    raise exception 's1575 pre-check: svc_ondemand_next_v1 is not the expected definition (md5 %)',
      md5(pg_get_functiondef('public.svc_ondemand_next_v1(uuid,text,integer)'::regprocedure));
  end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'ondemand.page_identity_max_age_days', 'OnDemand: page identity read, days valid',
   'How long a CRICOS code the engine read on a course''s own page proves the course''s identity for a fee row (C28).', 'number', to_jsonb(30), 1, 365, 'days', 3470,
   'Job sizes', 'security.fee_source_identity_proof_v1 (s1575)', 'CF-247 s1575 (Stage 4b trial finding)'),
  ('pipeline', 'ondemand.cricos_window_chars', 'OnDemand: CRICOS label window',
   'How far after a CRICOS label the engine looks for a course''s code when the mapping''s own pattern does not find it.', 'number', to_jsonb(400), 40, 2000, 'characters', 3471,
   'Job sizes', 'coverage-sweep ondemand_engine readCricosCodes (s1575)', 'CF-247 s1575 (Stage 4b trial finding)')
on conflict do nothing;

create table if not exists pipeline.page_identity_reads (
  course_id uuid not null references catalogue.courses(id),
  code text not null check (code ~ '^[0-9]{6}[A-Z]$'),
  page_url text not null,
  storage_path text not null,
  evidence_id uuid,
  reader text not null,
  run_id uuid,
  read_at timestamptz not null default now(),
  primary key (course_id, storage_path)
);
comment on table pipeline.page_identity_reads is 'CF-247 s1575: a course''s CRICOS code read by a trusted reader on the course''s own bound page (its address and stored copy). C28 accepts a recent read as proof of the course''s identity beside the page basis cricos_code_on_page. Identity records are never changed by it.';
alter table pipeline.page_identity_reads enable row level security;
create index if not exists page_identity_reads_course_idx on pipeline.page_identity_reads (course_id, read_at desc);

-- C28: unchanged except the last step, which also accepts a recorded read of the course's own code on its own bound page
create or replace function security.fee_source_identity_proof_v1(p_course uuid, p_source uuid, p_key text, p_fee_type text) returns jsonb
language plpgsql stable security definer set search_path = '' as $function$
declare v_code text; v_pid uuid; v_key_code text := upper(split_part(coalesce(p_key, ''), ':', 1)); v_basis text; v_url text; v_src_pid uuid; v_read pipeline.page_identity_reads%rowtype;
begin
  if p_fee_type is distinct from 'provider_current_tuition' then return jsonb_build_object('proved', false, 'reason', 'not_tuition'); end if;
  select upper(c.course_code), c.provider_id into v_code, v_pid from catalogue.courses c where c.id = p_course;
  if v_key_code !~ '^[0-9]{6}[A-Z]$' then return jsonb_build_object('proved', false, 'reason', 'row_not_keyed_by_cricos'); end if;
  if v_code is distinct from v_key_code then return jsonb_build_object('proved', false, 'reason', 'cricos_differs'); end if;
  select s.provider_id into v_src_pid from pipeline.sources s where s.id = p_source and s.status = 'active';
  if v_src_pid is distinct from v_pid then return jsonb_build_object('proved', false, 'reason', 'source_not_the_provider''s'); end if;
  if not exists (select 1 from search.enrichment_source_gates g where g.source_id = p_source and g.projection_code = 'courses'
                  and g.domain_code = 'provider_current_tuition' and g.gate_status = 'approved') then
    return jsonb_build_object('proved', false, 'reason', 'source_not_approved');
  end if;
  select p.basis, p.url into v_basis, v_url from pipeline.coverage_course_pages p where p.course_id = p_course and p.status = 'bound';
  if v_basis = 'cricos_code_on_page' then return jsonb_build_object('proved', true, 'reason', 'fee_list_row_by_cricos', 'cricos', v_key_code); end if;
  -- s1575: the course's own code, read on its own bound page by a trusted reader, within the setting's age
  select r.* into v_read from pipeline.page_identity_reads r
   where r.course_id = p_course and r.code = v_code and r.page_url = v_url
     and r.read_at > now() - make_interval(days => security.pipeline_num_v1('ondemand.page_identity_max_age_days', 30)::int)
   order by r.read_at desc limit 1;
  if found then
    return jsonb_build_object('proved', true, 'reason', 'fee_row_by_cricos_read_on_page', 'cricos', v_key_code, 'read_at', v_read.read_at, 'storage_path', v_read.storage_path);
  end if;
  return jsonb_build_object('proved', false, 'reason', 'course_code_not_on_its_page', 'page_basis', v_basis);
end $function$;

-- next: says whether each bound page is one of the university's course pages (the mapping's url_pattern); only those are fetched
create or replace function public.svc_ondemand_next_v1(p_run uuid, p_token text, p_limit integer) returns jsonb
language plpgsql security definer set search_path = '' as $function$
declare r pipeline.ondemand_runs%rowtype := security.ondemand_run_auth_v1(p_run, p_token); v_map jsonb; v_items jsonb; v_pat text;
begin
  select m.mapping into v_map from pipeline.uni_adapter_mapping_versions m where m.provider_id = r.provider_id and m.version = r.mapping_version;
  v_pat := nullif(v_map->>'url_pattern', '');
  select coalesce(jsonb_agg(z order by z->>'course_id'), '[]'::jsonb) into v_items from (
    select jsonb_build_object('course_id', c.id, 'course_code', c.course_code, 'duration_value', c.duration_value, 'duration_unit', c.duration_unit,
           'url', g.url, 'page_basis', g.basis, 'evidence_id', g.evidence_id, 'storage_path', e.storage_path,
           'in_pattern', coalesce(v_pat is not null and g.url ~* v_pat, false),
           'fenced', (r.fence->'claims') ? security.mdg_fence_key_v1(c.id, 'fees')) z
      from catalogue.courses c
      left join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound'
      left join pipeline.evidence_artifacts e on e.id = g.evidence_id
     where c.provider_id = r.provider_id and c.lifecycle_status = 'active' and (r.cursor is null or c.id > r.cursor)
     order by c.id limit greatest(1, least(coalesce(p_limit, 25), 100))) q(z);  -- fixed: one call's ceiling
  return jsonb_build_object('run_id', r.id, 'provider_id', r.provider_id, 'fee_year', r.fee_year, 'mapping', v_map, 'request_id', r.request_id,
    'source_id', security.coverage_sweep_source(r.provider_id), 'credits_left', greatest(0, r.credit_cap - r.credits_used), 'calls', r.calls,
    'cricos_window', security.pipeline_num_v1('ondemand.cricos_window_chars', 400), 'items', v_items);
end $function$;

-- admit: records each row's page identity read (its own code on its own bound page) before the native writer, so C28 sees it in the same transaction
create or replace function public.svc_ondemand_admit_v1(p_run uuid, p_token text, p_rows jsonb, p_cursor uuid, p_credits numeric, p_counts jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $function$
declare r pipeline.ondemand_runs%rowtype := security.ondemand_run_auth_v1(p_run, p_token); a jsonb; v_rows jsonb; k text; v_counts jsonb; v_cap jsonb;
begin
  -- C11: producer authority is checked again at every write; a certificate revoked or expired since the start writes nothing (the evidence is kept)
  v_cap := security.mdg_capability_check_v1((select p.country_id from catalogue.providers p where p.id = r.provider_id), 'ondemand', 'mapping:v' || r.mapping_version,
                                            'provider:' || r.provider_id::text);
  if v_cap->>'mode' = 'OFF' or not coalesce(v_cap->'allowed_actions', '[]'::jsonb) ? 'admit_fee' then
    update pipeline.ondemand_runs set cursor = coalesce(p_cursor, cursor), credits_used = credits_used + greatest(0, coalesce(p_credits, 0)),
           counts = jsonb_set(counts, '{held:capability}', to_jsonb(coalesce((counts->>'held:capability')::int, 0) + jsonb_array_length(coalesce(p_rows, '[]'::jsonb))))
     where id = p_run;
    return jsonb_build_object('rows', '[]'::jsonb, 'counts', jsonb_build_object('held:capability', jsonb_array_length(coalesce(p_rows, '[]'::jsonb))), 'capability', v_cap);
  end if;
  -- only courses this run holds the fence of are written; the others are counted as fenced out
  select coalesce(jsonb_agg(x), '[]'::jsonb) into v_rows from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb)) x
   where (r.fence->'claims') ? security.mdg_fence_key_v1((x->>'course_id')::uuid, 'fees');
  -- s1575: the code read on the course's own bound page (same address, same course code, the run's university) is kept as the course's identity read
  insert into pipeline.page_identity_reads as pir (course_id, code, page_url, storage_path, evidence_id, reader, run_id)
  select c.id, upper(x->>'page_code'), g.url, x->>'page_storage_path', nullif(x->>'evidence_id', '')::uuid, 'ondemand_engine:mapping:v' || r.mapping_version, p_run
    from jsonb_array_elements(v_rows) x
    join catalogue.courses c on c.id = (x->>'course_id')::uuid and c.provider_id = r.provider_id
    join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound'
   where upper(x->>'page_code') ~ '^[0-9]{6}[A-Z]$' and upper(x->>'page_code') = upper(c.course_code)
     and x->>'page_url' = g.url and coalesce(x->>'page_storage_path', '') <> ''
  on conflict (course_id, storage_path) do update set read_at = now(), run_id = excluded.run_id, code = excluded.code;
  a := security.native_fee_admit_v1(v_rows, r.fence, 'ondemand:' || p_run::text);
  v_counts := r.counts;
  for k in select jsonb_object_keys(coalesce(a->'counts', '{}'::jsonb) || coalesce(p_counts, '{}'::jsonb)) loop
    v_counts := jsonb_set(v_counts, array[k], to_jsonb(coalesce((v_counts->>k)::numeric, 0) + coalesce((a->'counts'->>k)::numeric, 0) + coalesce((p_counts->>k)::numeric, 0)));
  end loop;
  if jsonb_array_length(coalesce(p_rows, '[]'::jsonb)) > jsonb_array_length(v_rows) then
    v_counts := jsonb_set(v_counts, '{held:fenced_out}', to_jsonb(coalesce((v_counts->>'held:fenced_out')::int, 0) + jsonb_array_length(p_rows) - jsonb_array_length(v_rows)));
  end if;
  v_counts := jsonb_set(v_counts, '{readback}', coalesce(v_counts->'readback', '{}'::jsonb));
  for k in select jsonb_object_keys(coalesce(a->'readback', '{}'::jsonb)) loop
    v_counts := jsonb_set(v_counts, array['readback', k], to_jsonb(coalesce((v_counts->'readback'->>k)::int, 0) + (a->'readback'->>k)::int));
  end loop;
  update pipeline.ondemand_runs set cursor = coalesce(p_cursor, cursor), credits_used = credits_used + greatest(0, coalesce(p_credits, 0)), counts = v_counts where id = p_run;
  return a;
end $function$;

revoke all on function public.svc_ondemand_next_v1(uuid, text, integer) from public, anon, authenticated;
revoke all on function public.svc_ondemand_admit_v1(uuid, text, jsonb, uuid, numeric, jsonb) from public, anon, authenticated;
grant execute on function public.svc_ondemand_next_v1(uuid, text, integer) to service_role;
grant execute on function public.svc_ondemand_admit_v1(uuid, text, jsonb, uuid, numeric, jsonb) to service_role;

do $post$
begin
  raise notice 's1575 post-check: proof md5 %, next md5 %, admit md5 %',
    md5(pg_get_functiondef('security.fee_source_identity_proof_v1(uuid,uuid,text,text)'::regprocedure)),
    md5(pg_get_functiondef('public.svc_ondemand_next_v1(uuid,text,integer)'::regprocedure)),
    md5(pg_get_functiondef('public.svc_ondemand_admit_v1(uuid,text,jsonb,uuid,numeric,jsonb)'::regprocedure));
end $post$;
