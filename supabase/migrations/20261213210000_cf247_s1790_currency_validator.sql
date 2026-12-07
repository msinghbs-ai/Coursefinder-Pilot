-- CF-247 s1790 (S1-Build, 7 Dec 2026; S1 currency validator plan section 3, COORD-20261207-374, D82): the currency validator and counsellor notes.
--   One generic check per active course open to international students (or one university), run inside the workflow controller:
--   - LINK_MISSING: no active official course link (official_course, official).
--   - LINK_OLD_YEAR: the shown link (primary first, then the latest) names an earlier year (reporting year less currency.link_year_lookback, up
--     to the year before it) and no reporting-or-later year.
--   - LINK_BROKEN: the last check of the shown link (its bound course page) answered 404 or 410.
--   - LINK_NOT_INTERNATIONAL: the university's active mapping declares an international view the address lacks (page_view query or intl_url
--     suffix), the view needs a choice on the page (cookie, click, local storage), the stored page of the link was read as the local view
--     (fields_v1 international_view false), or the stored page text lacks the mapping's marker. Only stored evidence is read; page text is
--     compared, never followed. A link with no stored copy opens no note: its capture is enqueued for the fetcher (planned fetch), never
--     fetched in the database.
--   - FEE_PREVIOUS_YEAR, FEE_MISSING: the latest active international provider_current_tuition fee is for an earlier year, or there is none.
--   - INTAKE_PREVIOUS_YEAR, INTAKE_MISSING: the latest dated active intake starts before the reporting year, or there is no dated intake.
--   - ENGINE_NOT_UPDATING (university): an active module and no admission in currency.max_days_since_admission days.
--   Each failed check holds one open note (pipeline.currency_notes) with its evidence and counsellor wording; a note closes by itself when a
--   later run passes. Each note names its engine step: relink (link codes; queued for the relink lane), capture_view (the link and its declared
--   international view are planned for the fetcher), read_fees, read_intakes and run (a university workflow run is started on demand when none
--   is open, none started in currency.provider_rerun_hours and the country is under workflow.max_open_runs_per_country; at most
--   currency.dispatch_providers_per_run a run), or adapter when the university has no active module (waiting for an adapter).
--   Started by the existing workflow-dispatch tick (no new cron lane, D82): once every currency.full_run_hours over every course, and for each
--   university whose admission batch completed since its last validation.
--   Reads: public.admin_currency_summary_v1(country, provider, code, page) (contract C16 for the new Admin's Maintenance & freshness: per
--   university and code, a day earlier, queued engine steps; with a university, its courses with notes and evidence, paged; signed Curator or
--   higher) and public.portal_course_notes_v1(course_ids) (counsellor wording only; Portal Viewer and above). Website v2 and Zoho v2 are
--   untouched (G3).
-- Replaces: security.workflow_dispatch_tick_v1 (3760d890…), one exact insertion: the currency tick after the run loop, inside the tick budget.
-- Retires: nothing.
-- Three new tables (RLS on, closed to the app), ten settings, one catalogue row, seven new functions and one replaced. No cron job, edge function or consumer API
-- change. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.workflow_dispatch_tick_v1()'::regprocedure)) not like '3760d890%' then raise exception 's1790 pre-check: dispatch tick'; end if;
  if md5(pg_get_functiondef('security.university_run_plan_links_v1(uuid)'::regprocedure)) not like 'cb992dad%' then raise exception 's1790 pre-check: plan links'; end if;
  if md5(pg_get_functiondef('security.university_run_start_v1(uuid,text)'::regprocedure)) not like 'ff2024cc%' then raise exception 's1790 pre-check: run start'; end if;
end $pre$;

-- 1. The note codes: scope, field, engine step and counsellor wording are data, not code
create table pipeline.currency_note_codes (
  code text primary key,
  scope text not null check (scope in ('course', 'provider')),
  field text not null,
  engine_step text not null check (engine_step in ('relink', 'capture_view', 'read_fees', 'read_intakes', 'run')),
  label text not null,
  message_template text not null,
  sort integer not null
);
comment on table pipeline.currency_note_codes is 'CF-247 s1790: the currency validator''s note codes: scope (course or university), field, the engine step a note is sent to, the label and the counsellor wording ({year}, {reporting_year}, {max_days}).';
insert into pipeline.currency_note_codes (code, scope, field, engine_step, label, message_template, sort) values
  ('LINK_MISSING', 'course', 'link', 'relink', 'Link missing', 'We don''t have the official course page yet. Check the university website.', 10),
  ('LINK_OLD_YEAR', 'course', 'link', 'relink', 'Old-year link', 'The course link opens the {year} page. Check the {reporting_year} page on the university website.', 20),
  ('LINK_NOT_INTERNATIONAL', 'course', 'link', 'capture_view', 'Not the international view', 'The course page may open for local students. Choose "International" on the page.', 30),
  ('LINK_BROKEN', 'course', 'link', 'relink', 'Link broken', 'The course page has moved. Search the university website.', 40),
  ('FEE_PREVIOUS_YEAR', 'course', 'fee', 'read_fees', 'Fee from an earlier year', 'This fee is for {year}. The {reporting_year} fee isn''t confirmed yet.', 50),
  ('FEE_MISSING', 'course', 'fee', 'read_fees', 'Fee missing', 'The international fee isn''t available yet.', 60),
  ('INTAKE_PREVIOUS_YEAR', 'course', 'intake', 'read_intakes', 'Start dates from an earlier year', 'These start dates are for {year}. {reporting_year} dates aren''t confirmed yet.', 70),
  ('INTAKE_MISSING', 'course', 'intake', 'read_intakes', 'Start dates missing', 'Start dates aren''t confirmed yet.', 80),
  ('ENGINE_NOT_UPDATING', 'provider', 'engine', 'run', 'Engine not updating', 'No new data has been admitted for this university in the last {max_days} days.', 90);

-- 2. The runs and the notes
create table pipeline.currency_runs (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid references catalogue.providers(id) on delete set null,
  trigger text not null,
  reporting_year integer not null,
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  seconds numeric,
  result jsonb not null default '{}'::jsonb,
  dispatched jsonb not null default '{}'::jsonb
);
comment on table pipeline.currency_runs is 'CF-247 s1790: one row per currency validator run (every course, or one university): trigger (daily, after_admission, on_demand), reporting year, counts opened, closed and open by code, and the engine steps dispatched.';
create index currency_runs_provider_started_idx on pipeline.currency_runs (provider_id, started_at desc);

