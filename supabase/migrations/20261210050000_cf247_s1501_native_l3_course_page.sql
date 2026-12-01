-- CF-247 s1501 (1 Dec 2026, S1-Build single engineering channel; Platform Admin 12:06 AEDT, option b, DW-32.N1): native module native-l3-course-page.
-- A course whose bound course page (CRICOS-proved) does not print its entry requirements but links to the provider page that does. The coverage-sweep
-- worker (mode native_l3_course_read, on demand, one course) takes the one link on the bound page's own site whose words or address name entry or
-- admission requirements, reads it once directly (robots.txt respected, no Firecrawl, $0), stores the copy as evidence (this release:
-- public.svc_native_l3_course_store_v1), and reads it with the production course-entry reader (prompt course-entry-v1, route course_entry_requirements,
-- pinned model, provider data collection denied) inside public.svc_native_l3_budget_v1. Its rows (every quote proved on the page text) are recorded in
-- pipeline.native_l3_course_reads (this release).
-- security.native_l3_course_page_v1 (this release) is the module's registered caller, one target of the existing rollup scheduler (no new cron job). It
-- takes up to batch.native_l3_course_page complete reads not yet submitted and submits one exact-course AER candidate a course through
-- security.native_intake_submit_v1: its requirement row (international, then all, then domestic; a stated condition before a general note) proved on the
-- linked page's stored copy (content hash named), and the course page's CRICOS line proved on the bound page's stored copy. The intake verifier proves
-- both quotes again; security.structured_intake_record_v1 then decides as for any exact-course candidate (active course, code quote, no active rows, no
-- lock, no read waiting, no earlier decision), and a person decides in Layer 4. Nothing is admitted or published by this module.
-- One change to security.structured_intake_record_v1 (one checked fragment of its live definition, md5 read 1 Dec 2026 12:12 AEDT): a requirement quote
-- is taken from the course's bound page, as before, or from the page that bound page links to, only where this module recorded that link from that bound
-- page (security.native_l3_course_link_v1). Every other candidate is decided exactly as before.
-- G1: one rollup target (no new cron job). G2: batch.native_l3_course_page is a setting. G3: no consumer object (checked). Locks and cron unchanged.
-- Replaces: security.structured_intake_record_v1 as it was (one fragment)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $g$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'guard: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if to_regprocedure('security.native_intake_submit_v1(text,text,jsonb)') is null or to_regprocedure('public.svc_native_l3_budget_v1()') is null then
    raise exception 'pre-check: the native intake boundary (s1400) and the native L3 budget (s1411) are required';
  end if;
  if md5(pg_get_functiondef('security.structured_intake_record_v1(uuid,jsonb)'::regprocedure)) <> '51050a246c6fa607ae88cbb67d675e60' then
    raise exception 'pre-check: structured_intake_record_v1 changed since it was read';
  end if;
  if exists (select 1 from pipeline.native_intake_modules where module_key = 'native-l3-course-page') then
    raise exception 'pre-check: native-l3-course-page is already registered';
  end if;
end $g$;

create temp table s1501_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job where active) cron;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'batch.native_l3_course_page', 'Native L3 course pages: reads submitted a run',
   'How many complete native course-page reads (a course page''s linked entry-requirements page, read once directly and by the course-entry reader) one run submits to the governed intake, one exact-course candidate a course. Each quote is proved again on its stored copy; a person decides in Layer 4.',
   'number', to_jsonb(5), 1, 50, 'reads', 1614, 'Job sizes', 'security.native_l3_course_page_v1 (rollup target native-l3-course-page)', 'CF-247 s1501 (Platform Admin 1 Dec 2026 12:06, option b)')
on conflict do nothing;

create table pipeline.native_l3_course_reads (
  id uuid primary key default gen_random_uuid(),
  course_id uuid not null references catalogue.courses(id),
  course_page_evidence_id uuid references pipeline.evidence_artifacts(id),
  course_page_url text,
  course_page_sha256 text,
  code_quote text,
  read_url text,
  read_evidence_id uuid references pipeline.evidence_artifacts(id),
  read_sha256 text,
  status text not null check (status in ('read', 'no_rows', 'refused')),
  complete boolean not null default false,
  rows jsonb not null default '[]'::jsonb,
  dropped jsonb not null default '[]'::jsonb,
  model text,
  prompt_version text,
  reader text,
  cost_usd numeric,
  note text,
  worker text,
  created_at timestamptz not null default now(),
  submitted_at timestamptz,
  intake_item_id uuid,
  submit_note text
);
comment on table pipeline.native_l3_course_reads is 'CF-247 s1501: native module native-l3-course-page. One row a read: the bound course page, the entry-requirements page it links to (read once directly, stored as evidence), the course-entry reader''s rows (quotes proved on the page text) and, once submitted by security.native_l3_course_page_v1, the governed intake item. Nothing here is admitted.';
create index native_l3_course_reads_course_idx on pipeline.native_l3_course_reads (course_id, created_at desc);
create index native_l3_course_reads_unsubmitted_idx on pipeline.native_l3_course_reads (created_at) where submitted_at is null and status = 'read';
alter table pipeline.native_l3_course_reads enable row level security;
revoke all on pipeline.native_l3_course_reads from public, anon, authenticated;

