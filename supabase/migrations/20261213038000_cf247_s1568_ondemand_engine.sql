-- CF-247 s1568, s1569, s1572 and s1573 (S1-Build, 3 Dec 2026). OnDemand engine Stage 4a, 4b and 4e (Platform Admin direction 13:15 AEDT), one migration
-- because the run, crawl and trial-certificate parts need the mapping table of part A and the pull request gate dry-runs each file on its own.
-- Replaces: nothing (new tables, functions, settings and an empty pointer column).
-- Retires: per-university page views, patterns, schedules and calendars written into pilot code (tmp-au5-capture-20261203) rather than data; the pilot's
--          direct-write route for new OnDemand work (the pilot functions stay untouched until their own held delete run).

-- ===== PART A (s1568): mapping versions =====
-- CF-247 s1568 (S1-Build, 3 Dec 2026). OnDemand engine Stage 4a (Platform Admin direction 13:15 AEDT; admin docs/platform/ondemand/ONDEMAND-ENGINE-DESIGN.md
-- v0.3 §4): the per-university mapping as versioned data, loaded from the University Mapping Register v1.0 (3 Dec 2026 14:00, updates 12:35 and 13:25).
--
--   1. pipeline.uni_adapter_mapping_versions: one row per (provider, version): page_view recipe, discovery, year-anchored patterns, fee period and
--      course-length rule, VET skip, fee schedule, calendar, identity rule, intake locations, yearly windows; state draft | qualified | active | retired,
--      with its qualification evidence. pipeline.uni_adapters.mapping_version points at the active version; it stays empty here (activation is a
--      separate, deliberate step: a passing qualification never switches anything on).
--   2. security.uni_adapter_mapping_check_v1(mapping): the shape and the rules (C32: every fee and intake pattern names its year; fee period known;
--      VET rows skipped in a university schedule).
--   3. security.uni_adapter_mapping_save_v1(provider, mapping, state, qualification, reason): checks and saves a new version (never active).
--   4. Data: Murdoch (course-page route, qualified on the pilot's evidence), Wollongong and Victoria University (schedule route, draft until
--      fee-schedule-etl reads registered schedules from data), and the AU5 universities (recipes and sources as recorded; draft until their patterns
--      are transcribed and qualified on samples).
-- No cron, job, dispatcher route or setting is switched on. Nothing dropped or deleted.

create table if not exists pipeline.uni_adapter_mapping_versions (
  provider_id uuid not null references catalogue.providers(id),
  version int not null check (version > 0),
  mapping jsonb not null,
  state text not null check (state in ('draft', 'qualified', 'active', 'retired')),
  qualification jsonb not null default '{}'::jsonb,
  reason text not null,
  source_ref text,
  created_by text not null default 'S1-Build',
  created_at timestamptz not null default now(),
  qualified_at timestamptz,
  primary key (provider_id, version)
);
comment on table pipeline.uni_adapter_mapping_versions is 'CF-247 s1568: versioned per-university OnDemand mapping (page view, discovery, year-anchored patterns, fee period, VET skip, schedule, calendar, identity, windows); a qualified version is not active until a deliberate activation.';
alter table pipeline.uni_adapter_mapping_versions enable row level security;
revoke all on table pipeline.uni_adapter_mapping_versions from public, anon, authenticated;
alter table pipeline.uni_adapters add column if not exists mapping_version int;
comment on column pipeline.uni_adapters.mapping_version is 'CF-247 s1568: the active OnDemand mapping version (pipeline.uni_adapter_mapping_versions); null until a deliberate activation.';

create or replace function security.uni_adapter_mapping_check_v1(p jsonb) returns jsonb
language plpgsql stable set search_path = '' as $fn$
declare v_err text[] := '{}'; k text; v text;
begin
  if p is null or jsonb_typeof(p) <> 'object' then return jsonb_build_object('ok', false, 'errors', jsonb_build_array('mapping is not an object')); end if;
  if coalesce(p->'page_view'->>'type', '') not in ('none', 'intl_url', 'query', 'cookie', 'local_storage', 'click', 'not_found') then v_err := v_err || 'page_view.type'; end if;
  if coalesce(p->'discovery'->>'method', '') not in ('map', 'constructed', 'catalogue', 'crawl', 'schedule') then v_err := v_err || 'discovery.method'; end if;
  if coalesce(p->'identity'->>'rule', '') not in ('cricos_on_page', 'cricos_schedule', 'cricos_or_title', 'title') then v_err := v_err || 'identity.rule'; end if;
  for k, v in select x.key, x.value #>> '{}' from jsonb_each(coalesce(p->'patterns', '{}'::jsonb)) x where x.key in ('fee', 'fee_year_block', 'intake') loop
    if not security.pattern_year_anchored_v1(v) then v_err := v_err || ('patterns.' || k || ' is not anchored to its year (C32)'); end if;  -- C32
  end loop;
  if p ? 'fee' then
    if coalesce(p->'fee'->>'period', '') not in ('session', 'semester', 'trimester', 'term', 'year', 'first_year', 'total') then v_err := v_err || 'fee.period'; end if;
    if p->'fee'->>'period' in ('session', 'semester', 'trimester', 'term') and coalesce((p->'fee'->>'periods_per_year')::numeric, 0) <= 0 then v_err := v_err || 'fee.periods_per_year'; end if;
  end if;
  if p->'fee_schedule' is not null and not coalesce((p->'fee_schedule'->>'skip_vet')::boolean, false) then v_err := v_err || 'fee_schedule.skip_vet must be true (C27)'; end if;
  return jsonb_build_object('ok', cardinality(v_err) = 0, 'errors', to_jsonb(v_err));
end $fn$;
comment on function security.uni_adapter_mapping_check_v1(jsonb) is 'CF-247 s1568: check an OnDemand mapping (shape, year-anchored patterns C32, known fee period C26, VET skip C27).';

create or replace function security.uni_adapter_mapping_save_v1(p_provider uuid, p_mapping jsonb, p_state text, p_qualification jsonb, p_reason text, p_source_ref text default null)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare c jsonb := security.uni_adapter_mapping_check_v1(p_mapping); v int;
begin
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  if p_state not in ('draft', 'qualified') then raise exception 'INVALID_INPUT: a saved mapping is draft or qualified; activation is a separate step' using errcode = '22023'; end if;
  if p_state = 'qualified' and not (c->>'ok')::boolean then raise exception 'INVALID_INPUT: a mapping that fails its checks cannot be qualified: %', c->'errors' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtext('uni_mapping:' || p_provider::text));
  select coalesce(max(x.version), 0) + 1 into v from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider;
  insert into pipeline.uni_adapter_mapping_versions (provider_id, version, mapping, state, qualification, reason, source_ref, qualified_at)
  values (p_provider, v, p_mapping, p_state, coalesce(p_qualification, '{}'::jsonb) || jsonb_build_object('check', c), btrim(p_reason), p_source_ref,
          case when p_state = 'qualified' then now() end);
  return jsonb_build_object('provider_id', p_provider, 'version', v, 'state', p_state, 'check', c);