create table pipeline.currency_notes (
  id uuid primary key default gen_random_uuid(),
  course_id uuid references catalogue.courses(id) on delete cascade,
  provider_id uuid not null references catalogue.providers(id) on delete cascade,
  subject_id uuid generated always as (coalesce(course_id, provider_id)) stored,
  code text not null references pipeline.currency_note_codes(code),
  field text not null,
  detail jsonb not null default '{}'::jsonb,
  message text not null,
  engine_step text not null check (engine_step in ('relink', 'capture_view', 'read_fees', 'read_intakes', 'run', 'adapter')),
  step_state text not null check (step_state in ('queued', 'capture_planned', 'in_run', 'run_started', 'waiting_adapter')),
  step_ref jsonb,
  opened_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  closed_at timestamptz,
  close_reason text check (close_reason in ('passed', 'out_of_scope')),
  opened_run uuid references pipeline.currency_runs(id),
  last_run uuid references pipeline.currency_runs(id)
);
comment on table pipeline.currency_notes is 'CF-247 s1790: counsellor notes from the currency validator: one open note per course (or university) and code, with its evidence (detail), plain wording, and the engine step it was sent to and that step''s state. A note closes by itself when a later run passes.';
create unique index currency_notes_open_uq on pipeline.currency_notes (subject_id, code) where closed_at is null;
create index currency_notes_open_course_idx on pipeline.currency_notes (course_id) where closed_at is null;
create index currency_notes_open_provider_idx on pipeline.currency_notes (provider_id, code) where closed_at is null;
create index currency_notes_provider_closed_idx on pipeline.currency_notes (provider_id, closed_at) where closed_at is not null;
create index currency_notes_provider_opened_idx on pipeline.currency_notes (provider_id, opened_at);

alter table pipeline.currency_note_codes enable row level security;
alter table pipeline.currency_runs enable row level security;
alter table pipeline.currency_notes enable row level security;
revoke all on table pipeline.currency_note_codes, pipeline.currency_runs, pipeline.currency_notes from anon, authenticated;