-- the course the worker may read: active, no active entry rows, no lock, no entry read waiting or decided against, with a bound course page held as a copy
create or replace function public.svc_native_l3_course_target_v1(p_course text)
returns jsonb language plpgsql stable security definer set search_path to '' as $f$
declare c record; g record; v_why text;
begin
  select k.id, k.course_code, k.provider_id, k.lifecycle_status, coalesce(k.display_title, k.canonical_title) title, p.display_name provider_name into c
    from catalogue.courses k join catalogue.providers p on p.id = k.provider_id
   where k.id::text = btrim(coalesce(p_course, '')) or upper(k.course_code) = upper(btrim(coalesce(p_course, '')))
   order by (k.id::text = btrim(coalesce(p_course, ''))) desc limit 1;
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'course not found'); end if;
  select b.url, e.id evidence_id, e.source_url, e.storage_path, e.content_hash into g
    from pipeline.coverage_course_pages b join pipeline.evidence_artifacts e on e.id = b.evidence_id
   where b.course_id = c.id and b.status = 'bound' and e.storage_path is not null order by b.bound_at desc nulls last limit 1;
  v_why := case
    when c.lifecycle_status <> 'active' then 'the course is not active'
    when exists (select 1 from catalogue.course_entry_requirements r where r.course_id = c.id and r.status in ('active', 'proposed')) then 'the course already has active or proposed entry rows'
    when exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id and l.field in ('entry_requirements', 'all')) then 'the course entry requirements are locked'
    when exists (select 1 from pipeline.layer4_review_items o where o.entity_id = c.id and o.field_code = 'course_entry_first_read') then 'an entry read of this course is in Layer 4 or was decided'
    when g.url is null then 'the course has no bound course page held as a copy'
    when not exists (select 1 from pipeline.native_intake_modules m where m.module_key = 'native-l3-course-page' and m.enabled) then 'native-l3-course-page is not enabled'
    end;
  if v_why is not null then return jsonb_build_object('ok', false, 'error', v_why, 'course_id', c.id); end if;
  return jsonb_build_object('ok', true, 'course_id', c.id, 'course_code', c.course_code, 'provider_id', c.provider_id, 'provider_name', c.provider_name, 'title', c.title,
    'page', jsonb_build_object('evidence_id', g.evidence_id, 'source_url', g.source_url, 'bound_url', g.url, 'storage_path', g.storage_path, 'content_hash', g.content_hash),
    'route', security.ai_route_v1('course_entry_requirements'),
    'page_chars', security.pipeline_num_v1('enrich.course_entry_page_chars', 100000));
end $f$;
revoke all on function public.svc_native_l3_course_target_v1(text) from public, anon, authenticated;
grant execute on function public.svc_native_l3_course_target_v1(text) to service_role;
comment on function public.svc_native_l3_course_target_v1(text) is 'CF-247 s1501: the course the native course-page read may take (active, no active or proposed entry rows, no lock, no entry read in Layer 4, a bound course page held as a copy), with the course-entry route.';

-- the linked page's copy, read once directly by the worker, registered as evidence
create or replace function public.svc_native_l3_course_store_v1(p_course uuid, p_url text, p_storage_path text, p_sha text, p_http int)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v_ev uuid; v_pid uuid;
begin
  select provider_id into v_pid from catalogue.courses where id = p_course;
  if v_pid is null then raise exception 'INVALID_INPUT: course'; end if;
  if coalesce(p_url, '') !~ '^https://' or coalesce(p_sha, '') !~ '^[0-9a-f]{64}$'
     or coalesce(p_storage_path, '') <> 'layer2/native/' || v_pid::text || '/' || p_sha || '.html.gz' then
    raise exception 'INVALID_INPUT: stored copy';
  end if;
  select e.id into v_ev from pipeline.evidence_artifacts e where e.source_url = p_url and e.content_hash = p_sha and e.storage_path = p_storage_path limit 1;
  if v_ev is null then
    insert into pipeline.evidence_artifacts (evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata)
    values ('source_snapshot', p_url, p_storage_path, p_sha, 'text/html', now(),
            jsonb_build_object('kind', 'native_l3_course_link', 'read_via', 'direct', 'http', p_http, 'course_id', p_course, 'change', 's1501'))
    returning id into v_ev;
  end if;
  return jsonb_build_object('evidence_id', v_ev);