end $fn$;
revoke all on function security.uni_adapter_mapping_save_v1(uuid, jsonb, text, jsonb, text, text) from public, anon, authenticated;
comment on function security.uni_adapter_mapping_save_v1(uuid, jsonb, text, jsonb, text, text) is 'CF-247 s1568: check and save a new mapping version (draft or qualified, never active).';

do $load$
declare v_ref text := 'University Mapping Register v1.0 (3 Dec 2026 14:00; updates 12:35 and 13:25); admin ONDEMAND-ENGINE-DESIGN v0.3 §4';
  r record; v_pid uuid; v_n int := 0;
begin
  for r in select * from (values
    ('Murdoch University', 'qualified', jsonb_build_object(
       'url_pattern', 'murdoch\.edu\.au/course/(undergraduate|postgraduate|research)/[a-z0-9]+',
       'page_view', jsonb_build_object('type', 'none', 'note', 'the page prints "First year fee (international)" with 2026 and 2027 figures'),
       'discovery', jsonb_build_object('method', 'catalogue', 'fallback', 'crawl', 'note', 'site map lists about 80 of 267 courses; bound catalogue pages first; crawl trial candidate'),
       'patterns', jsonb_build_object(
          'fee', 'First year fee \(international\)[\s\S]{0,600}?\b{year}\b[^0-9$]{0,40}\$?\s?([0-9][0-9,]{3,})',
          'fee_block_end', 'Full course fee',
          'cricos', 'CRICOS code[^0-9]{0,40}([0-9]{6}[A-Za-z])',
          'intake', '(Semester|Trimester) ([0-9]), {year}\s+(Murdoch|Mandurah|Rockingham)[^\n]{0,40}?\bYes\b'),
       'fee', jsonb_build_object('period', 'first_year', 'first_year_credit_points', 24, 'basis_rule', 'course-length rule: a course under one year takes the first-year fee as the whole-course fee'),
       'intake_locations', jsonb_build_object('keep', jsonb_build_array('Murdoch', 'Mandurah', 'Rockingham'), 'skip', jsonb_build_array('OUA', 'Singapore', 'Dubai')),
       'calendar', jsonb_build_object('year', 2027, 'source', 'Murdoch teaching periods page (2027)',
          'periods', jsonb_build_object('Trimester 1', '2027-01-11', 'Semester 1', '2027-02-22', 'Trimester 2', '2027-05-03', 'Semester 2', '2027-07-26', 'Trimester 3', '2027-08-23')),
       'identity', jsonb_build_object('rule', 'cricos_on_page', 'note', 'the 5-digit provider code in the footer is not a course CRICOS code'),
       'side_sources', jsonb_build_object('fee_table', 'murdoch.edu.au/study/fees/course-fees/2027-fees', 'keyed_by', 'Murdoch code (needs a code cross-walk; not used)'),
       'windows', jsonb_build_object('fees', jsonb_build_array(7, 8, 9, 10), 'intakes', jsonb_build_array(7, 8, 9, 10))),
     jsonb_build_object('evidence', 'AU OnDemand pilot 3 Dec 13:25: 188 pages captured; 120 courses matched by CRICOS on page with a 2027 international fee (93 new live, 27 already correct, none held); 240 dated 2027 intakes for 129 courses; Website API sample 25/25 fees, 23/25 intakes',
                        'not_covered', '77 courses with no bound page; 24 pages with no fee block; 52 pages showing a different CRICOS code')),
    ('University of Wollongong', 'draft', jsonb_build_object(
       'url_pattern', 'uow\.edu\.au/study/courses/[a-z0-9-]+/',
       'page_view', jsonb_build_object('type', 'not_found', 'note', 'domestic session fee by default; international toggle not found; fees come from the schedule'),
       'discovery', jsonb_build_object('method', 'schedule'),
       'fee_schedule', jsonb_build_object('url', 'uow281291.pdf (redirects to documents.uow.edu.au)', 'edition', 2027, 'key', 'cricos', 'column', 'Commencing Session Fee', 'skip_vet', true,
          'footnote', 'per session, full-time'),
       'fee', jsonb_build_object('period', 'session', 'periods_per_year', 2, 'basis_rule', '1 year or longer: 2 sessions = indicative annual; half-year course: one session = whole-course fee; no recorded length: skip'),
       'identity', jsonb_build_object('rule', 'cricos_schedule', 'note', 'admitted under C28 when the course page prints the code (s1567)'),
       'windows', jsonb_build_object('fees', jsonb_build_array(7, 8, 9, 10))),
     jsonb_build_object('evidence', 'pilot 12:35: 183 rows matched; 62 live; 118 held by the identity gate (89 admissible under C28, s1567)', 'pending', 'fee-schedule-etl reads registered schedules from data (Stage 4c)')),
    ('Victoria University', 'draft', jsonb_build_object(
       'url_pattern', 'vu\.edu\.au/courses/[a-z0-9-]+',
       'page_view', jsonb_build_object('type', 'not_found', 'note', 'domestic (CSP) by default; /courses/international/... may exist'),
       'discovery', jsonb_build_object('method', 'schedule'),
       'fee_schedule', jsonb_build_object('url', 'International 2027 Course Summary PDF', 'edition', 2027, 'key', 'cricos', 'column', 'Fee per sem', 'skip_vet', true),
       'fee', jsonb_build_object('period', 'semester', 'periods_per_year', 2, 'basis_rule', 'as Wollongong; VET certificates and diplomas skipped'),
       'identity', jsonb_build_object('rule', 'cricos_schedule'),
       'windows', jsonb_build_object('fees', jsonb_build_array(7, 8, 9, 10))),
     jsonb_build_object('evidence', 'pilot 12:35: 91 rows matched; 46 live; 2 held', 'pending', 'fee-schedule-etl reads registered schedules from data (Stage 4c)')),
    ('The University of Sydney', 'draft', jsonb_build_object(
       'url_pattern', 'sydney\.edu\.au/courses/courses/(uc|pc)/[a-z0-9-]+\.html',
       'page_view', jsonb_build_object('type', 'local_storage', 'key', 'page-course-search.personalisation', 'value', jsonb_build_object('year', '{year}', 'studentType', 'international'), 'then', jsonb_build_array('reload', 'click Fees tab')),
       'discovery', jsonb_build_object('method', 'map', 'fallback', 'constructed', 'note', 'uc/pc by level'),
       'fee', jsonb_build_object('period', 'year', 'label', 'Yearly fee'),
       'calendar', jsonb_build_object('year', 2027, 'periods', jsonb_build_object('Semester 1', '2027-02-22', 'Semester 2', '2027-08-02'), 'source', 'official study-dates page'),
       'identity', jsonb_build_object('rule', 'cricos_or_title'),
       'windows', jsonb_build_object('fees', jsonb_build_array(7, 8, 9, 10))),
     jsonb_build_object('evidence', 'pilot: 259 new fees, 309 links, 315 courses dated, 45 held', 'pending', 'transcribe patterns from the pilot and qualify on 3 samples')),
    ('Adelaide University', 'draft', jsonb_build_object(
       'url_pattern', 'adelaide\.edu\.au/study/degrees/{year}/[a-z0-9-]+/int/',
       'page_view', jsonb_build_object('type', 'intl_url', 'note', 'separate /int/ URL with the year in the path'),
       'discovery', jsonb_build_object('method', 'map', 'fallback', 'constructed', 'note', 'rewrite to /{year}/.../int/'),
       'fee', jsonb_build_object('period', 'year', 'label', 'full-time annual basis'),
       'calendar', jsonb_build_object('year', 2027, 'periods', jsonb_build_object('Semester 1', '2027-02-22', 'Semester 2', '2027-08-02'), 'source', 'academic calendar'),
       'identity', jsonb_build_object('rule', 'cricos_on_page'),
       'windows', jsonb_build_object('fees', jsonb_build_array(7, 8, 9, 10))),
     jsonb_build_object('evidence', 'pilot: 195 new fees, 226 links, 225 courses dated, 6 held', 'pending', 'transcribe patterns from the pilot and qualify on 3 samples')),
    ('Macquarie University', 'draft', jsonb_build_object(
       'url_pattern', 'mq\.edu\.au/study/find-a-course/courses/[a-z0-9-]+',
       'page_view', jsonb_build_object('type', 'click', 'selector', '[aria-label=''setInternational'']'),
       'discovery', jsonb_build_object('method', 'constructed', 'note', 'map finds few pages; construct from the title slug'),
       'fee', jsonb_build_object('period', 'year'),
       'calendar', jsonb_build_object('note', 'pages give exact dates, e.g. Session 1 (22 Feb 2027)'),
       'identity', jsonb_build_object('rule', 'cricos_or_title'),
       'windows', jsonb_build_object('fees', jsonb_build_array(7, 8, 9, 10))),
     jsonb_build_object('evidence', 'pilot: 90 new fees, 126 links, 126 courses dated, 32 held; source 6a930024 approved for tuition (Platform Admin 3 Dec)', 'pending', 'transcribe patterns from the pilot and qualify on 3 samples')),
    ('University of Technology Sydney (UTS)', 'draft', jsonb_build_object(
       'url_pattern', 'uts\.edu\.au/courses/[a-z0-9-]+',
       'page_view', jsonb_build_object('type', 'cookie', 'name', 'student-type', 'value', 'international'),
       'discovery', jsonb_build_object('method', 'map', 'fallback', 'constructed'),
       'fee', jsonb_build_object('period', 'first_year', 'label', 'Indicative first-year fee', 'basis_rule', 'course-length rule'),
       'calendar', jsonb_build_object('year', 2027, 'periods', jsonb_build_object('Autumn Session', '2027-02-15', 'Spring Session', '2027-07-26')),
       'identity', jsonb_build_object('rule', 'cricos_or_title'),
       'windows', jsonb_build_object('fees', jsonb_build_array(7, 8, 9, 10))),
     jsonb_build_object('evidence', 'pilot: 150 new fees (25 relabelled whole-course), 318 links, 238 courses dated, 22 held', 'pending', 'transcribe patterns from the pilot and qualify on 3 samples')),
    ('Swinburne University of Technology', 'draft', jsonb_build_object(
       'url_pattern', 'swinburne\.edu\.au/course/(undergraduate|postgraduate)/[a-z0-9-]+',
       'page_view', jsonb_build_object('type', 'click', 'selector', '#student-toggle--international', 'then', jsonb_build_array('Apply', 'Fees tab')),
       'discovery', jsonb_build_object('method', 'map', 'fallback', 'constructed'),
       'fee', jsonb_build_object('period', 'year', 'label', '/year'),
       'fee_schedule', jsonb_build_object('url', 'Swinburne international fee schedule PDFs', 'key', 'cricos', 'skip_vet', true, 'footnote', 'watch "2026 fees, 2027 TBA"'),
       'calendar', jsonb_build_object('year', 2027, 'periods', jsonb_build_object('Semester 1', '2027-03-01', 'Semester 2', '2027-08-02')),
       'identity', jsonb_build_object('rule', 'cricos_or_title'),
       'windows', jsonb_build_object('fees', jsonb_build_array(7, 8, 9, 10))),
     jsonb_build_object('evidence', 'pilot: 27 + 24 (schedule) new fees, 174 links, 171 courses dated, 23 held', 'pending', 'transcribe patterns from the pilot and qualify on 3 samples'))
  ) t(name, state, mapping, qual) loop
    select p.id into v_pid from catalogue.providers p join ref.countries k on k.id = p.country_id
     where p.canonical_name = r.name and k.iso_alpha2 = 'AU' order by (exists (select 1 from pipeline.uni_adapters a where a.provider_id = p.id)) desc,
           (select count(*) from catalogue.courses c where c.provider_id = p.id) desc limit 1;  -- the Australian university with its adapter and most courses
    if v_pid is null then raise notice 's1568: provider % not found; not loaded', r.name; continue; end if;
    if exists (select 1 from pipeline.uni_adapter_mapping_versions x where x.provider_id = v_pid) then continue; end if;  -- loaded once
    perform security.uni_adapter_mapping_save_v1(v_pid, r.mapping, r.state, r.qual, 'Loaded from the University Mapping Register (Platform Admin direction 3 Dec 2026 13:15, Stage 4a)', v_ref);
    v_n := v_n + 1;
  end loop;
  raise notice 's1568: % mappings loaded', v_n;
