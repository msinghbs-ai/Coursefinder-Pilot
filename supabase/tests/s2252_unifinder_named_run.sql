-- Guards: CF-247 s2252 UniFinder-AimAtCoverage (COORD-S1 release 426 §3). Run after the migration, then rolled back.
-- The submit is replaced inside this transaction by one that only answers with a job id, so no reader job, no model call and no spend can come from
-- it. Every run row, event and entry source written below is undone.
--   (A) one university and one field named: that pair only, one run row with its sampled pages, and the receipt names what was asked;
--   (B) the day's cap still stops a named run;
--   (C) security.unifinder_run_v1() still answers its callers: at most unifinder.universities_per_run universities, each of the countries the pipeline
--       works on;
--   (D) no mapping version, reader rule or setting changes; the build key and the validator do not move.
-- Ends with CF-DBTEST-PASSED and the figures. No temporary objects (scripts/ci/db-test.sh rolls back).
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit

create or replace function public.svc_ondemand_submit_v1(p_provider uuid, p_route text, p_evidence uuid[] default null, p_pilot_tag text default null, p_mapping jsonb default null,
  p_fee_year integer default null, p_reason text default null, p_reader_version text default null, p_providers uuid[] default null)
returns jsonb language sql security definer set search_path to '' as $stub$
  select jsonb_build_object('jobs', jsonb_build_array(gen_random_uuid()), 'items', cardinality(p_evidence), 'route', p_route)
$stub$;

do $t$
declare a jsonb; b jsonb; r record; v_tried int := 0; v_out jsonb; v_maps bigint; v_rules bigint; v_set text; v_key text := security.d74_build_key_v1(); v_md5 text := security.pilot_write_validator_md5_v1(); v_msg text; v_before bigint;
begin
  select count(*) into v_maps from pipeline.uni_adapter_mapping_versions; select count(*) into v_rules from pipeline.reader_rules; select coalesce(max(id), 0) into v_before from pipeline.unifinder_runs;
  select md5(string_agg(s.toolset_key || s.key || s.value::text, ',' order by s.toolset_key, s.key)) into v_set from pipeline.platform_toolset_settings s;

  -- (A) the first groups of the list, until one has a page to sample
  for r in select c.provider_id p, c.field f, c.readable_gaps n from security.unifinder_candidates_v2(6) c where c.field <> 'scholarships' loop
    v_tried := v_tried + 1; a := security.unifinder_run_v2(r.p, r.f);
    exit when (a->>'submitted')::int > 0;
  end loop;
  if (a->>'submitted')::int is distinct from 1 then raise exception 's2252 (A): no named run was sent after %: %', v_tried, a; end if;
  if (select count(*) from pipeline.unifinder_runs u where u.id > v_before) <> 1
     or not exists (select 1 from pipeline.unifinder_runs u where u.id > v_before and u.provider_id = r.p and u.field = r.f and u.state = 'submitted' and u.job_id = (a->>'job')::uuid and jsonb_array_length(u.pages) > 0) then
    raise exception 's2252 (A): the run row is not the named pair'; end if;
  if not exists (select 1 from pipeline.admin_control_events e where e.area = 'unifinder' and e.action = 'run_submitted' and e.target = a->>'job'
                   and e.detail->'named'->>'provider_id' = r.p::text and e.detail->'named'->>'field' = r.f) then raise exception 's2252 (A): the receipt does not name what was asked'; end if;
  v_out := jsonb_build_object('named', jsonb_build_object('field', r.f, 'readable_gaps', r.n, 'groups_tried', v_tried, 'pages', (select jsonb_array_length(u.pages) from pipeline.unifinder_runs u where u.id > v_before)));

  -- (B)
  begin
    update pipeline.unifinder_runs set cost_usd = 1000 where id > v_before;
    b := security.unifinder_run_v2(r.p, r.f);
    if b->>'refused' is distinct from 'UNIFINDER_DAILY_CAP' then raise exception 's2252 (B): the day''s cap did not stop a named run: %', b; end if;
    raise exception using errcode = 'P0001', message = 'S2252-UNDO';
  exception when raise_exception then get stacked diagnostics v_msg = message_text; if v_msg <> 'S2252-UNDO' then raise exception '%', v_msg; end if; end;

  -- (C)
  select coalesce(max(id), 0) into v_before from pipeline.unifinder_runs;
  b := security.unifinder_run_v1();
  if coalesce((b->>'submitted')::int, 0) < 1
     or (b->>'submitted')::int > security.pipeline_num_v1('unifinder.universities_per_run', 3)::int * security.pipeline_num_v1('unifinder.calls_per_university', 1)::int then
    raise exception 's2252 (C): unifinder_run_v1 answered %', b; end if;
  if exists (select 1 from pipeline.unifinder_runs u join catalogue.providers p on p.id = u.provider_id join ref.countries k on k.id = p.country_id
              where u.id > v_before and not (security.toolset_setting('pipeline', 'd74.countries') ? k.iso_alpha2::text)) then raise exception 's2252 (C): a run outside the countries of the setting'; end if;
  v_out := v_out || jsonb_build_object('nothing_named', (select jsonb_agg(jsonb_build_object('university', left(p.canonical_name, 32), 'field', u.field, 'pages', jsonb_array_length(u.pages)) order by u.id)
                                         from pipeline.unifinder_runs u join catalogue.providers p on p.id = u.provider_id where u.id > v_before));

  -- (D)
  if (select count(*) from pipeline.uni_adapter_mapping_versions) <> v_maps or (select count(*) from pipeline.reader_rules) <> v_rules then raise exception 's2252 (D): a mapping or a rule was written'; end if;
  if (select md5(string_agg(s.toolset_key || s.key || s.value::text, ',' order by s.toolset_key, s.key)) from pipeline.platform_toolset_settings s) is distinct from v_set then raise exception 's2252 (D): a setting changed'; end if;
  if security.d74_build_key_v1() is distinct from v_key or security.pilot_write_validator_md5_v1() is distinct from v_md5 then raise exception 's2252 (D): a build key moved'; end if;
  raise exception 'CF-DBTEST-PASSED s2252 named run: %', v_out;
end $t$;