end $f$;
revoke all on function public.svc_native_l3_course_store_v1(uuid, text, text, text, int) from public, anon, authenticated;
grant execute on function public.svc_native_l3_course_store_v1(uuid, text, text, text, int) to service_role;
comment on function public.svc_native_l3_course_store_v1(uuid, text, text, text, int) is 'CF-247 s1501: registers the copy of a course page''s linked entry-requirements page, read once directly by the worker (layer2/native/<provider>/<sha>.html.gz).';

-- the read as the worker made it; the course page and its link are bound here from the course's own bound page, never taken from the worker
create or replace function public.svc_native_l3_course_read_v1(p_args jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare g record; v_id uuid; v_course uuid; v_rev uuid;
begin
  begin v_course := (p_args->>'course_id')::uuid; v_rev := nullif(p_args->>'read_evidence_id', '')::uuid; exception when others then raise exception 'INVALID_INPUT: id'; end;
  select e.id, e.source_url, e.content_hash into g from pipeline.evidence_artifacts e
   where e.id = (p_args->>'course_page_evidence_id')::uuid
     and exists (select 1 from pipeline.coverage_course_pages b where b.course_id = v_course and b.status = 'bound' and b.evidence_id = e.id);
  if g.id is null then raise exception 'INVALID_INPUT: the course page is not the course''s bound page'; end if;
  if v_rev is not null and not exists (select 1 from pipeline.evidence_artifacts e where e.id = v_rev and e.source_url = p_args->>'read_url' and e.content_hash = p_args->>'read_sha256') then
    raise exception 'INVALID_INPUT: the read copy is not registered';
  end if;
  insert into pipeline.native_l3_course_reads (course_id, course_page_evidence_id, course_page_url, course_page_sha256, code_quote, read_url, read_evidence_id, read_sha256,
                                               status, complete, rows, dropped, model, prompt_version, reader, cost_usd, note, worker)
  values (v_course, g.id, g.source_url, g.content_hash, left(p_args->>'code_quote', 300), left(p_args->>'read_url', 2000), v_rev, p_args->>'read_sha256',
          coalesce(p_args->>'status', 'refused'), coalesce((p_args->>'complete')::boolean, false),
          case when jsonb_typeof(p_args->'rows') = 'array' then p_args->'rows' else '[]'::jsonb end,
          case when jsonb_typeof(p_args->'dropped') = 'array' then p_args->'dropped' else '[]'::jsonb end,
          left(p_args->>'model', 120), left(p_args->>'prompt_version', 60), left(p_args->>'reader', 60), nullif(p_args->>'cost_usd', '')::numeric,
          left(p_args->>'note', 500), left(p_args->>'worker', 120))
  returning id into v_id;
  return jsonb_build_object('read_id', v_id, 'status', coalesce(p_args->>'status', 'refused'), 'rows', jsonb_array_length(case when jsonb_typeof(p_args->'rows') = 'array' then p_args->'rows' else '[]'::jsonb end));
end $f$;
revoke all on function public.svc_native_l3_course_read_v1(jsonb) from public, anon, authenticated;
grant execute on function public.svc_native_l3_course_read_v1(jsonb) to service_role;
comment on function public.svc_native_l3_course_read_v1(jsonb) is 'CF-247 s1501: records one native course-page read (pipeline.native_l3_course_reads); the course page must be the course''s bound page.';

-- the link test the record step uses: this module's item, its course's bound page, and the page this module read from it
create or replace function security.native_l3_course_link_v1(p_item uuid, p_bound text, p_url text)
returns boolean language sql stable security definer set search_path to '' as $f$
  select exists (
    select 1 from pipeline.structured_intake_items i join pipeline.native_l3_course_reads r on r.intake_item_id = i.id
     where i.id = p_item and i.submitter = 'native-l3-course-page' and r.course_id = i.course_id and r.status = 'read'
       and security.structured_intake_url_v1(r.course_page_url) = security.structured_intake_url_v1(p_bound)
       and security.structured_intake_url_v1(r.read_url) = security.structured_intake_url_v1(p_url))
$f$;
revoke all on function security.native_l3_course_link_v1(uuid, text, text) from public, anon, authenticated, service_role;
comment on function security.native_l3_course_link_v1(uuid, text, text) is 'CF-247 s1501: true when the intake item is native-l3-course-page''s and it read p_url as the page the course''s bound page p_bound links to.';

-- the registered caller
create or replace function security.native_l3_course_page_v1()
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s1501: registered caller of native module native-l3-course-page (see the migration header). One exact-course candidate a course a run.
declare
  v_lim int := greatest(1, security.pipeline_num_v1('batch.native_l3_course_page', 5)::int);
  r record; w jsonb; v_key text; v_items jsonb := '[]'::jsonb; v_reads uuid[] := '{}'; v_keys text[] := '{}'; v_skip jsonb := '[]'::jsonb; v_res jsonb; c record;
begin
  for r in
    select x.* from pipeline.native_l3_course_reads x
     where x.status = 'read' and x.complete and x.submitted_at is null and jsonb_array_length(x.rows) > 0
       and x.read_evidence_id is not null and coalesce(x.code_quote, '') <> ''
     order by x.created_at limit v_lim
  loop
    select k.id, k.course_code, k.provider_id into c from catalogue.courses k where k.id = r.course_id;
    if position(upper(coalesce(c.course_code, '#')) in upper(r.code_quote)) = 0 then
      update pipeline.native_l3_course_reads set submitted_at = now(), submit_note = 'not submitted: the course page line does not print the course code' where id = r.id;
      v_skip := v_skip || jsonb_build_array(jsonb_build_object('read', r.id, 'reason', 'code quote')); continue;
    end if;
    if exists (select 1 from pipeline.native_l3_course_reads y where y.course_id = r.course_id and y.id <> r.id and y.intake_item_id is not null) then
      update pipeline.native_l3_course_reads set submitted_at = now(), submit_note = 'not submitted: an earlier read of this course was submitted' where id = r.id;
      v_skip := v_skip || jsonb_build_array(jsonb_build_object('read', r.id, 'reason', 'course already submitted')); continue;
    end if;
    select z.e into w from jsonb_array_elements(r.rows) with ordinality z(e, o)
     where coalesce(z.e->>'quote', '') <> '' and coalesce(z.e->>'description', '') <> ''
     order by case z.e->>'audience' when 'international' then 0 when 'all' then 1 else 2 end, (z.e->>'kind' = 'general_note'), z.o limit 1;
    if w is null then
      update pipeline.native_l3_course_reads set submitted_at = now(), submit_note = 'not submitted: no row with a quote and a description' where id = r.id;
      continue;
    end if;
    v_key := 'native-l3-course-v1:' || r.id::text || ':' || left(r.read_sha256, 16);
    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'domain', 'aer', 'scope', 'exact_course', 'status', 'READY', 'provider_id', c.provider_id, 'course_id', c.id, 'course_code', c.course_code,
      'provider_code', null, 'study_level', null, 'edition', null, 'audience', coalesce(w->>'audience', 'all'), 'unresolved', null, 'provisional_key', v_key,
      'facts', jsonb_build_object('basis', replace(coalesce(w->>'kind', 'general_note'), '_', ' '), 'minimum', left(w->>'description', 300),
                                  'complete', jsonb_array_length(r.rows) = 1, 'comparison_only', false, 'rows_read', jsonb_array_length(r.rows),
                                  'source_url', r.read_url, 'reader', 'native-l3-course-v1', 'prompt_version', r.prompt_version, 'native_read', r.id),
      'proof', jsonb_build_array(
        jsonb_build_object('mime', 'text/html', 'quote', w->>'quote', 'sha256', r.read_sha256, 'final_url', r.read_url, 'retrieved_at', r.created_at,
                           'source', 'native course-page read ' || left(r.id::text, 8), 'locator', 'entry-requirements page linked from the course page — ' || coalesce(w->>'kind', '')),
        jsonb_build_object('mime', 'text/html', 'quote', r.code_quote, 'sha256', r.course_page_sha256, 'final_url', r.course_page_url, 'retrieved_at', r.created_at,
                           'source', 'bound course page ' || left(r.course_page_evidence_id::text, 8), 'locator', 'course page — exact course code'))));
    v_reads := v_reads || r.id; v_keys := v_keys || v_key;
  end loop;
  if jsonb_array_length(v_items) = 0 then return jsonb_build_object('submitted', 0, 'skipped', v_skip); end if;
  v_res := security.native_intake_submit_v1('native-l3-course-page',
             'native-l3-course-page:' || to_char(now() at time zone 'Australia/Melbourne', 'YYYYMMDD"T"HH24MI'), v_items);
  update pipeline.native_l3_course_reads x
     set submitted_at = now(),
         intake_item_id = (select i.id from pipeline.structured_intake_items i where i.submitter = 'native-l3-course-page' and i.candidate_key = v_keys[array_position(v_reads, x.id)]),
         submit_note = 'submitted'
   where x.id = any(v_reads);
  return jsonb_build_object('submitted', jsonb_array_length(v_items), 'reads', to_jsonb(v_reads), 'skipped', v_skip, 'intake', v_res);