end $load$;

do $post$
begin
  if exists (select 1 from pipeline.uni_adapters where mapping_version is not null) then raise exception 's1568 post-check: a mapping was activated'; end if;
  if exists (select 1 from pipeline.uni_adapter_mapping_versions where state = 'qualified' and not (qualification->'check'->>'ok')::boolean) then
    raise exception 's1568 post-check: a qualified mapping fails its checks';
  end if;
  raise notice 's1568 post-check: % versions (% qualified, % draft)', (select count(*) from pipeline.uni_adapter_mapping_versions),
    (select count(*) from pipeline.uni_adapter_mapping_versions where state = 'qualified'), (select count(*) from pipeline.uni_adapter_mapping_versions where state = 'draft');
end $post$;


-- ===== PART B (s1569): engine runs =====
-- CF-247 s1569 (S1-Build, 3 Dec 2026). OnDemand engine Stage 4b (Platform Admin direction 13:15 AEDT; admin ONDEMAND-ENGINE-DESIGN v0.3 §1, §5, §6):
-- a bounded, self-chaining, metered and gated engine run for one university, worker coverage-sweep mode ondemand_engine (v1.0.91).
--          Platform Admin until the AU OnDemand sweep is finished).
--
--   security.ondemand_run_start_v1(provider, reason, via, credit_cap, max_calls): the governed start. It needs the university's qualified mapping, refuses a
--   parked university, checks the capability certificate (country AU, lane ondemand, adapter mapping:v<version>), opens an on-demand request carrying the
--   credit cap (every fetch is reserved against it and the daily on-demand allowance: C10, L39), claims the fee fence of every active course, prepares a
--   dispatch receipt and launches one worker call. Worker entry points (service role): svc_ondemand_next_v1 (the next courses after the cursor, with
--   their stored capture), svc_ondemand_heartbeat_v1, svc_ondemand_admit_v1 (rows through security.native_fee_admit_v1 with the run's fence) and
--   svc_ondemand_finish_v1 (chains the next call while work, calls and credits remain; otherwise settles the fence, closes the request and parks the
--   university until its next yearly window).
-- Two settings (G2) hold the engine's sizes: ondemand.batch (courses a batch) and ondemand.scrape_worst_credits (the reservation per page fetch).
-- No cron, job, dispatcher route or switch is turned on: a run starts only when a person or a Claude session asks for it. Nothing dropped or deleted.

create table if not exists pipeline.ondemand_runs (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references catalogue.providers(id),
  mapping_version int not null,
  fee_year int not null,
  state text not null check (state in ('running', 'done', 'failed', 'refused')),
  refused text,
  request_id uuid,
  credit_cap numeric not null check (credit_cap >= 0),
  credits_used numeric not null default 0,
  max_calls int not null check (max_calls between 1 and 50),
  calls int not null default 0,
  fence jsonb,
  receipt_id uuid,
  cursor uuid,
  counts jsonb not null default '{}'::jsonb,
  reason text not null,
  requested_via text not null,
  created_at timestamptz not null default now(),
  finished_at timestamptz,
  parked_until timestamptz
);
comment on table pipeline.ondemand_runs is 'CF-247 s1569: one OnDemand engine run for one university: its mapping version, credit cap and use, fence, dispatch receipt, cursor, outcome counts and the park until the next yearly window.';
create index if not exists ondemand_runs_provider_idx on pipeline.ondemand_runs (provider_id, created_at desc);
alter table pipeline.ondemand_runs enable row level security;
revoke all on table pipeline.ondemand_runs from public, anon, authenticated;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'ondemand.batch', 'OnDemand engine: courses a batch', 'Courses the OnDemand engine reads, then admits, in one batch of a worker call.',
   'number', to_jsonb(20), 1, 100, 'courses', 3470, 'Job sizes', 'coverage-sweep mode ondemand_engine (s1569)', 'CF-247 s1569 (OnDemand engine, Stage 4b)'),
  ('pipeline', 'ondemand.scrape_worst_credits', 'OnDemand engine: credits reserved a page', 'The worst-case Firecrawl credits reserved before each OnDemand page fetch; settled at the credits Firecrawl reports.',
   'number', to_jsonb(5), 1, 20, 'credits', 3471, 'Job sizes', 'coverage-sweep mode ondemand_engine (s1569)', 'CF-247 s1569 (OnDemand engine, Stage 4b)')