-- 3. Settings (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
('pipeline', 'currency.on', 'Currency validator: run in the controller',
  'On: the workflow controller runs the currency validator once a day over every course and after each admission batch for that university. Off: only a run by hand.',
  'number', '1', 0, 1, 'switch', 1900, 'Currency validator', 'security.currency_tick_v1 (workflow-dispatch)', 's1790 COORD-20261207-374'),
('pipeline', 'currency.dispatch_on', 'Currency validator: send notes to their engine step',
  'On: open notes plan the link capture for the fetcher and start a university workflow run when allowed. Off: notes are only recorded.',
  'number', '1', 0, 1, 'switch', 1901, 'Currency validator', 'security.currency_dispatch_v1', 's1790 COORD-20261207-374'),
('pipeline', 'currency.full_run_hours', 'Currency validator: full run every',
  'The validator checks every active international course when its last full run is older than this.',
  'number', '24', 1, 168, 'hours', 1902, 'Currency validator', 'security.currency_tick_v1 (workflow-dispatch)', 's1790 COORD-20261207-374'),
('pipeline', 'currency.after_batch_providers_per_tick', 'Currency validator: universities checked after admission, each tick',
  'The most universities checked again in one controller tick because an admission batch completed since their last check.',
  'number', '5', 1, 50, 'universities', 1903, 'Currency validator', 'security.currency_tick_v1 (workflow-dispatch)', 's1790 COORD-20261207-374'),
('pipeline', 'currency.max_days_since_admission', 'Currency validator: engine not updating after',
  'A university with an active module and no admission (fee row or admitted D74 batch) for this many days gets the note "Engine not updating".',
  'number', '14', 1, 120, 'days', 1904, 'Currency validator', 'security.currency_validate_v1', 's1790 COORD-20261207-374'),
('pipeline', 'currency.link_year_lookback', 'Currency validator: earlier years counted in a link',
  'A course link naming a year from the reporting year less this many years, up to the year before the reporting year, and no current year, is an old-year link.',
  'number', '12', 1, 30, 'years', 1905, 'Currency validator', 'security.currency_validate_v1', 's1790 COORD-20261207-374'),
('pipeline', 'currency.dispatch_providers_per_run', 'Currency validator: universities sent to the engine per run',
  'The most universities whose link capture is planned, and the most university workflow runs started, by one validator run.',
  'number', '5', 0, 60, 'universities', 1906, 'Currency validator', 'security.currency_dispatch_v1', 's1790 COORD-20261207-374'),
('pipeline', 'currency.provider_rerun_hours', 'Currency validator: no new run for a university within',
  'The validator starts no workflow run for a university that started one within this many hours; its notes stay queued.',
  'number', '72', 1, 720, 'hours', 1907, 'Currency validator', 'security.currency_dispatch_v1', 's1790 COORD-20261207-374'),
('pipeline', 'currency.portal_max_courses', 'Counsellor notes: most courses a Portal request',
  'The most courses one Portal request may ask notes for (a page of results).',
  'number', '200', 1, 1000, 'courses', 1908, 'Currency validator', 'public.portal_course_notes_v1 (Portal)', 's1790 COORD-20261207-374'),
('pipeline', 'currency.admin_page_max', 'Freshness: most notes listed a page',
  'The most courses the new Admin''s Maintenance & freshness list returns in one page.',
  'number', '200', 10, 1000, 'courses', 1909, 'Currency validator', 'public.admin_currency_summary_v1 (new Admin › Maintenance & freshness)', 's1790 COORD-20261207-374')
on conflict do nothing;

-- 4. Catalogue (G1): runs inside workflow-dispatch; no cron job of its own (D82)
insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('currency-validator', 'Platform upkeep', 26, 'Currency validator',
        'Runs inside workflow-dispatch: once a day over every active international course and after each admission batch for that university. Opens and closes counsellor notes (link, international view, fee year, intake year, engine updating) and sends each to its engine step.',
        6, false, null)
on conflict do nothing;

-- 5. The year in a link
create or replace function security.currency_link_old_year_v1(p_url text, p_year integer, p_lookback integer)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
-- s1790: the latest earlier year a course address names (from p_year - p_lookback to p_year - 1), or null when it names p_year or later, or none
select case when bool_or(m[1]::int >= p_year) then null
            else max(m[1]::int) filter (where m[1]::int between p_year - p_lookback and p_year - 1) end
  from regexp_matches(coalesce(regexp_replace(p_url, '#.*$', ''), ''), '(?:^|[^0-9])((?:19|20)[0-9]{2})(?=[^0-9]|$)', 'g') m
$function$;
comment on function security.currency_link_old_year_v1(text, integer, integer) is
  'CF-247 s1790: the latest earlier year a course address names within the lookback, or null when it names the reporting year or later, or no year.';

-- 6. The validator
create or replace function security.currency_validate_v1(p_provider uuid default null, p_trigger text default 'on_demand')
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1790: the currency checks for every active course open to international students (or one university); opens, updates and closes notes,
-- then sends open notes to their engine step. Reads stored evidence only; nothing is fetched here.
declare
  t0 timestamptz := clock_timestamp();
  v_rep int := security.d74_reporting_year_v1();
  v_lb int := ceil(security.pipeline_num_v1('currency.link_year_lookback', 12))::int;
  v_days numeric := security.pipeline_num_v1('currency.max_days_since_admission', 14);
  v_run uuid; v_res jsonb; v_disp jsonb := '{}'::jsonb;
begin
  if coalesce(auth.role(), '') in ('anon', 'authenticated') then raise exception 'service_role required' using errcode = '42501'; end if;
  if p_trigger not in ('daily', 'after_admission', 'on_demand', 'rehearsal') then raise exception 'INVALID_INPUT: trigger' using errcode = '22023'; end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247 currency validate')) then return jsonb_build_object('ok', true, 'skipped', 'another run is running'); end if;
  insert into pipeline.currency_runs (provider_id, trigger, reporting_year) values (p_provider, p_trigger, v_rep) returning id into v_run;

  with pop as (
    select c.id course_id, c.provider_id
      from catalogue.courses c join catalogue.providers p on p.id = c.provider_id
     where p.lifecycle_status = 'active' and c.lifecycle_status = 'active' and c.open_to_international
       and (p_provider is null or c.provider_id = p_provider)
  ), eng as (
    select m.provider_id, jsonb_agg(distinct m.module) mods
      from pipeline.mapping_module_state m join catalogue.providers p on p.id = m.provider_id
     where m.active_version is not null and p.lifecycle_status = 'active' and (p_provider is null or m.provider_id = p_provider)
     group by m.provider_id
  ), lk as (
    select distinct on (l.course_id) l.course_id, pop.provider_id, regexp_replace(l.url, '#.*$', '') url, l.evidence_id
      from catalogue.course_links l join pop on pop.course_id = l.course_id
     where l.status = 'active' and l.link_type in ('official_course', 'official')
     order by l.course_id, l.is_primary desc nulls last, l.updated_at desc nulls last
  ), mp as (
    select a.provider_id, v.mapping->'page_view' pv
      from pipeline.uni_adapters a join pipeline.uni_adapter_mapping_versions v on v.provider_id = a.provider_id and v.version = a.mapping_version
     where (p_provider is null or a.provider_id = p_provider)
  ), ev as (
    select lk.course_id, lk.provider_id, lk.url, mp.pv,
           coalesce(lk.evidence_id,
             (select g.evidence_id from pipeline.coverage_course_pages g
               where g.course_id = lk.course_id and g.status = 'bound' and g.evidence_id is not null
                 and security.course_relink_url_norm_v1(g.url) = security.course_relink_url_norm_v1(lk.url)),
             (select ea.id from pipeline.evidence_artifacts ea
               where lower(ea.source_url) = lower(lk.url) and ea.source_url = lk.url and ea.storage_path is not null
               order by ea.captured_at desc nulls last, ea.id limit 1)) eid
      from lk left join mp on mp.provider_id = lk.provider_id
  ), iv as (
    select ev.course_id, ev.provider_id, ev.url, ev.eid, ev.pv->>'type' pv_type,
           case
             when ev.pv->>'type' in ('cookie', 'click', 'local_storage') then 'view_needs_choice'
             when ev.pv->>'type' = 'query' and nullif(btrim(ltrim(ev.pv->>'query', '?')), '') is not null
                  and position(lower(btrim(ltrim(ev.pv->>'query', '?'))) in lower(ev.url)) = 0 then 'address_lacks_view'
             when ev.pv->>'type' = 'intl_url' and nullif(btrim(ev.pv->>'suffix'), '') is not null
                  and position(lower(btrim(ev.pv->>'suffix')) in lower(ev.url)) = 0 then 'address_lacks_view'
             when ev.eid is not null and (select (r.output->>'international_view')::boolean from pipeline.reader_job_results r
                                           where r.evidence_id = ev.eid and r.route = 'fields_v1' and r.output ? 'international_view'
                                           order by r.recorded_at desc nulls last limit 1) is false then 'stored_page_local_view'
             when ev.eid is not null and nullif(btrim(ev.pv->>'marker'), '') is not null
                  and (select position(lower(btrim(ev.pv->>'marker')) in lower(r.output->>'text')) = 0 from pipeline.reader_job_results r
                        where r.evidence_id = ev.eid and r.route = 'page_text_v1' and r.output ? 'text'
                        order by r.recorded_at desc nulls last limit 1) then 'marker_missing'
           end reason
      from ev
  ), unc as (
    select ev.provider_id, count(*) n from ev where ev.eid is null group by ev.provider_id
  ), fee as (
    select f.course_id, max(f.fee_year) y from catalogue.course_fees f join pop on pop.course_id = f.course_id
     where f.fee_type = 'provider_current_tuition' and f.audience = 'international' and f.status = 'active' group by f.course_id
  ), itk as (
    select i.course_id, max(extract(year from i.start_date))::int y from catalogue.course_intakes i join pop on pop.course_id = i.course_id
     where i.status = 'active' and i.start_date is not null group by i.course_id
  ), adm as (
    select e.provider_id, e.mods,
           greatest((select max(f.created_at) from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id
                      where c.provider_id = e.provider_id and f.fee_type = 'provider_current_tuition'),
                    (select max(b.completed_at) from pipeline.d74_field_batches b
                      where b.provider_id = e.provider_id
                        and exists (select 1 from pipeline.d74_row_dispositions d where d.batch_id = b.id and d.receipt_id is not null))) last_at
      from eng e
  ), chk as (
    select pop.course_id, pop.provider_id, 'LINK_MISSING' code, '{}'::jsonb detail
      from pop where not exists (select 1 from lk where lk.course_id = pop.course_id)
    union all
    select lk.course_id, lk.provider_id, 'LINK_OLD_YEAR', jsonb_build_object('url', lk.url, 'year', y.old)
      from lk cross join lateral (select security.currency_link_old_year_v1(lk.url, v_rep, v_lb) old) y where y.old is not null
    union all
    select lk.course_id, lk.provider_id, 'LINK_BROKEN', jsonb_build_object('url', lk.url, 'http_status', b.http_status, 'checked_at', b.read_at)
      from lk join lateral (select g.http_status, g.read_at from pipeline.coverage_course_pages g
                             where g.course_id = lk.course_id and g.status = 'bound' and g.http_status in (404, 410) -- fixed: HTTP not found and gone
                               and security.course_relink_url_norm_v1(g.url) = security.course_relink_url_norm_v1(lk.url) limit 1) b on true
    union all
    select iv.course_id, iv.provider_id, 'LINK_NOT_INTERNATIONAL', jsonb_build_object('url', iv.url, 'reason', iv.reason, 'evidence_id', iv.eid, 'page_view', iv.pv_type)
      from iv where iv.reason is not null
    union all
    select pop.course_id, pop.provider_id, case when fee.y is null then 'FEE_MISSING' else 'FEE_PREVIOUS_YEAR' end,
           case when fee.y is null then '{}'::jsonb else jsonb_build_object('year', fee.y) end
      from pop left join fee on fee.course_id = pop.course_id where fee.y is null or fee.y < v_rep
    union all
    select pop.course_id, pop.provider_id, case when itk.y is null then 'INTAKE_MISSING' else 'INTAKE_PREVIOUS_YEAR' end,
           case when itk.y is null then '{}'::jsonb else jsonb_build_object('year', itk.y) end
      from pop left join itk on itk.course_id = pop.course_id where itk.y is null or itk.y < v_rep
    union all
    select null::uuid, adm.provider_id, 'ENGINE_NOT_UPDATING',
           jsonb_build_object('last_admission_at', adm.last_at, 'modules', adm.mods,
                              'days', case when adm.last_at is not null then floor(extract(epoch from now() - adm.last_at) / 86400)::int end) -- fixed: seconds a day
      from adm where adm.last_at is null or adm.last_at < now() - make_interval(secs => v_days * 86400) -- fixed: seconds a day
  ), cur as (
    select chk.course_id, chk.provider_id, coalesce(chk.course_id, chk.provider_id) subject_id, chk.code, k.field, chk.detail,
           replace(replace(replace(k.message_template, '{year}', coalesce(chk.detail->>'year', '')), '{reporting_year}', v_rep::text),
                   '{max_days}', ceil(v_days)::text) message,
           case when k.engine_step in ('capture_view', 'read_fees', 'read_intakes')
                     and not exists (select 1 from eng where eng.provider_id = chk.provider_id) then 'adapter' else k.engine_step end engine_step
      from chk join pipeline.currency_note_codes k on k.code = chk.code
  ), upd as (
    update pipeline.currency_notes n
       set detail = c.detail, message = c.message, engine_step = c.engine_step,
           step_state = case when n.engine_step is distinct from c.engine_step then case when c.engine_step = 'adapter' then 'waiting_adapter' else 'queued' end else n.step_state end,
           step_ref = case when n.engine_step is distinct from c.engine_step then null else n.step_ref end,
           updated_at = now(), last_run = v_run
      from cur c
     where n.closed_at is null and n.subject_id = c.subject_id and n.code = c.code
       and (n.detail is distinct from c.detail or n.message is distinct from c.message or n.engine_step is distinct from c.engine_step)
    returning n.code
  ), ins as (
    insert into pipeline.currency_notes (course_id, provider_id, code, field, detail, message, engine_step, step_state, opened_run, last_run)
    select c.course_id, c.provider_id, c.code, c.field, c.detail, c.message, c.engine_step,
           case when c.engine_step = 'adapter' then 'waiting_adapter' else 'queued' end, v_run, v_run
      from cur c
     where not exists (select 1 from pipeline.currency_notes n where n.closed_at is null and n.subject_id = c.subject_id and n.code = c.code)
    returning code
  ), cls as (
    update pipeline.currency_notes n
       set closed_at = now(), updated_at = now(), last_run = v_run,
           close_reason = case when n.course_id is null or exists (select 1 from pop where pop.course_id = n.course_id) then 'passed' else 'out_of_scope' end
     where n.closed_at is null and (p_provider is null or n.provider_id = p_provider)
       and not exists (select 1 from cur c where c.subject_id = n.subject_id and c.code = n.code)
    returning n.code
  )
  select jsonb_build_object(
           'courses', (select count(*) from pop),
           'open', coalesce((select jsonb_object_agg(x.code, x.n) from (select cur.code, count(*) n from cur group by cur.code) x), '{}'::jsonb),
           'opened', coalesce((select jsonb_object_agg(x.code, x.n) from (select ins.code, count(*) n from ins group by ins.code) x), '{}'::jsonb),
           'closed', coalesce((select jsonb_object_agg(x.code, x.n) from (select cls.code, count(*) n from cls group by cls.code) x), '{}'::jsonb),
           'updated', (select count(*) from upd),
           'not_international_reasons', coalesce((select jsonb_object_agg(x.reason, x.n) from (select iv.reason, count(*) n from iv where iv.reason is not null group by iv.reason) x), '{}'::jsonb),
           'view_unchecked', coalesce((select sum(unc.n) from unc), 0),
           'unchecked_providers', coalesce((select jsonb_agg(unc.provider_id order by unc.n desc) from unc), '[]'::jsonb))
    into v_res;

  if security.pipeline_num_v1('currency.dispatch_on', 1) >= 1 and p_trigger <> 'rehearsal' then
    v_disp := security.currency_dispatch_v1(p_provider, array(select jsonb_array_elements_text(v_res->'unchecked_providers'))::uuid[]);
  end if;
  update pipeline.currency_runs set finished_at = clock_timestamp(), seconds = round(extract(epoch from clock_timestamp() - t0)::numeric, 1),
         result = v_res, dispatched = v_disp where id = v_run;
  return jsonb_build_object('ok', true, 'run', v_run, 'provider', p_provider, 'reporting_year', v_rep,
                            'seconds', round(extract(epoch from clock_timestamp() - t0)::numeric, 1)) || v_res || jsonb_build_object('dispatched', v_disp);
end $function$;
comment on function security.currency_validate_v1(uuid, text) is
  'CF-247 s1790: the currency validator: checks every active international course (or one university), opens, updates and closes notes, and sends open notes to their engine step. Service only.';

-- 7. Sending notes to their engine step (enqueue only; nothing is fetched here)
create or replace function security.currency_dispatch_v1(p_provider uuid default null, p_unchecked uuid[] default '{}')
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1790: capture_view notes and links with no stored copy are planned for the fetcher (university_run_plan_links_v1: exact address and the
-- declared international view); capture, fee, intake and engine notes of a university with an active module start a university workflow
-- run on demand when none is open, none started recently and the country is under its open-run limit. Relink notes stay queued for the
-- relink lane; adapter notes wait for an adapter.
declare
  v_cap int := ceil(security.pipeline_num_v1('currency.dispatch_providers_per_run', 5))::int;
  v_rerun numeric := security.pipeline_num_v1('currency.provider_rerun_hours', 72);
  v_ccap int := ceil(security.pipeline_num_v1('workflow.max_open_runs_per_country', 3))::int;
  v_tpl text := 'university.standard'; -- fixed: the active university template, as workflow-start uses
  r record; a jsonb; v_open uuid; v_runid uuid; v_n int;
  v_planned jsonb := '[]'::jsonb; v_started jsonb := '[]'::jsonb; v_in_run int := 0; v_recent int := 0; v_country_full int := 0; v_refused jsonb := '[]'::jsonb;
begin
  if coalesce(auth.role(), '') in ('anon', 'authenticated') then raise exception 'service_role required' using errcode = '42501'; end if;
  -- a run the notes were sent to has ended and the note is still open: the step is due again
  update pipeline.currency_notes n set step_state = 'queued', step_ref = coalesce(n.step_ref, '{}'::jsonb) || jsonb_build_object('previous_run_state', u.state), updated_at = now()
    from pipeline.university_runs u
   where n.closed_at is null and n.step_state in ('in_run', 'run_started') and u.id = (n.step_ref->>'run')::uuid
     and u.state in ('done', 'failed', 'refused') and (p_provider is null or n.provider_id = p_provider);

  -- capture: plan each link and its declared international view for the fetcher
  for r in select x.provider_id from (
             select n.provider_id, count(*) k from pipeline.currency_notes n
              where n.closed_at is null and n.engine_step = 'capture_view' and n.step_state = 'queued' and (p_provider is null or n.provider_id = p_provider)
              group by n.provider_id
             union all
             select u.pid, 0 from unnest(coalesce(p_unchecked, '{}')) u(pid)
           ) x group by x.provider_id order by max(x.k) desc, x.provider_id limit v_cap loop
    a := security.university_run_plan_links_v1(r.provider_id);
    update pipeline.currency_notes n set step_state = 'capture_planned', step_ref = jsonb_build_object('plan', a, 'at', now()), updated_at = now()
     where n.closed_at is null and n.provider_id = r.provider_id and n.engine_step = 'capture_view' and n.step_state = 'queued';
    v_planned := v_planned || jsonb_build_object('provider', r.provider_id, 'plan', a);
  end loop;

  -- capture, fees, intakes and engine: a university workflow run on demand
  for r in select n.provider_id, pr.country_id, count(*) k
             from pipeline.currency_notes n join catalogue.providers pr on pr.id = n.provider_id
            where n.closed_at is null and n.engine_step in ('capture_view', 'read_fees', 'read_intakes', 'run') and n.step_state in ('queued', 'capture_planned')
              and (p_provider is null or n.provider_id = p_provider)
              and exists (select 1 from pipeline.mapping_module_state m where m.provider_id = n.provider_id and m.active_version is not null)
            group by n.provider_id, pr.country_id order by count(*) desc, n.provider_id loop
    select u.id into v_open from pipeline.university_runs u
     where u.provider_id = r.provider_id and not u.sandbox and u.state not in ('done', 'failed', 'refused') order by u.started_at desc limit 1;
    if v_open is not null then
      update pipeline.currency_notes n set step_state = 'in_run', step_ref = jsonb_build_object('run', v_open, 'at', now()), updated_at = now()
       where n.closed_at is null and n.provider_id = r.provider_id and n.engine_step in ('capture_view', 'read_fees', 'read_intakes', 'run') and n.step_state in ('queued', 'capture_planned');
      v_in_run := v_in_run + 1;
      continue;
    end if;
    if exists (select 1 from pipeline.university_runs u where u.provider_id = r.provider_id and not u.sandbox
                and u.started_at > now() - make_interval(secs => v_rerun * 3600)) then -- fixed: seconds an hour
      v_recent := v_recent + 1;
      continue;
    end if;
    continue when jsonb_array_length(v_started) >= v_cap;
    select count(*) into v_n from pipeline.university_runs u join catalogue.providers x on x.id = u.provider_id
     where not u.sandbox and x.country_id is not distinct from r.country_id and u.state not in ('done', 'failed', 'refused');
    if v_n >= v_ccap then v_country_full := v_country_full + 1; continue; end if;
    begin
      a := security.university_run_start_v1(r.provider_id, 'currency validator: open notes on this university (s1790)');
      v_runid := coalesce((a->>'run_id')::uuid, (a->>'run')::uuid, (a->>'id')::uuid);
      if v_runid is not null then
        perform security.workflow_attach_v1(v_runid, v_tpl, 'currency validator (s1790)');
        update pipeline.currency_notes n set step_state = 'run_started', step_ref = jsonb_build_object('run', v_runid, 'at', now()), updated_at = now()
         where n.closed_at is null and n.provider_id = r.provider_id and n.engine_step in ('capture_view', 'read_fees', 'read_intakes', 'run') and n.step_state in ('queued', 'capture_planned');
      end if;
      v_started := v_started || jsonb_build_object('provider', r.provider_id, 'run', v_runid);
    exception when others then
      update pipeline.currency_notes n set step_ref = coalesce(n.step_ref, '{}'::jsonb) || jsonb_build_object('refused', left(sqlerrm, 200), 'refused_at', now()), updated_at = now()
       where n.closed_at is null and n.provider_id = r.provider_id and n.engine_step in ('capture_view', 'read_fees', 'read_intakes', 'run') and n.step_state in ('queued', 'capture_planned');
      v_refused := v_refused || jsonb_build_object('provider', r.provider_id, 'refused', left(sqlerrm, 200));
    end;
  end loop;

  return jsonb_build_object('captures_planned', v_planned, 'runs_started', v_started, 'already_in_run', v_in_run,
                            'waiting_recent_run', v_recent, 'waiting_country_limit', v_country_full, 'refused', v_refused);
end $function$;
comment on function security.currency_dispatch_v1(uuid, uuid[]) is
  'CF-247 s1790: sends open currency notes to their engine step: plans link captures for the fetcher and starts university workflow runs on demand within the settings. Service only.';

-- 8. The controller hook
create or replace function security.currency_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1790: called by workflow-dispatch. A full run when the last one is older than currency.full_run_hours; otherwise the universities whose
-- admission batch completed since their last check (at most currency.after_batch_providers_per_tick a tick)
declare v_full timestamptz; v_hours numeric := security.pipeline_num_v1('currency.full_run_hours', 24);
        v_n int := ceil(security.pipeline_num_v1('currency.after_batch_providers_per_tick', 5))::int; r record; v_out jsonb := '[]'::jsonb;
begin
  if coalesce(auth.role(), '') in ('anon', 'authenticated') then raise exception 'service_role required' using errcode = '42501'; end if;
  if security.pipeline_num_v1('currency.on', 1) < 1 then return jsonb_build_object('skipped', 'currency.on is off'); end if;
  select max(cr.started_at) into v_full from pipeline.currency_runs cr where cr.provider_id is null and cr.finished_at is not null and cr.trigger <> 'rehearsal';
  if v_full is null or v_full < now() - make_interval(secs => v_hours * 3600) then -- fixed: seconds an hour
    return jsonb_build_object('full', security.currency_validate_v1(null, 'daily') - 'unchecked_providers');
  end if;
  for r in select b.provider_id, max(b.completed_at) last_batch from pipeline.d74_field_batches b
            where b.completed_at > v_full and b.provider_id is not null group by b.provider_id
           having max(b.completed_at) > coalesce((select max(cr.started_at) from pipeline.currency_runs cr where cr.provider_id = b.provider_id), v_full)
            order by max(b.completed_at), b.provider_id limit v_n loop
    v_out := v_out || jsonb_build_object('provider', r.provider_id, 'result', security.currency_validate_v1(r.provider_id, 'after_admission') - 'unchecked_providers');
  end loop;
  return jsonb_build_object('after_admission', v_out);
end $function$;
comment on function security.currency_tick_v1() is
  'CF-247 s1790: the currency validator inside the workflow controller tick: a daily full run, and a run per university after its admission batch. Service only.';

-- 9. workflow-dispatch runs the currency tick after its run loop, inside the tick budget (one exact insertion)
CREATE OR REPLACE FUNCTION security.workflow_dispatch_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1679 (D61): one dispatcher for every open workflow run, inside the tick budget (D62, the s1666 pattern)
-- s1790: then the currency validator (security.currency_tick_v1) when the tick budget is not spent; its failure never stops the dispatcher
declare t0 timestamptz := clock_timestamp(); v_max numeric := security.pipeline_num_v1('workflow.dispatch_tick_seconds_max', 60); r record; v_out jsonb := '[]'::jsonb; v_cur jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247 workflow dispatch')) then return jsonb_build_object('ok', true, 'skipped', 'another firing is running'); end if;
  perform security.workflow_stage_error_watch_v1();
  for r in select u.id from pipeline.university_runs u
            where u.template_key is not null and u.state not in ('done', 'failed', 'refused') and u.next_at is not null and u.next_at <= now()
              and (u.lease_until is null or u.lease_until < now())
            order by u.next_at, u.id loop
    exit when extract(epoch from clock_timestamp() - t0) >= v_max;
    v_out := v_out || security.workflow_advance_v1(r.id);
  end loop;
  if extract(epoch from clock_timestamp() - t0) < v_max then
    begin
      v_cur := security.currency_tick_v1();
    exception when others then
      v_cur := jsonb_build_object('error', left(sqlerrm, 200));
    end;
  end if;
  return jsonb_build_object('ok', true, 'advanced', v_out, 'currency', v_cur, 'seconds', round(extract(epoch from clock_timestamp() - t0)::numeric, 1));
end $function$;

-- 10. Reads
create or replace function public.admin_currency_summary_v1(p_country text default null, p_provider uuid default null, p_code text default null, p_page integer default 1)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1790 (contract C16): Maintenance & freshness. Without a university: per university, the courses checked, open notes by code, the same
-- counts a day earlier, the engine steps queued and whether the engine is updating. With a university (p_provider): its courses with their
-- open notes (optionally one code) and evidence, paged on the server (currency.admin_page_max a page).
declare v_c text := upper(nullif(btrim(coalesce(p_country, '')), ''));
        v_size int := ceil(security.pipeline_num_v1('currency.admin_page_max', 200))::int;
        v_page int := greatest(coalesce(p_page, 1), 1);
        v_has_yesterday boolean;
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 3 then -- fixed: signed Curator or higher (read only)
    raise exception 'Signed Curator or higher required' using errcode = '42501';
  end if;
  if p_code is not null and not exists (select 1 from pipeline.currency_note_codes k where k.code = p_code) then
    raise exception 'INVALID_INPUT: unknown note code' using errcode = '22023';
  end if;
  v_has_yesterday := exists (select 1 from pipeline.currency_runs cr where cr.provider_id is null and cr.finished_at is not null and cr.trigger <> 'rehearsal'
                               and cr.started_at <= now() - interval '1 day'); -- fixed: trend since yesterday

  if p_provider is not null then
    return (
      with nn as (
        select n.*, k.sort code_sort, k.label code_label
          from pipeline.currency_notes n join pipeline.currency_note_codes k on k.code = n.code
         where n.closed_at is null and n.provider_id = p_provider and n.course_id is not null and (p_code is null or n.code = p_code)
      ), cs as (
        select c.id course_id, coalesce(c.display_title, c.canonical_title) title, c.course_code
          from catalogue.courses c where c.id in (select nn.course_id from nn)
      ), pg as (
        select cs.* from cs order by cs.title nulls last, cs.course_id limit v_size offset (v_page - 1) * v_size
      )
      select jsonb_build_object(
        'observed_at', now(), 'reporting_year', security.d74_reporting_year_v1(),
        'provider', (select jsonb_build_object('provider_id', p.id, 'name', p.display_name) from catalogue.providers p where p.id = p_provider),
        'code', p_code, 'page', v_page, 'page_size', v_size, 'total_courses', (select count(*) from cs),
        'university_notes', coalesce((select jsonb_agg(jsonb_build_object('code', n.code, 'message', n.message, 'detail', n.detail, 'step', n.engine_step,
                                       'step_state', n.step_state, 'step_ref', n.step_ref, 'opened_at', n.opened_at))
                                       from pipeline.currency_notes n where n.closed_at is null and n.provider_id = p_provider and n.course_id is null), '[]'::jsonb),
        'codes', (select jsonb_agg(jsonb_build_object('code', k.code, 'label', k.label, 'scope', k.scope, 'field', k.field) order by k.sort) from pipeline.currency_note_codes k),
        'courses', coalesce((select jsonb_agg(jsonb_build_object(
            'course_id', pg.course_id, 'title', pg.title, 'code', pg.course_code,
            'notes', (select jsonb_agg(jsonb_build_object(
                         'code', nn.code, 'label', nn.code_label, 'message', nn.message, 'step', nn.engine_step,
                         'step_label', case nn.engine_step when 'relink' then 'Relink the course page' when 'capture_view' then 'Capture the international view'
                                         when 'read_fees' then 'Read fees' when 'read_intakes' then 'Read intakes' when 'run' then 'University workflow run'
                                         when 'adapter' then 'Waiting for an adapter' end,
                         'step_state', nn.step_state, 'step_ref', nn.step_ref, 'opened_at', nn.opened_at, 'detail', nn.detail,
                         'evidence', jsonb_strip_nulls(jsonb_build_object(
                             'url', nn.detail->>'url', 'year', nn.detail->'year', 'reason', nn.detail->>'reason', 'http_status', nn.detail->'http_status',
                             'evidence_id', ea.id, 'page_url', ea.source_url, 'captured_at', ea.captured_at, 'content_hash', ea.content_hash)))
                       order by nn.code_sort)
                        from nn left join pipeline.evidence_artifacts ea on ea.id = (nn.detail->>'evidence_id')::uuid
                       where nn.course_id = pg.course_id))
          order by pg.title nulls last, pg.course_id) from pg), '[]'::jsonb)));
  end if;

  return (
    with prov as (
      select p.id provider_id, p.display_name, rc.iso_alpha2 country, pt.code provider_type
        from catalogue.providers p left join ref.countries rc on rc.id = p.country_id left join ref.provider_types pt on pt.id = p.provider_type_id
       where p.lifecycle_status = 'active' and (v_c is null or rc.iso_alpha2 = v_c)
    ), crs as (
      select c.provider_id, count(*) n from catalogue.courses c join prov on prov.provider_id = c.provider_id
       where c.lifecycle_status = 'active' and c.open_to_international group by c.provider_id
    ), op as (
      select n.provider_id, n.code, n.engine_step, n.step_state, count(*) k,
             count(*) filter (where n.opened_at > now() - interval '1 day') k24 -- fixed: trend since yesterday
        from pipeline.currency_notes n join prov on prov.provider_id = n.provider_id where n.closed_at is null
       group by n.provider_id, n.code, n.engine_step, n.step_state
    ), cl as (
      select n.provider_id, n.code, count(*) k from pipeline.currency_notes n join prov on prov.provider_id = n.provider_id
       where n.closed_at > now() - interval '1 day' and n.opened_at <= now() - interval '1 day' group by n.provider_id, n.code -- fixed: trend since yesterday
    ), byc as (
      select x.provider_id, x.code, sum(x.k) k, sum(x.k24) k24 from op x group by x.provider_id, x.code
    ), yd as (
      select coalesce(b.provider_id, cl.provider_id) provider_id, coalesce(b.code, cl.code) code,
             coalesce(b.k, 0) - coalesce(b.k24, 0) + coalesce(cl.k, 0) k
        from byc b full join cl on cl.provider_id = b.provider_id and cl.code = b.code
    ), eng as (
      select n.provider_id, n.detail->>'last_admission_at' last_at from pipeline.currency_notes n join prov on prov.provider_id = n.provider_id
       where n.closed_at is null and n.code = 'ENGINE_NOT_UPDATING'
    ), uni as (
      select prov.*, coalesce(crs.n, 0) courses,
             exists (select 1 from pipeline.mapping_module_state m where m.provider_id = prov.provider_id and m.active_version is not null) module_active
        from prov left join crs on crs.provider_id = prov.provider_id
       where crs.n is not null or exists (select 1 from op where op.provider_id = prov.provider_id)
    )
    select jsonb_build_object(
      'observed_at', now(),
      'reporting_year', security.d74_reporting_year_v1(),
      'country', v_c,
      'page_size', v_size,
      'last_full_run', (select jsonb_build_object('started_at', cr.started_at, 'seconds', cr.seconds, 'trigger', cr.trigger, 'courses', cr.result->'courses')
                          from pipeline.currency_runs cr where cr.provider_id is null and cr.finished_at is not null and cr.trigger <> 'rehearsal'
                         order by cr.started_at desc limit 1),
      'codes', (select jsonb_agg(jsonb_build_object('code', k.code, 'label', k.label, 'scope', k.scope, 'field', k.field, 'engine_step', k.engine_step) order by k.sort)
                  from pipeline.currency_note_codes k),
      'totals', jsonb_build_object(
                   'universities', (select count(*) from uni), 'courses', (select coalesce(sum(uni.courses), 0) from uni),
                   'open', coalesce((select jsonb_object_agg(x.code, x.k) from (select byc.code, sum(byc.k) k from byc group by byc.code) x), '{}'::jsonb),
                   'yesterday', case when v_has_yesterday then coalesce((select jsonb_object_agg(x.code, x.k) from (select yd.code, sum(yd.k) k from yd group by yd.code) x), '{}'::jsonb) end,
                   'opened_24h', coalesce((select jsonb_object_agg(x.code, x.k) from (select byc.code, sum(byc.k24) k from byc group by byc.code having sum(byc.k24) > 0) x), '{}'::jsonb),
                   'closed_24h', coalesce((select jsonb_object_agg(x.code, x.k) from (select cl.code, sum(cl.k) k from cl group by cl.code) x), '{}'::jsonb)),
      'universities', coalesce((select jsonb_agg(jsonb_build_object(
          'provider_id', uni.provider_id, 'name', uni.display_name, 'country', uni.country, 'provider_type', uni.provider_type,
          'courses', uni.courses, 'module_active', uni.module_active,
          'last_checked_at', (select max(cr.started_at) from pipeline.currency_runs cr where cr.finished_at is not null and cr.trigger <> 'rehearsal'
                                and (cr.provider_id is null or cr.provider_id = uni.provider_id)),
          'engine_not_updating', exists (select 1 from eng where eng.provider_id = uni.provider_id),
          'last_admission_at', (select eng.last_at from eng where eng.provider_id = uni.provider_id limit 1),
          'open', coalesce((select jsonb_object_agg(b.code, b.k) from byc b where b.provider_id = uni.provider_id), '{}'::jsonb),
          'open_total', coalesce((select sum(b.k) from byc b where b.provider_id = uni.provider_id), 0),
          'yesterday', case when v_has_yesterday then coalesce((select jsonb_object_agg(y.code, y.k) from yd y where y.provider_id = uni.provider_id), '{}'::jsonb) end,
          'opened_24h', coalesce((select sum(b.k24) from byc b where b.provider_id = uni.provider_id), 0),
          'closed_24h', coalesce((select sum(cl.k) from cl where cl.provider_id = uni.provider_id), 0),
          'queued', coalesce((select jsonb_object_agg(s.engine_step, s.k) from (select op.engine_step, sum(op.k) k from op where op.provider_id = uni.provider_id group by op.engine_step) s), '{}'::jsonb),
          'steps', coalesce((select jsonb_object_agg(s.engine_step, s.states) from (
                      select ss.engine_step, jsonb_object_agg(ss.step_state, ss.k) states
                        from (select op.engine_step, op.step_state, sum(op.k) k from op where op.provider_id = uni.provider_id group by op.engine_step, op.step_state) ss
                       group by ss.engine_step) s), '{}'::jsonb))
        order by (select coalesce(sum(b.k), 0) from byc b where b.provider_id = uni.provider_id) desc, uni.display_name) from uni), '[]'::jsonb)
    ));
end $function$;
comment on function public.admin_currency_summary_v1(text, uuid, text, integer) is
  'CF-247 s1790 (contract C16): Maintenance & freshness: per university (optionally one country) the open currency notes by code, a day earlier, opened and closed since yesterday and the engine steps queued; with a university, its courses with their notes and evidence, paged. Signed Curator or higher; read only.';
revoke all on function public.admin_currency_summary_v1(text, uuid, text, integer) from public, anon;
grant execute on function public.admin_currency_summary_v1(text, uuid, text, integer) to authenticated;

create or replace function public.portal_course_notes_v1(course_ids uuid[])
 RETURNS TABLE(course_id uuid, field text, code text, message text)
 LANGUAGE plpgsql
 STABLE
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1790: the counsellor notes of the courses asked (course notes only; wording only, no evidence)
begin
  perform security.portal_rank_v1(1); -- fixed: Viewer and above (the Portal's own reads)
  if coalesce(cardinality(portal_course_notes_v1.course_ids), 0) > security.pipeline_num_v1('currency.portal_max_courses', 200) then
    raise exception 'INVALID_INPUT: too many courses in one request' using errcode = '22023';
  end if;
  return query
    select n.course_id, n.field, n.code, n.message
      from pipeline.currency_notes n join pipeline.currency_note_codes k on k.code = n.code
     where n.closed_at is null and k.scope = 'course' and n.course_id = any(coalesce(portal_course_notes_v1.course_ids, '{}'))
     order by n.course_id, k.sort;
end $function$;
comment on function public.portal_course_notes_v1(uuid[]) is
  'CF-247 s1790: counsellor notes for the Portal: the open notes of the courses asked, with their plain wording only. Portal Viewer and above; read only.';
revoke all on function public.portal_course_notes_v1(uuid[]) from public, anon;
grant execute on function public.portal_course_notes_v1(uuid[]) to authenticated;

revoke all on function security.currency_validate_v1(uuid, text) from public, anon, authenticated;
revoke all on function security.currency_dispatch_v1(uuid, uuid[]) from public, anon, authenticated;
revoke all on function security.currency_tick_v1() from public, anon, authenticated;
grant execute on function security.currency_validate_v1(uuid, text) to service_role;
grant execute on function security.currency_dispatch_v1(uuid, uuid[]) to service_role;
grant execute on function security.currency_tick_v1() to service_role;

-- 11. Register and release record
insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('table', 'pipeline.currency_notes', 'Operations', 'Currency', 'Counsellor notes from the currency validator: one open note per course or university and code, with evidence and engine step', 'active', 's1790', 'COORD-20261207-374'),
  ('table', 'pipeline.currency_runs', 'Operations', 'Currency', 'Currency validator runs: trigger, counts and engine steps dispatched', 'active', 's1790', 'COORD-20261207-374'),
  ('table', 'pipeline.currency_note_codes', 'Operations', 'Currency', 'Currency note codes: scope, field, engine step and counsellor wording', 'active', 's1790', 'COORD-20261207-374'),
  ('function', 'security.currency_validate_v1', 'Operations', 'Currency', 'The currency validator (every course or one university)', 'active', 's1790', 'COORD-20261207-374'),
  ('function', 'security.currency_dispatch_v1', 'Operations', 'Currency', 'Sends open currency notes to their engine step (fetch plans, university runs)', 'active', 's1790', 'COORD-20261207-374'),
  ('function', 'security.currency_tick_v1', 'Operations', 'Currency', 'The currency validator inside workflow-dispatch: daily and after each admission batch', 'active', 's1790', 'COORD-20261207-374'),
  ('function', 'public.admin_currency_summary_v1', 'Operations', 'Currency', 'Maintenance & freshness (C16): open notes per university and code, trend, engine steps; a university''s courses with notes and evidence', 'active', 's1790', 'COORD-20261207-374'),
  ('function', 'public.portal_course_notes_v1', 'Operations', 'Currency', 'Portal counsellor notes of the courses shown (wording only)', 'active', 's1790', 'COORD-20261207-374')
on conflict do nothing;

insert into pipeline.release_records (release, migration_version, functions)
select 's1790', '20261213210000', jsonb_object_agg(f, md5(pg_get_functiondef(f::regprocedure)))
  from unnest(array[
    'security.currency_link_old_year_v1(text,integer,integer)',
    'security.currency_validate_v1(uuid,text)',
    'security.currency_dispatch_v1(uuid,uuid[])',
    'security.currency_tick_v1()',
    'security.workflow_dispatch_tick_v1()',
    'public.admin_currency_summary_v1(text,uuid,text,integer)',
    'public.portal_course_notes_v1(uuid[])']) f;