end $f$;
revoke all on function security.native_l3_course_page_v1() from public, anon, authenticated, service_role;
comment on function security.native_l3_course_page_v1() is 'CF-247 s1501: registered caller of native module native-l3-course-page. Submits complete native course-page reads (pipeline.native_l3_course_reads), one exact-course AER candidate a course, through security.native_intake_submit_v1; the verifier, the record rules and a person in Layer 4 decide.';

insert into pipeline.native_intake_modules (module_key, layer, caller_proc, domains, enabled, owner_lane, reason, change_ref)
values ('native-l3-course-page', 'l3', 'security.native_l3_course_page_v1()', array['aer'], true, 'S1-Build',
        'Native L3 course-page reads: the entry-requirements page a bound course page links to, read once directly and by the course-entry reader; every quote proved again on its stored copy; a person decides',
        'CF-247 s1501 (Platform Admin 1 Dec 2026 12:06, option b, DW-32.N1)');

-- G1: one target of the existing rollup scheduler (no new cron job). A run with nothing waiting is one indexed read.
insert into pipeline.rollup_targets (target_code, legacy_job, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, note)
values ('native-l3-course-page', null, $c$select security.native_l3_course_page_v1()$c$, md5($c$select security.native_l3_course_page_v1()$c$),
        '27 * * * *', 'A', 50, true, 'live', 5000,
        's1501 (1 Dec 2026): submits complete native course-page reads to the governed intake (batch.native_l3_course_page a run); nothing waiting is a no-op');

