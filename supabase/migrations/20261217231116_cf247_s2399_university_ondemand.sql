-- CF-247 s2399 UI-University-OnDemand (Platform Admin, approved by name PA-2027-01-02-2216; COORD-S1 release 737; author lane S2-Build-2). Database part of the screen.
-- Generic engine: no university, country, course or value is written here.
--   Reader workbench > Universities gets one panel for a university, from finding its pages to its live values. The steps already exist; three things were missing for a signed person:
--   (1) public.admin_university_ondemand_v1('view'): what each step stands at, read live in one call. Reads only.
--   (2) public.admin_university_ondemand_v1('test'): a signed entry in front of public.svc_ondemand_submit_v1: one saved version of the settings, read on every stored course page of the university. It keeps the role the
--       existing route asks (PIM Admin and above), writes no catalogue value and switches nothing on. 'test_result' tells what it read.
--   (3) public.admin_university_ondemand_v1('admit'): Admit now for the whole university with the chosen fields, in the same two requests as public.svc_admit_now_university_v1, each through public.admin_basic_admit_now_v1,
--       which checks the role and leaves the receipt. public.admit_now_university_status_v1 reports it, unchanged.
--   Switching on stays in public.admin_mapping_modules_v1 and finding and capturing pages in public.admin_ondemand_run_v1, both unchanged. The panel has no way to pass a version.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job. No temporary objects. Nothing is admitted by this file. Spend: none.
-- Replaces: nothing
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2399-university-ondemand-contract.spec.mjs; rolled-back database test supabase/tests/s2399_university_ondemand.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if to_regprocedure('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])') is null or to_regprocedure('public.admit_now_university_status_v1(uuid)') is null
     or to_regprocedure('public.admin_basic_admit_now_v1(jsonb)') is null then raise exception 's2399 pre-flight: a route the panel calls is missing'; end if;
  perform set_config('s2399.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at)
select 'pipeline', v.key, v.label, v.help, v.kind, v.value::jsonb, v.lo, v.hi, v.unit, v.sort, 'CF-247 s2399 UI-University-OnDemand: starting value', 'Admit now', 'public.admin_university_ondemand_v1 (s2399)', now()
  from (values
    ('university_ondemand.pages_listed', 'University on demand: pages listed in a test result', 'The most pages a test result lists one by one. The counts always cover every page.', 'number', '300', 10, 2000, 'pages', 906),
    ('university_ondemand.versions_listed', 'University on demand: versions and tests listed', 'The most saved versions, and the most earlier tests, the panel lists.', 'number', '10', 1, 50, 'lines', 907)) v(key, label, help, kind, value, lo, hi, unit, sort)
on conflict (toolset_key, key) do nothing;

-- the fields the panel shows, and what switches each on: module = a switched-on settings version, rule = a reader rule of the university, null = no setting of its own
create function security.university_ondemand_fields_v1()
returns table (field text, sort integer, scope text, module text, rule_field text, rule_key text)
language sql immutable set search_path to ''
as $function$
  -- fixed: the fields of the Admit now request (security.admit_now_enqueue_v1) and its scope for each, in its order
  values ('links', 1, 'universities', null, null, null), ('fees', 2, 'universities', 'fees', null, null), ('intakes', 3, 'universities', 'intakes', null, null), ('deadline', 4, 'universities', 'intakes', null, null),
         ('english', 5, 'courses', 'english', null, null), ('entry_wording', 6, 'courses', null, 'aer', 'heading_sections'), ('aer', 7, 'universities', null, 'aer', 'sources'), ('description', 8, 'courses', null, null, null),
         ('delivery', 9, 'courses', null, 'all', 'delivery_patterns'), ('campus', 10, 'courses', null, 'all', 'campus_patterns'), ('scholarships', 11, 'universities', 'scholarships', null, null), ('university', 12, 'universities', null, null, null)
$function$;
comment on function security.university_ondemand_fields_v1() is 'CF-247 s2399: the fields Admit now takes, each with its request scope and what switches it on. Reads nothing.';

create function security.university_ondemand_view_v1(p_provider uuid)
returns jsonb
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2399: one university, every step, read live. Reads only
declare
  v_max integer := greatest(1, security.pipeline_num_v1('university_ondemand.versions_listed', 10)::integer);
  v_name text; v_find jsonb; v_capture jsonb; v_settings jsonb; v_rules jsonb; v_versions jsonb; v_tests jsonb; v_admit jsonb; v_last jsonb; v_courses integer; v_with integer;
begin
  select coalesce(nullif(btrim(p.display_name), ''), p.canonical_name) into v_name from catalogue.providers p where p.id = p_provider and p.lifecycle_status = 'active';
  if v_name is null then raise exception 'INVALID_INPUT: not an active university' using errcode = '22023'; end if;
  select count(*), count(*) filter (where exists (select 1 from pipeline.coverage_course_pages g where g.course_id = c.id and g.status = 'bound' and g.evidence_id is not null)) into v_courses, v_with
    from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active' and c.open_to_international is distinct from false;
  -- 1 find pages
  select jsonb_build_object(
      'map', (select jsonb_build_object('at', coalesce(m.finished_at, m.started_at), 'state', m.state, 'refused', m.refused, 'addresses', m.urls_on_site)
                from pipeline.university_site_maps m where m.provider_id = p_provider order by (m.state = 'done') desc, m.started_at desc limit 1),
      'profile', (select jsonb_build_object('at', coalesce(u.finished_at, u.created_at), 'state', u.state, 'version', u.version) from pipeline.university_profiles u where u.provider_id = p_provider order by u.version desc limit 1),
      'roles', (select coalesce(jsonb_agg(jsonb_build_object('role', r.kind, 'found', r.n, 'stored', r.stored, 'missing', r.missing, 'failed', r.failed) order by r.n desc, r.kind), '[]'::jsonb)
                  from (select f.kind, count(*) n, count(*) filter (where f.evidence_id is not null) stored, count(*) filter (where f.evidence_id is null and f.state = 'planned') missing,
                               count(*) filter (where f.evidence_id is null and f.state = 'failed') failed
                          from pipeline.university_fetch_plans f where f.provider_id = p_provider group by f.kind) r),
      'courses', v_courses, 'courses_without_page', v_courses - v_with) into v_find;
  -- 2 stored pages
  select jsonb_build_object('pages', count(*), 'oldest', min(z.at), 'newest', max(z.at), 'missing', (select count(*) from pipeline.university_fetch_plans f where f.provider_id = p_provider and f.state = 'planned' and f.evidence_id is null)) into v_capture
    from (select e.id, e.captured_at at from pipeline.evidence_artifacts e where e.storage_path is not null and e.id in (select g.evidence_id from pipeline.coverage_course_pages g where g.provider_id = p_provider and g.status = 'bound'
             union select f.evidence_id from pipeline.university_fetch_plans f where f.provider_id = p_provider)) z;
  -- earlier tests of a saved version: the route's own record
  select coalesce(jsonb_agg(t.j order by t.at desc), '[]'::jsonb) into v_tests from (
    select s.submitted_at at, jsonb_build_object('job', s.job_id, 'at', s.submitted_at, 'pages', s.items, 'state', coalesce(j.state, 'queued'), 'version', (m->>'mapping_version')::integer) j
      from pipeline.reader_submissions s join pipeline.reader_job_manifests f on f.job_id = s.job_id left join pipeline.reader_jobs j on j.id = s.job_id
      cross join lateral jsonb_array_elements(case when jsonb_typeof(f.mappings) = 'array' then f.mappings else '[]'::jsonb end) m
     where s.route = 'fields_v1' and p_provider = any (s.provider_ids) and m->>'provider_id' = p_provider::text and pg_input_is_valid(m->>'mapping_version', 'integer')
       and not exists (select 1 from pipeline.mapping_module_state a where a.provider_id = p_provider and a.active_version = (m->>'mapping_version')::integer)
     order by s.submitted_at desc limit v_max) t;
  -- 3, 5 and 6: for each field with settings of its own, the version that is on and the newest saved one after it, with its test and its recorded answer
  select coalesce(jsonb_agg(jsonb_build_object('field', x.field, 'module', x.module, 'on_version', x.av, 'on_since', x.on_at,
           'saved', case when x.v is not null then jsonb_build_object('version', x.v, 'state', x.st, 'at', x.created_at, 'by', x.created_by) end,
           'tested', x.tested, 'checked', x.checked, 'may_switch_on', coalesce(x.st = 'qualified' and (x.checked->>'passed')::boolean, false)) order by x.sort), '[]'::jsonb) into v_settings
    from (select f.field, f.sort, f.module, a.active_version av, case when a.active_version is not null then a.updated_at end on_at, v.version v, v.state st, v.created_at, v.created_by,
                 (select jsonb_build_object('at', t->>'at', 'job', t->>'job', 'state', t->>'state', 'pages', t->'pages') from jsonb_array_elements(v_tests) t where (t->>'version')::integer = v.version
                     or exists (select 1 from pipeline.uni_adapter_mapping_versions z where z.provider_id = p_provider and z.version = (t->>'version')::integer and z.mapping = v.mapping) order by t->>'at' desc limit 1) tested,
                 coalesce((select jsonb_build_object('passed', coalesce((q.result->'modules'->q.module->>'passed')::boolean, (q.result->>'passed')::boolean, false), 'at', q.saved_at, 'by', q.saved_by,
                                                     'cases', q.result->'modules'->q.module->'cases', 'matched', q.result->'modules'->q.module->'matched', 'why', q.result->'modules'->q.module->>'why')
                             from pipeline.mapping_module_qualifications q where q.provider_id = p_provider and q.version = v.version and q.module = f.module order by q.id desc limit 1),
                          case when v.state = 'qualified' and v.qualification->'against_cases'->'modules' ? f.module then jsonb_build_object(
                                 'passed', coalesce((v.qualification->'against_cases'->'modules'->f.module->>'passed')::boolean, false), 'at', v.qualified_at, 'by', null,
                                 'cases', v.qualification->'against_cases'->'modules'->f.module->'cases', 'matched', v.qualification->'against_cases'->'modules'->f.module->'matched', 'why', v.qualification->'against_cases'->'modules'->f.module->>'why')
                               when v.state = 'qualified' and jsonb_typeof(v.qualification->'against_admitted'->'modules_passed') = 'array' then jsonb_build_object(
                                 'passed', v.qualification->'against_admitted'->'modules_passed' ? f.module, 'at', v.qualified_at, 'by', null, 'cases', null, 'matched', null, 'why', null) end) checked
            from security.university_ondemand_fields_v1() f left join pipeline.mapping_module_state a on a.provider_id = p_provider and a.module = f.module
            left join lateral (select y.version, y.state, y.created_at, y.created_by, y.qualified_at, y.qualification, y.mapping from pipeline.uni_adapter_mapping_versions y
                                where y.provider_id = p_provider and y.state <> 'retired' and y.version > coalesce(a.active_version, 0)
                                  and coalesce(security.workflow_requalify_block_v1(y.mapping, f.module), 'null'::jsonb) not in ('null'::jsonb, '{}'::jsonb, '[]'::jsonb)
                                order by y.version desc limit 1) v on true
           where f.module is not null and f.field = f.module) x;
  select coalesce(jsonb_agg(jsonb_build_object('field', f.field, 'rule', f.rule_field || '.' || f.rule_key,
           'on_since', (select max(r.created_at) from pipeline.reader_rules r where r.provider_id = p_provider and r.field = f.rule_field and r.rule_key = f.rule_key and r.state = 'active' and r.retired_at is null),
           'draft', (select jsonb_build_object('id', d.id, 'at', d.created_at, 'by', d.author, 'reviewer', d.reviewer, 'reviewed_at', d.reviewed_at, 'reviewed', d.review is not null)
                       from pipeline.reader_rule_drafts d where d.provider_id = p_provider and d.field = f.rule_field and d.rule_key = f.rule_key and d.state = 'draft' order by d.id desc limit 1)) order by f.sort), '[]'::jsonb) into v_rules
    from security.university_ondemand_fields_v1() f where f.rule_key is not null;
  -- 4 the saved versions that can be tested
  select coalesce(jsonb_agg(z.j order by z.version desc), '[]'::jsonb) into v_versions from (
    select y.version, jsonb_build_object('version', y.version, 'state', y.state, 'at', y.created_at, 'by', y.created_by, 'reason', y.reason,
             'fields', (select coalesce(jsonb_agg(f.field order by f.sort), '[]'::jsonb) from security.university_ondemand_fields_v1() f
                         where f.field = f.module and coalesce(security.workflow_requalify_block_v1(y.mapping, f.module), 'null'::jsonb) not in ('null'::jsonb, '{}'::jsonb, '[]'::jsonb))) j
      from pipeline.uni_adapter_mapping_versions y where y.provider_id = p_provider and y.state <> 'retired' and y.mapping ? 'patterns' order by y.version desc limit v_max) z;
  -- 7 the fields of Admit now: ready = what it reads with is on; null = the field needs no setting of its own
  select jsonb_agg(jsonb_build_object('field', f.field, 'ready', case
             when f.module is not null and f.module <> 'scholarships' then exists (select 1 from pipeline.mapping_module_state s where s.provider_id = p_provider and s.module = f.module and s.active_version is not null)
             when f.rule_key is not null then security.reader_rule_v1(p_provider, f.rule_field, f.rule_key, null) is not null end) order by f.sort)
    into v_admit from security.university_ondemand_fields_v1() f;
  -- 8 the newest whole-university call, whoever started it
  select jsonb_build_object('bundle', b.id, 'at', b.created_at) into v_last from pipeline.admit_now_bundles b where b.provider_id = p_provider order by b.created_at desc limit 1;
  return jsonb_build_object('provider_id', p_provider, 'name', v_name, 'year', security.d74_reporting_year_v1(), 'find', v_find, 'capture', v_capture, 'settings', v_settings, 'rules', v_rules,
                            'versions', v_versions, 'tests', v_tests, 'reviewers', to_jsonb(security.pipeline_list_v1('admit_now.pass_reviewers', '[]'::jsonb)), 'admit_fields', v_admit, 'last_admit', v_last);
end $function$;
comment on function security.university_ondemand_view_v1(uuid) is 'CF-247 s2399: what each on-demand step of one university stands at: site map, page roles, stored pages, settings versions with test and answer, rule drafts, Admit now fields. Reads only.';

create function security.university_ondemand_test_result_v1(p_provider uuid, p_jobs uuid[])
returns jsonb
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2399: what a test read: pages, values by field, and the pages on which it found nothing. Reads only
declare v_list integer := greatest(1, security.pipeline_num_v1('university_ondemand.pages_listed', 300)::integer); v_jobs jsonb; v_pages jsonb; v_fields jsonb; v_read integer; v_failed integer; v_nothing integer; v_total integer;
begin
  select coalesce(jsonb_agg(jsonb_build_object('job', s.job_id, 'state', coalesce(j.state, 'queued'), 'pages', s.items, 'done', j.items_done, 'at', s.submitted_at, 'why', coalesce(j.refused, j.stopped_reason),
                                               'version', (select (m->>'mapping_version')::integer from pipeline.reader_job_manifests f cross join lateral jsonb_array_elements(case when jsonb_typeof(f.mappings) = 'array' then f.mappings else '[]'::jsonb end) m
                                                            where f.job_id = s.job_id and m->>'provider_id' = p_provider::text and pg_input_is_valid(m->>'mapping_version', 'integer') limit 1)) order by s.submitted_at), '[]'::jsonb), coalesce(sum(s.items), 0)
    into v_jobs, v_total
    from pipeline.reader_submissions s left join pipeline.reader_jobs j on j.id = s.job_id where s.job_id = any (p_jobs) and s.route = 'fields_v1' and p_provider = any (s.provider_ids);
  with it as materialized (
    select i.evidence_id, i.status, r.output->'d74_proof'->'rows' rows
      from pipeline.reader_submissions s join pipeline.reader_job_items i on i.job_id = s.job_id
      left join pipeline.reader_job_results r on r.evidence_id = i.evidence_id and r.route = i.route and r.reader_version = i.result_reader_version
     where s.job_id = any (p_jobs) and s.route = 'fields_v1' and p_provider = any (s.provider_ids)
  ), val as materialized (  -- a value: the reader proved it on the page and it is not empty
    select it.evidence_id, w->>'field' field,
           case when jsonb_typeof(w->'rows') = 'array' then (select jsonb_agg(coalesce(k->'fact'->>'date', k->'fact'->>'period', k->'fact'->>'value')) from jsonb_array_elements(w->'rows') k)
                else jsonb_build_array(coalesce(w->>'amount', w->>'overall', w->>'value')) end vals,
           case when jsonb_typeof(w->'rows') = 'array' then w->'rows'->0->'fact'->>'quote' else w->>'quote' end quote, w->>'period' period, coalesce((w->>'portable')::boolean, false) proved
      from it cross join lateral jsonb_array_elements(case when jsonb_typeof(it.rows) = 'array' then it.rows else '[]'::jsonb end) w
     where case when jsonb_typeof(w->'rows') = 'array' then jsonb_array_length(w->'rows') > 0 else coalesce(w->>'amount', w->>'overall', w->>'value') is not null end
  ), page as (
    select it.evidence_id, it.status, e.source_url url, (select string_agg(distinct coalesce(nullif(c.display_title, ''), c.canonical_title), '; ') from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id
                                                          where g.evidence_id = it.evidence_id and g.provider_id = p_provider and g.status = 'bound') course,
           (select coalesce(jsonb_agg(jsonb_build_object('field', v.field, 'values', v.vals, 'period', v.period, 'proved', v.proved, 'quote', left(v.quote, 400)) order by v.field), '[]'::jsonb) from val v where v.evidence_id = it.evidence_id) found  -- fixed: the sentence is cut for the screen only
      from it join pipeline.evidence_artifacts e on e.id = it.evidence_id
  )
  select (select count(*) from it where it.status = 'ok'), (select count(*) from it where it.status <> 'ok'), (select count(*) from page p where p.status = 'ok' and p.found = '[]'::jsonb),
         (select coalesce(jsonb_object_agg(z.field, jsonb_build_object('pages', z.n, 'not_proved', z.u)), '{}'::jsonb) from (select v.field, count(distinct v.evidence_id) filter (where v.proved) n, count(distinct v.evidence_id) filter (where not v.proved) u from val v group by v.field) z),
         (select coalesce(jsonb_agg(jsonb_build_object('evidence_id', q.evidence_id, 'url', q.url, 'course', q.course, 'status', q.status, 'found', q.found) order by q.rn), '[]'::jsonb)
            from (select p.*, row_number() over (order by (p.found = '[]'::jsonb) desc, p.course nulls last, p.evidence_id) rn from page p) q where q.rn <= v_list)
    into v_read, v_failed, v_nothing, v_fields, v_pages;
  return jsonb_build_object('provider_id', p_provider, 'jobs', v_jobs, 'settled', jsonb_array_length(v_jobs) > 0 and not exists (select 1 from jsonb_array_elements(v_jobs) x where x->>'state' in ('queued', 'open', 'running')),
                            'pages', v_total, 'read', v_read, 'failed', v_failed, 'nothing_found', v_nothing, 'fields', v_fields, 'listed', jsonb_array_length(v_pages), 'lines', v_pages);
end $function$;
comment on function security.university_ondemand_test_result_v1(uuid, uuid[]) is 'CF-247 s2399: what a test of a saved settings version read on the stored course pages of a university: pages read, values by field, pages with nothing found. Reads only.';

create function public.admin_university_ondemand_v1(p_action text, p_args jsonb default '{}'::jsonb)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2399: the signed entry of the one-university panel. view and test_result read; test and admit go through the existing routes, with the roles those routes ask
declare
  v_rank integer := coalesce(security.current_role_rank(), 0); v_p uuid; v_ver integer; v_map jsonb; v_state text; v_ids uuid[]; v_r jsonb; v_jobs uuid[];
  v_uni text[]; v_named text[]; v_bad text[]; v_courses jsonb; v_reqs uuid[] := '{}'; v_bundle uuid;
begin
  if auth.uid() is null or v_rank < 4 then raise exception 'Signed Pipeline Operator or higher required' using errcode = '42501'; end if;  -- fixed: role rule, as Run now and Admit now
  if p_action is null or p_action not in ('view', 'test', 'test_result', 'admit') then raise exception 'INVALID_INPUT: action is view, test, test_result or admit' using errcode = '22023'; end if;
  if not coalesce(pg_input_is_valid(p_args->>'provider_id', 'uuid'), false) then raise exception 'INVALID_INPUT: name one university' using errcode = '22023'; end if;
  v_p := (p_args->>'provider_id')::uuid;
  if not exists (select 1 from catalogue.providers p where p.id = v_p and p.lifecycle_status = 'active') then raise exception 'INVALID_INPUT: not an active university' using errcode = '22023'; end if;
  if p_action = 'view' then
    return security.university_ondemand_view_v1(v_p) || jsonb_build_object('can', jsonb_build_object('test', v_rank >= 5, 'switch_on', v_rank >= 6, 'admit', true, 'find', v_rank >= 6));  -- fixed: the role rules of the routes called
  end if;
  if p_action = 'test_result' then
    if jsonb_typeof(p_args->'jobs') is distinct from 'array' or exists (select 1 from jsonb_array_elements_text(p_args->'jobs') x where not pg_input_is_valid(x, 'uuid')) then
      raise exception 'INVALID_INPUT: name the test' using errcode = '22023'; end if;
    return security.university_ondemand_test_result_v1(v_p, array(select x::uuid from jsonb_array_elements_text(p_args->'jobs') x));
  end if;
  if p_action = 'test' then
    if v_rank < 5 then raise exception 'PIM Admin role required to test settings' using errcode = '42501'; end if;  -- fixed: the role public.svc_ondemand_submit_v1 asks
    if not coalesce(pg_input_is_valid(p_args->>'version', 'integer'), false) then raise exception 'INVALID_INPUT: name the saved version' using errcode = '22023'; end if;
    v_ver := (p_args->>'version')::integer;
    select y.mapping, y.state into v_map, v_state from pipeline.uni_adapter_mapping_versions y where y.provider_id = v_p and y.version = v_ver;
    if v_map is null or v_state = 'retired' then raise exception 'INVALID_INPUT: this university has no such saved version in use' using errcode = '22023'; end if;
    select array_agg(distinct g.evidence_id) into v_ids from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id and c.lifecycle_status = 'active'
      join pipeline.evidence_artifacts e on e.id = g.evidence_id and e.storage_path is not null where g.provider_id = v_p and g.status = 'bound';
    if v_ids is null then return jsonb_build_object('jobs', '[]'::jsonb, 'pages', 0, 'why', 'NO_STORED_COURSE_PAGE'); end if;
    perform set_config('ondemand.skip_filled', 'off', true);  -- a test reads every page, filled or not (the route's own switch for a prove caller, this transaction only)
    v_r := public.svc_ondemand_submit_v1(p_provider => v_p, p_route => 'fields_v1', p_evidence => v_ids, p_mapping => jsonb_build_object('by_provider', jsonb_build_object(v_p::text, v_map)),
                                         p_reason => 'Test of saved version ' || v_ver || ' on every stored course page, from the Admin (UI-University-OnDemand)');
    v_jobs := array(select x::uuid from jsonb_array_elements_text(coalesce(v_r->'jobs', '[]'::jsonb) || coalesce(v_r->'already_queued_jobs', '[]'::jsonb)) x);
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('on_demand', 'university_test', v_p::text, jsonb_build_object('version', v_ver, 'state', v_state, 'pages', cardinality(v_ids), 'jobs', to_jsonb(v_jobs), 'read', v_r->'read', 'reused', v_r->'reused'), auth.uid());
    return jsonb_build_object('jobs', to_jsonb(v_jobs), 'pages', cardinality(v_ids), 'version', v_ver, 'read', v_r->'read', 'reused', v_r->'reused');
  end if;
  -- admit
  if jsonb_typeof(p_args->'fields') is distinct from 'array' or jsonb_array_length(p_args->'fields') = 0 then raise exception 'INVALID_INPUT: tick at least one field' using errcode = '22023'; end if;
  select array_agg(x) into v_bad from jsonb_array_elements_text(p_args->'fields') x where not exists (select 1 from security.university_ondemand_fields_v1() f where f.field = x);
  if v_bad is not null then raise exception 'INVALID_INPUT: Admit now does not take %', array_to_string(v_bad, ', ') using errcode = '22023'; end if;
  v_uni := array(select f.field from security.university_ondemand_fields_v1() f where f.scope = 'universities' and p_args->'fields' ? f.field order by f.sort);
  v_named := array(select f.field from security.university_ondemand_fields_v1() f where f.scope = 'courses' and p_args->'fields' ? f.field order by f.sort);
  select coalesce(jsonb_agg(c.id order by c.id), '[]'::jsonb) into v_courses from catalogue.courses c where c.provider_id = v_p and c.lifecycle_status = 'active';
  if cardinality(v_named) > 0 and jsonb_array_length(v_courses) = 0 then raise exception 'INVALID_INPUT: this university has no active course' using errcode = '22023'; end if;
  if cardinality(v_uni) > 0 then
    v_r := public.admin_basic_admit_now_v1(jsonb_build_object('universities', jsonb_build_array(v_p), 'fields', to_jsonb(v_uni))); v_reqs := v_reqs || (v_r->>'request_id')::uuid;
  end if;
  if cardinality(v_named) > 0 then
    v_r := public.admin_basic_admit_now_v1(jsonb_build_object('courses', v_courses, 'fields', to_jsonb(v_named))); v_reqs := v_reqs || (v_r->>'request_id')::uuid;
  end if;
  insert into pipeline.admit_now_bundles (provider_id, lane, request_ids, fields, skipped) values (v_p, 'admin_screen', v_reqs, v_uni || v_named, '[]'::jsonb) returning id into v_bundle;
  return jsonb_build_object('bundle', v_bundle, 'requests', to_jsonb(v_reqs), 'fields', to_jsonb(v_uni || v_named));
end $function$;
comment on function public.admin_university_ondemand_v1(text, jsonb) is 'CF-247 s2399: the signed entry of the one-university panel (Reader workbench > Universities): view, test of a saved version, its result, and Admit now for the whole university through the existing routes. Passes and switches on nothing.';

revoke all on function security.university_ondemand_fields_v1(), security.university_ondemand_view_v1(uuid), security.university_ondemand_test_result_v1(uuid, uuid[]), public.admin_university_ondemand_v1(text, jsonb) from public, anon, authenticated;
grant execute on function public.admin_university_ondemand_v1(text, jsonb) to authenticated, service_role;

do $post$
begin
  if has_function_privilege('anon', 'public.admin_university_ondemand_v1(text,jsonb)', 'execute') or has_function_privilege('authenticated', 'security.university_ondemand_view_v1(uuid)', 'execute') then raise exception 's2399: wrong rights'; end if;
  if (select count(*)::text from cron.job where active) <> current_setting('s2399.cron') then raise exception 's2399: the number of active jobs changed'; end if;
end $post$;