on conflict do nothing;

create or replace function security.ondemand_next_window_v1(p_mapping jsonb) returns timestamptz
language plpgsql stable set search_path = '' as $fn$
-- the first day of the next fee window that starts after this month (Melbourne); July when the mapping names none
declare v_months int[] := coalesce((select array_agg(x::int) from jsonb_array_elements_text(p_mapping->'windows'->'fees') x), array[7]);
        v_d date := date_trunc('month', (now() at time zone 'Australia/Melbourne'))::date; v_m int; v_prev int;  -- fixed: the platform day
begin
  for i in 1..24 loop  -- fixed: two years of months always holds a window start
    v_m := extract(month from (v_d + make_interval(months => i)))::int;
    v_prev := extract(month from (v_d + make_interval(months => i - 1)))::int;
    if v_m = any (v_months) and not (v_prev = any (v_months)) then
      return make_timestamptz(extract(year from (v_d + make_interval(months => i)))::int, v_m, 1, 0, 0, 0, 'Australia/Melbourne');
    end if;
  end loop;
  return null;
end $fn$;
comment on function security.ondemand_next_window_v1(jsonb) is 'CF-247 s1569: the start of a university''s next yearly fee window (park date).';

create or replace function security.ondemand_run_start_v1(p_provider uuid, p_reason text, p_via text, p_credit_cap numeric, p_max_calls int default 8)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare v pipeline.uni_adapter_mapping_versions%rowtype; v_country uuid; v_cc text; v_run uuid := gen_random_uuid(); v_cap jsonb; v_req jsonb; v_ids uuid[];
        v_fence jsonb; v_rec jsonb; v_year int := extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1; v_parked timestamptz; v_why text;  -- fixed: next year's fees
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  if coalesce(p_credit_cap, -1) < 0 or p_credit_cap > security.fc_setting_num_v1('ondemand_credits_per_day', 4000) then
    raise exception 'INVALID_INPUT: the credit cap is between 0 and the daily on-demand allowance' using errcode = '22023';
  end if;
  select * into v from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider and x.state in ('qualified', 'active') order by x.version desc limit 1;
  select p.country_id, k.iso_alpha2 into v_country, v_cc from catalogue.providers p join ref.countries k on k.id = p.country_id where p.id = p_provider;
  -- a run whose worker stopped answering (its receipt is no longer live) is closed first, and its fence settled
  update pipeline.ondemand_runs r set state = 'failed', finished_at = now(), fence = null,
         counts = r.counts || jsonb_build_object('stopped', 'receipt not live', 'fence_release', security.mdg_fence_release_v1(r.fence, 'ondemand stale'))
   where r.provider_id = p_provider and r.state = 'running'
     and not exists (select 1 from pipeline.mdg_dispatch_receipts d where d.id = r.receipt_id and (
           (d.state = 'prepared' and d.prepared_at > now() - make_interval(secs => security.pipeline_num_v1('mdg.lease_seconds', 120)::int))
        or (d.state = 'confirmed' and d.confirmed_at > now() - make_interval(secs => security.pipeline_num_v1('mdg.lease_max_lifetime_seconds', 1800)::int))));
  select max(r.parked_until) into v_parked from pipeline.ondemand_runs r where r.provider_id = p_provider and r.state = 'done';
  v_why := case when v.provider_id is null then 'no qualified mapping'
                when v_parked > now() then 'parked until ' || to_char(v_parked at time zone 'Australia/Melbourne', 'DD Mon YYYY')
                when exists (select 1 from pipeline.ondemand_runs r where r.provider_id = p_provider and r.state = 'running') then 'a run of this university is in progress' end;
  if v_why is null then
    v_cap := security.mdg_capability_check_v1(v_country, 'ondemand', 'mapping:v' || v.version, 'provider:' || p_provider::text);
    if v_cap->>'mode' = 'OFF' or not coalesce(v_cap->'allowed_actions', '[]'::jsonb) ? 'admit_fee' then v_why := 'capability ' || coalesce(v_cap->>'reason', v_cap->>'mode'); end if;
  end if;
  if v_why is not null then
    insert into pipeline.ondemand_runs (id, provider_id, mapping_version, fee_year, state, refused, credit_cap, max_calls, reason, requested_via, finished_at)
    values (v_run, p_provider, coalesce(v.version, 0), v_year, 'refused', v_why, p_credit_cap, greatest(1, least(coalesce(p_max_calls, 8), 50)), btrim(p_reason), coalesce(p_via, 'claude_session'), now());
    return jsonb_build_object('run_id', v_run, 'state', 'refused', 'refused', v_why);
  end if;
  v_req := security.on_demand_open_v1(coalesce(p_via, 'claude_session'), btrim(p_reason), array[p_provider],
                                      jsonb_build_object('credit_cap', p_credit_cap, 'run', v_run, 'engine', 'ondemand_engine'), null, array['firecrawl']);
  v_ids := array(select c.id from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active' order by c.id);
  v_fence := security.mdg_fence_claim_many_v1(v_ids, 'fees', 'ondemand:' || v_run::text);
  perform set_config('mdg.claims', '', true);  -- the claims travel with the run; each worker write presents them
  v_rec := security.mdg_dispatch_prepare_v1('ondemand-engine:' || p_provider::text, 'ondemand:' || v_run::text, jsonb_build_object('run_id', v_run));
  insert into pipeline.ondemand_runs (id, provider_id, mapping_version, fee_year, state, request_id, credit_cap, max_calls, fence, receipt_id, reason, requested_via, calls)
  values (v_run, p_provider, v.version, v_year, 'running', (v_req->>'id')::uuid, p_credit_cap, greatest(1, least(coalesce(p_max_calls, 8), 50)), v_fence,
          (v_rec->>'receipt_id')::uuid, btrim(p_reason), coalesce(p_via, 'claude_session'), 1);
  perform pipeline.svc_pilot_submit_nonce('coverage-sweep', jsonb_build_object('mode', 'ondemand_engine', 'run_id', v_run, 'receipt_id', v_rec->>'receipt_id', 'token', v_rec->>'token'));
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('on_demand', 'engine_start', 'pipeline.ondemand_runs', jsonb_build_object('run', v_run, 'provider', p_provider, 'mapping_version', v.version, 'credit_cap', p_credit_cap,
          'courses', cardinality(v_ids), 'fenced', jsonb_array_length(v_fence->'claimed'), 'request', v_req->>'id', 'credit_left_before', v_req->'credit_left_before'), auth.uid());
  return jsonb_build_object('run_id', v_run, 'state', 'running', 'mapping_version', v.version, 'courses', cardinality(v_ids), 'fenced', jsonb_array_length(v_fence->'claimed'),
                            'held_by_fence', v_fence->'held', 'request_id', v_req->>'id', 'credit_cap', p_credit_cap, 'credit_left_before', v_req->'credit_left_before');
end $fn$;
revoke all on function security.ondemand_run_start_v1(uuid, text, text, numeric, int) from public, anon, authenticated;
comment on function security.ondemand_run_start_v1(uuid, text, text, numeric, int) is
  'CF-247 s1569: governed start of one OnDemand engine run: qualified mapping, not parked, capability certificate, on-demand request with a credit cap, fee fence, dispatch receipt, one worker call.';

create or replace function security.ondemand_run_auth_v1(p_run uuid, p_token text) returns pipeline.ondemand_runs
language plpgsql security definer set search_path = '' as $fn$
declare r pipeline.ondemand_runs%rowtype; x pipeline.mdg_dispatch_receipts%rowtype;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into r from pipeline.ondemand_runs o where o.id = p_run for update;
  select * into x from pipeline.mdg_dispatch_receipts d where d.id = r.receipt_id;
  if r.id is null or r.state <> 'running' or x.id is null or x.state <> 'confirmed'
     or x.token_hash <> encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex') then
    raise exception 'STALE_RECEIPT: run % is not running under this receipt', p_run using errcode = 'P0001';
  end if;
  return r;
end $fn$;
revoke all on function security.ondemand_run_auth_v1(uuid, text) from public, anon, authenticated;

create or replace function public.svc_ondemand_next_v1(p_run uuid, p_token text, p_limit int) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare r pipeline.ondemand_runs%rowtype := security.ondemand_run_auth_v1(p_run, p_token); v_map jsonb; v_items jsonb;
begin
  select m.mapping into v_map from pipeline.uni_adapter_mapping_versions m where m.provider_id = r.provider_id and m.version = r.mapping_version;
  select coalesce(jsonb_agg(z order by z->>'course_id'), '[]'::jsonb) into v_items from (
    select jsonb_build_object('course_id', c.id, 'course_code', c.course_code, 'duration_value', c.duration_value, 'duration_unit', c.duration_unit,
           'url', g.url, 'page_basis', g.basis, 'evidence_id', g.evidence_id, 'storage_path', e.storage_path,
           'fenced', (r.fence->'claims') ? security.mdg_fence_key_v1(c.id, 'fees')) z
      from catalogue.courses c
      left join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound'
      left join pipeline.evidence_artifacts e on e.id = g.evidence_id
     where c.provider_id = r.provider_id and c.lifecycle_status = 'active' and (r.cursor is null or c.id > r.cursor)
     order by c.id limit greatest(1, least(coalesce(p_limit, 25), 100))) q(z);  -- fixed: one call's ceiling
  return jsonb_build_object('run_id', r.id, 'provider_id', r.provider_id, 'fee_year', r.fee_year, 'mapping', v_map, 'request_id', r.request_id,
    'source_id', security.coverage_sweep_source(r.provider_id), 'credits_left', greatest(0, r.credit_cap - r.credits_used), 'calls', r.calls, 'items', v_items);
end $fn$;
revoke all on function public.svc_ondemand_next_v1(uuid, text, int) from public, anon, authenticated;
grant execute on function public.svc_ondemand_next_v1(uuid, text, int) to service_role;
comment on function public.svc_ondemand_next_v1(uuid, text, int) is 'CF-247 s1569: the engine''s next courses after the run cursor, with their bound page and stored capture (service role).';

create or replace function public.svc_ondemand_heartbeat_v1(p_run uuid, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare r pipeline.ondemand_runs%rowtype := security.ondemand_run_auth_v1(p_run, p_token); h jsonb;
begin
  h := security.mdg_fence_heartbeat_v1(r.fence);
  update pipeline.ondemand_runs set fence = h->'fence' where id = p_run;
  return jsonb_build_object('renewed', h->'renewed', 'stale', h->'stale');
end $fn$;
revoke all on function public.svc_ondemand_heartbeat_v1(uuid, text) from public, anon, authenticated;
grant execute on function public.svc_ondemand_heartbeat_v1(uuid, text) to service_role;
comment on function public.svc_ondemand_heartbeat_v1(uuid, text) is 'CF-247 s1569: renew the run''s fee fence (stale claims withdrawn; their courses are then not written).';

create or replace function public.svc_ondemand_admit_v1(p_run uuid, p_token text, p_rows jsonb, p_cursor uuid, p_credits numeric, p_counts jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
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
end $fn$;
revoke all on function public.svc_ondemand_admit_v1(uuid, text, jsonb, uuid, numeric, jsonb) from public, anon, authenticated;
grant execute on function public.svc_ondemand_admit_v1(uuid, text, jsonb, uuid, numeric, jsonb) to service_role;
comment on function public.svc_ondemand_admit_v1(uuid, text, jsonb, uuid, numeric, jsonb) is 'CF-247 s1569: admit the engine''s rows through security.native_fee_admit_v1 with the run''s fence; record cursor, credits and counts.';

create or replace function public.svc_ondemand_finish_v1(p_run uuid, p_token text, p_more boolean, p_error text default null) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare r pipeline.ondemand_runs%rowtype := security.ondemand_run_auth_v1(p_run, p_token); v_rec jsonb; v_map jsonb; v_rel jsonb; v_close jsonb;
begin
  perform public.svc_mdg_dispatch_finish_v1(r.receipt_id, p_token, p_error is null, jsonb_build_object('more', p_more, 'error', p_error));
  if p_error is null and coalesce(p_more, false) and r.calls < r.max_calls and r.credits_used < r.credit_cap then  -- self-chaining, bounded by calls and credits
    v_rec := security.mdg_dispatch_prepare_v1('ondemand-engine:' || r.provider_id::text, 'ondemand:' || p_run::text, jsonb_build_object('run_id', p_run));
    if coalesce((v_rec->>'prepared')::boolean, false) then
      update pipeline.ondemand_runs set receipt_id = (v_rec->>'receipt_id')::uuid, calls = calls + 1 where id = p_run;
      perform pipeline.svc_pilot_submit_nonce('coverage-sweep', jsonb_build_object('mode', 'ondemand_engine', 'run_id', p_run, 'receipt_id', v_rec->>'receipt_id', 'token', v_rec->>'token'));
      return jsonb_build_object('chained', true, 'calls', r.calls + 1);
    end if;
  end if;
  select m.mapping into v_map from pipeline.uni_adapter_mapping_versions m where m.provider_id = r.provider_id and m.version = r.mapping_version;
  v_rel := security.mdg_fence_release_v1(r.fence, case when p_error is null then 'ondemand done' else 'ondemand failed' end);
  v_close := security.on_demand_close_v1(r.request_id);
  update pipeline.ondemand_runs set state = case when p_error is null then 'done' else 'failed' end, finished_at = now(), fence = null,
         parked_until = case when p_error is null then security.ondemand_next_window_v1(v_map) end,
         counts = counts || jsonb_build_object('stopped', case when p_error is not null then 'error: ' || left(p_error, 200) when coalesce(p_more, false) then
                    case when r.calls >= r.max_calls then 'call_cap' else 'credit_cap' end else 'all_courses_read' end, 'fence_release', v_rel, 'request_close', v_close)
   where id = p_run;
  return jsonb_build_object('chained', false, 'state', case when p_error is null then 'done' else 'failed' end);
end $fn$;
revoke all on function public.svc_ondemand_finish_v1(uuid, text, boolean, text) from public, anon, authenticated;
grant execute on function public.svc_ondemand_finish_v1(uuid, text, boolean, text) to service_role;
comment on function public.svc_ondemand_finish_v1(uuid, text, boolean, text) is 'CF-247 s1569: finish one engine call: chain the next while work, calls and credits remain; otherwise settle the fence, close the request and park the university.';


-- ===== PART E (s1572): crawl discovery (off) =====
-- CF-247 s1572 (S1-Build, 3 Dec 2026). OnDemand engine Stage 4e (Platform Admin direction 13:15 AEDT; admin ONDEMAND-ENGINE-DESIGN v0.3 §9 item 4e):
-- whole-site discovery by Firecrawl crawl, behind its own setting left off (ondemand.crawl_on = 0). Edge function ondemand-crawl (new, v1.0.0).
--
--   security.ondemand_crawl_start_v1(provider, reason, via): refused with HELD:CRAWL_OFF while ondemand.crawl_on is 0. Otherwise: the university's
--   qualified mapping gives the include paths (its course URL pattern); the page limit is ondemand.crawl_limit_factor (1.3) x active courses; the
--   whole limit is reserved as the worst case before the crawl starts (security.spend_reserve_v1 under an on-demand request with that credit cap: the
--   same metering as every fetch, C10 and L39); then one call to ondemand-crawl starts the crawl with a webhook.
--   The webhook (X-Firecrawl-Signature, HMAC-SHA256 with FIRECRAWL_WEBHOOK_SECRET, constant-time) stores each page through the capture-once path
--   (evidence/layer2/<country>/ondemand-crawl/<provider>/<crawl>/<sha256>.html.gz, a refused storage write is not recorded: C31) and records it with
--   public.svc_ondemand_crawl_page_v1; results expire on Firecrawl after 24 hours, so nothing is read from Firecrawl later. Parsing happens from
--   storage in the reader container (domain ondemand, s1571). public.svc_ondemand_crawl_finish_v1 settles the reservation at the credits reported.
-- No cron, job, dispatcher route or switch is turned on. Nothing dropped or deleted.

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'ondemand.crawl_on', 'OnDemand crawl discovery: on', 'Lets a person or Claude session start a whole-site Firecrawl crawl of one mapped university (discovery). Off until the Platform Admin approves it.',
   'number', to_jsonb(0), 0, 1, 'switch', 3472, 'Job sizes', 'security.ondemand_crawl_start_v1 (s1572)', 'CF-247 s1572 (OnDemand engine, Stage 4e); off'),
  ('pipeline', 'ondemand.crawl_limit_factor', 'OnDemand crawl: pages per active course', 'The crawl page limit is this many times the university''s active courses.',
   'number', to_jsonb(1.3), 1, 3, 'x courses', 3473, 'Job sizes', 'security.ondemand_crawl_start_v1 (s1572)', 'CF-247 s1572 (OnDemand engine, Stage 4e)')
on conflict do nothing;

insert into pipeline.pilot_nonce_functions (function_name) values ('ondemand-crawl') on conflict do nothing;

create table if not exists pipeline.ondemand_crawls (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references catalogue.providers(id),
  mapping_version int not null,
  request_id uuid,
  reservation_key text not null,
  include_paths text[] not null,
  page_limit int not null check (page_limit > 0),
  firecrawl_job_id text,
  state text not null check (state in ('starting', 'running', 'done', 'failed', 'refused')),
  refused text,
  pages_stored int not null default 0,
  pages_refused int not null default 0,
  credits_used numeric,
  reason text not null,
  requested_via text not null,
  created_at timestamptz not null default now(),
  finished_at timestamptz
);
comment on table pipeline.ondemand_crawls is 'CF-247 s1572: one whole-site Firecrawl crawl of a mapped university (discovery), its reservation, include paths, page limit and stored pages.';
alter table pipeline.ondemand_crawls enable row level security;
revoke all on table pipeline.ondemand_crawls from public, anon, authenticated;

create table if not exists pipeline.ondemand_crawl_pages (
  crawl_id uuid not null references pipeline.ondemand_crawls(id),
  url text not null,
  storage_path text not null,
  sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  stored_at timestamptz not null default now(),
  primary key (crawl_id, url)
);
comment on table pipeline.ondemand_crawl_pages is 'CF-247 s1572: each page a crawl delivered, stored once (capture-once evidence path) before anything reads it.';
alter table pipeline.ondemand_crawl_pages enable row level security;
revoke all on table pipeline.ondemand_crawl_pages from public, anon, authenticated;

create or replace function security.ondemand_crawl_start_v1(p_provider uuid, p_reason text, p_via text default 'claude_session') returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare v pipeline.uni_adapter_mapping_versions%rowtype; v_id uuid := gen_random_uuid(); v_n int; v_limit int; v_paths text[]; v_req jsonb; v_res jsonb; v_root text; v_why text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select * into v from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider and x.state in ('qualified', 'active') order by x.version desc limit 1;
  select count(*) into v_n from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active';
  v_limit := ceil(v_n * security.pipeline_num_v1('ondemand.crawl_limit_factor', 1.3))::int;
  v_paths := array[coalesce(substring(v.mapping->>'url_pattern' from '^[^/]+(/[^(\[\\]*)'), '/')];  -- the fixed path prefix of the course URL pattern
  v_root := 'https://' || split_part(coalesce(v.mapping->>'url_pattern', ''), '/', 1);
  v_root := replace(v_root, '\.', '.');
  v_why := case when security.pipeline_num_v1('ondemand.crawl_on', 0) < 1 then 'HELD:CRAWL_OFF'
                when v.provider_id is null then 'no qualified mapping'
                when v_limit < 1 then 'no active courses' end;
  if v_why is null then
    v_req := security.on_demand_open_v1(coalesce(p_via, 'claude_session'), btrim(p_reason), array[p_provider], jsonb_build_object('credit_cap', v_limit, 'crawl', v_id), null, array['firecrawl']);
    v_res := security.spend_reserve_v1('ondemand-crawl:' || v_id::text, v_limit, 'ondemand_crawl', p_provider, v_root, (v_req->>'id')::uuid, 'ondemand-crawl:' || v_id::text);
    if not coalesce((v_res->>'reserved')::boolean, false) then v_why := 'spend ' || coalesce(v_res->>'refusal', 'refused'); perform security.on_demand_close_v1((v_req->>'id')::uuid); end if;
  end if;
  insert into pipeline.ondemand_crawls (id, provider_id, mapping_version, request_id, reservation_key, include_paths, page_limit, state, refused, reason, requested_via, finished_at)
  values (v_id, p_provider, coalesce(v.version, 0), (v_req->>'id')::uuid, 'ondemand-crawl:' || v_id::text, v_paths, greatest(v_limit, 1),
          case when v_why is null then 'starting' else 'refused' end, v_why, btrim(p_reason), coalesce(p_via, 'claude_session'), case when v_why is not null then now() end);
  if v_why is not null then return jsonb_build_object('crawl_id', v_id, 'state', 'refused', 'refused', v_why); end if;
  perform pipeline.svc_pilot_submit_nonce('ondemand-crawl', jsonb_build_object('action', 'start', 'crawl_id', v_id, 'provider_id', p_provider, 'url', v_root, 'include_paths', to_jsonb(v_paths), 'limit', v_limit));
  return jsonb_build_object('crawl_id', v_id, 'state', 'starting', 'url', v_root, 'include_paths', to_jsonb(v_paths), 'limit', v_limit, 'reserved', v_limit);
end $fn$;
revoke all on function security.ondemand_crawl_start_v1(uuid, text, text) from public, anon, authenticated;
comment on function security.ondemand_crawl_start_v1(uuid, text, text) is 'CF-247 s1572: start one whole-site discovery crawl (off by ondemand.crawl_on); the whole page limit is reserved first.';

create or replace function public.svc_ondemand_crawl_started_v1(p_crawl uuid, p_job text, p_error text) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare r pipeline.ondemand_crawls%rowtype;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into r from pipeline.ondemand_crawls c where c.id = p_crawl and c.state = 'starting' for update;
  if r.id is null then return jsonb_build_object('ok', false); end if;
  if p_error is not null then
    perform security.spend_settle_v1(r.reservation_key, 0, 'crawl not started: ' || left(p_error, 150));
    perform security.on_demand_close_v1(r.request_id);
    update pipeline.ondemand_crawls set state = 'failed', refused = left(p_error, 200), finished_at = now() where id = p_crawl;
  else
    update pipeline.ondemand_crawls set state = 'running', firecrawl_job_id = left(p_job, 100) where id = p_crawl;
  end if;
  return jsonb_build_object('ok', true);
end $fn$;
revoke all on function public.svc_ondemand_crawl_started_v1(uuid, text, text) from public, anon, authenticated;
grant execute on function public.svc_ondemand_crawl_started_v1(uuid, text, text) to service_role;
comment on function public.svc_ondemand_crawl_started_v1(uuid, text, text) is 'CF-247 s1572: record a crawl''s Firecrawl job (or that it did not start: the reservation is settled at 0).';

create or replace function public.svc_ondemand_crawl_page_v1(p_job text, p_url text, p_storage_path text, p_sha256 text) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare r pipeline.ondemand_crawls%rowtype;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into r from pipeline.ondemand_crawls c where c.firecrawl_job_id = p_job and c.state = 'running';
  if r.id is null then return jsonb_build_object('ok', false, 'code', 'UNKNOWN_CRAWL'); end if;
  insert into pipeline.ondemand_crawl_pages (crawl_id, url, storage_path, sha256) values (r.id, left(p_url, 1000), p_storage_path, lower(p_sha256)) on conflict do nothing;
  update pipeline.ondemand_crawls set pages_stored = pages_stored + 1 where id = r.id;
  return jsonb_build_object('ok', true);
end $fn$;
revoke all on function public.svc_ondemand_crawl_page_v1(text, text, text, text) from public, anon, authenticated;
grant execute on function public.svc_ondemand_crawl_page_v1(text, text, text, text) to service_role;
comment on function public.svc_ondemand_crawl_page_v1(text, text, text, text) is 'CF-247 s1572: record one crawled page after it was stored (capture once).';

create or replace function public.svc_ondemand_crawl_finish_v1(p_job text, p_ok boolean, p_credits numeric, p_refused int) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare r pipeline.ondemand_crawls%rowtype;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into r from pipeline.ondemand_crawls c where c.firecrawl_job_id = p_job and c.state = 'running' for update;
  if r.id is null then return jsonb_build_object('ok', false, 'code', 'UNKNOWN_CRAWL'); end if;
  perform security.spend_settle_v1(r.reservation_key, p_credits, case when p_ok then 'crawl completed' else 'crawl failed' end);  -- null credits = unknown: stays reserved
  perform security.on_demand_close_v1(r.request_id);
  update pipeline.ondemand_crawls set state = case when p_ok then 'done' else 'failed' end, credits_used = p_credits, pages_refused = pages_refused + coalesce(p_refused, 0), finished_at = now() where id = r.id;
  return jsonb_build_object('ok', true);
end $fn$;
revoke all on function public.svc_ondemand_crawl_finish_v1(text, boolean, numeric, int) from public, anon, authenticated;
grant execute on function public.svc_ondemand_crawl_finish_v1(text, boolean, numeric, int) to service_role;
comment on function public.svc_ondemand_crawl_finish_v1(text, boolean, numeric, int) is 'CF-247 s1572: finish a crawl: settle its reservation at the credits Firecrawl reports (unknown stays reserved) and close its request.';

do $post$
begin
  if security.pipeline_num_v1('ondemand.crawl_on', 1) <> 0 then raise exception 's1572 post-check: crawl discovery is not off'; end if;
  raise notice 's1572 post-check: crawl discovery off; ondemand-crawl allow-listed for one-time nonces';
end $post$;


-- ===== PART T (s1573): Murdoch trial certificate =====
-- CF-247 s1573 (S1-Build, 3 Dec 2026). OnDemand engine Stage 4b trial gate (Platform Admin direction 13:15 AEDT: "Trial it on one university (Murdoch ...)
-- using a governed Run-now, at most 300 credits, through Stage 3 admission and consumer read-back. Then park the university until its next window").
-- One capability certificate, scoped to the trial and nothing else: country AU, lane ondemand, adapter mapping:v1 (Murdoch's qualified mapping, s1568),
-- scope provider:<Murdoch>, mode DETERMINISTIC_ONLY (no model call), action admit_fee only, valid for six hours from when this migration applies.
-- It switches nothing on by itself: a run still starts only when security.ondemand_run_start_v1 is called (Claude session, on-demand request with a
-- 300-credit cap). After the trial the run parks Murdoch until 1 July 2027 and the certificate expires; it is never renewed without the Platform Admin.
-- Nothing dropped or deleted.

insert into pipeline.country_lane_capability (country_id, semantic_lane, adapter_key, scope_key, mode, qualification_state, adapter_version, qualification_ref, approval_ref,
                                              allowed_source_classes, allowed_actions, valid_from, valid_until, revision, updated_at)
select k.id, 'ondemand', 'mapping:v1', 'provider:' || p.id::text, 'DETERMINISTIC_ONLY', 'QUALIFIED', 'mapping:v1',
       'pipeline.uni_adapter_mapping_versions (Murdoch, version 1): AU OnDemand pilot 3 Dec 13:25, 120 courses matched by CRICOS on page, Website API 25/25 fees',
       'Platform Admin direction 3 Dec 2026 13:15 AEDT, Stage 4b: one-university engine trial (Murdoch), at most 300 credits',
       array['official_course_page'], array['admit_fee'], now(), now() + interval '6 hours', 1, now()  -- fixed: the trial window
  from catalogue.providers p join ref.countries k on k.id = p.country_id
 where p.canonical_name = 'Murdoch University' and k.iso_alpha2 = 'AU'
   and exists (select 1 from pipeline.uni_adapter_mapping_versions v where v.provider_id = p.id and v.version = 1 and v.state = 'qualified')
   and not exists (select 1 from pipeline.country_lane_capability x where x.country_id = k.id and x.semantic_lane = 'ondemand' and x.adapter_key = 'mapping:v1'
                    and x.scope_key = 'provider:' || p.id::text);

do $post$
begin
  if (select count(*) from pipeline.country_lane_capability where semantic_lane = 'ondemand') > 1 then raise exception 's1573 post-check: more than the one trial certificate'; end if;
  raise notice 's1573 post-check: % trial certificate(s), valid until %', (select count(*) from pipeline.country_lane_capability where semantic_lane = 'ondemand'),
    (select max(valid_until) from pipeline.country_lane_capability where semantic_lane = 'ondemand');
end $post$;