-- the record step: a requirement quote may come from the page this module read from the course's bound page
do $r$
declare d text := pg_get_functiondef('security.structured_intake_record_v1(uuid,jsonb)'::regprocedure);
        o text := '     where security.structured_intake_url_v1(q.p->>''final_url'') = security.structured_intake_url_v1(g.url)';
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'pre-check: the bound-page test is not where it was read'; end if;
  execute replace(d, o,
'     -- s1501: the course''s bound page, or the entry-requirements page native-l3-course-page read from that bound page
     where (security.structured_intake_url_v1(q.p->>''final_url'') = security.structured_intake_url_v1(g.url)
            or security.native_l3_course_link_v1(i.id, g.url, q.p->>''final_url''))');
end $r$;

do $p$
declare b record;
begin
  select * into b from s1501_before;
  if (select count(*) from pipeline.manual_locks) <> b.locks then raise exception 'post-check: manual locks changed'; end if;
  if (select count(*) from cron.job where active) <> b.cron then raise exception 'post-check: active cron count changed'; end if;
  if not exists (select 1 from pipeline.native_intake_modules where module_key = 'native-l3-course-page' and caller_proc = 'security.native_l3_course_page_v1()' and enabled) then
    raise exception 'post-check: native-l3-course-page is not registered';
  end if;
  if exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) r(n)
              where exists (select 1 from pg_catalog.pg_roles x where x.rolname = r.n)
                and pg_catalog.has_function_privilege(r.n, 'security.native_l3_course_page_v1()'::regprocedure, 'execute')) then
    raise exception 'post-check: a client role can execute the native caller';
  end if;
  if position('native_l3_course_link_v1' in pg_get_functiondef('security.structured_intake_record_v1(uuid,jsonb)'::regprocedure)) = 0 then
    raise exception 'post-check: the record step does not take the linked page';
  end if;
  if (security.consumer_api_check_v1()->>'functions')::int <> 75 then raise exception 'post-check: consumer API changed'; end if;
end $p$;
