-- CF-247 s1904: field contracts, relationships and gap requests (item 6 of lane S1-Build-Admission, step 3: the engine role).
-- APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 (S1-Build-Admission chat) at 19:28 AEDT: "build the engine role in the v7.2
-- flow section 'Engine role: check the value, ask for proof, track what is missing' (field contracts, proof, relationships, gap requests to
-- UniFinder) as global capabilities driven by configuration, after PR 1 to PR 5". Section text: project doc claude/engine-role-2026-12-11.md
-- (COORD-S1 22:14). Design posted in the lane mailbox at 22:22 before building.
-- Generic engine work: no university, course, address, pattern, amount, date or period wording. Every contract, relationship and ask is a row.
--
-- 1. pipeline.field_contracts: one row per field, part and rule (number_range, ref_member, year_equals, date_in_year, scale_range, required,
--    course_bound). security.field_contract_check_v1(field, value, year, course) returns every breach as CONTRACT_<RULE>_<PART>. Global rows only.
--    ref.fee_periods: the allowed fee periods, filled from the periods the catalogue already holds (no list typed here).
-- 2. Where it runs (step 1 of 2): every value the field check ledger records as new, changed or same is checked; a breach opens a gap request.
--    It does not refuse a write yet: refusing inside D74 changes the D74 batch functions (and so the D74 build key) and is proposed separately.
-- 3. pipeline.field_gap_requests: one request per course, field and year while the ledger says held or no page (or a contract breaks), closed
--    when a later check says new, changed, same or absent on page. Each says what to bring, from pipeline.field_gap_asks (held reason -> ask).
--    Read by security.field_gap_requests_v1(provider) for that university's UniFinder lane; counted per university in the Field checks report.
-- 4. Seed: an open request for every ledger row that is held or no page now.
-- Replaces: security.field_check_report_v1 and public.admin_field_check_report_v1 bodies (CF-247 s1902; same signatures, adds open requests and
--   contract breaches)
-- Retires: nothing
-- G1: no job (a trigger on the ledger). G2: no operational number. G3: no consumer object read into or changed. No AI. Nothing dropped or deleted.
-- Functions are named field_* (not d74_*) so the D74 build and judgement keys are unchanged.

create table if not exists ref.fee_periods (
  code text primary key,
  label text,
  created_at timestamptz not null default now()
);
comment on table ref.fee_periods is 'CF-247 s1904: the allowed fee periods (fee basis codes) for the fees contract. Filled at release from the periods the catalogue already holds; a new period is a row added here, never a list in code.';
alter table ref.fee_periods enable row level security;
revoke all on ref.fee_periods from anon, authenticated;
insert into ref.fee_periods(code, label)
select distinct f.basis, replace(f.basis, '_', ' ') from catalogue.course_fees f where nullif(f.basis, '') is not null
on conflict (code) do nothing;

create table if not exists pipeline.field_contracts (
  id serial primary key,
  field text not null,
  part text not null,                   -- a key of the value (or of each element when the value is a list); '*' for the whole value
  rule text not null check (rule in ('number_range', 'ref_member', 'year_equals', 'date_in_year', 'scale_range', 'required', 'course_bound')),
  params jsonb not null default '{}'::jsonb,
  active boolean not null default true,
  note text,
  unique (field, part, rule)
);
comment on table pipeline.field_contracts is 'CF-247 s1904 (engine role, field contracts and relationships): one row per field, part and rule that a value must keep before it is trusted; checked by security.field_contract_check_v1. Global rows only, never per university.';
alter table pipeline.field_contracts enable row level security;
revoke all on pipeline.field_contracts from anon, authenticated;

insert into pipeline.field_contracts(field, part, rule, params, note) values
  ('fees', 'amount', 'required', '{}', 'one amount'),
  ('fees', 'amount', 'number_range', '{"min_exclusive": 0}', 'a positive number'),
  ('fees', 'currency_code', 'ref_member', '{"table": "ref.currencies", "column": "code"}', 'an ISO currency from the reference table'),
  ('fees', 'basis', 'ref_member', '{"table": "ref.fee_periods", "column": "code"}', 'a period from the allowed list'),
  ('fees', 'fee_year', 'year_equals', '{}', 'the reporting year'),
  ('fees', '*', 'course_bound', '{}', 'the course is active and bound to its official page'),
  ('intakes', 'start_date', 'date_in_year', '{"year_part": "intake_year"}', 'the start date falls in its intake year'),
  ('intakes', 'intake_year', 'year_equals', '{}', 'the reporting year'),
  ('intakes', '*', 'course_bound', '{}', 'the course is active and bound to its official page'),
  ('english', 'overall_score', 'required', '{}', 'an overall score'),
  ('english', 'overall_score', 'scale_range', '{"test_part": "test_code", "default_test_from": "english_field_default"}', 'within the test''s scale'),
  ('english', 'component_scores', 'scale_range', '{"test_part": "test_code", "default_test_from": "english_field_default"}', 'each band within the test''s scale'),
  ('english', '*', 'course_bound', '{}', 'the course is active and bound to its official page')
on conflict (field, part, rule) do nothing;

-- the English field (D74 'english') carries no test code in its value: it is the IELTS reader's field. Its default test is a setting row, not code.
insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
select 'pipeline', 'field_contract.english_default_test', 'Field contracts: test of the English field',
       'The ref.english_tests code whose score scale checks values of the D74 English field when the value names no test.',
       'text', to_jsonb(t.code), null, null, 'test code', 'Field check ledger', 'security.field_contract_check_v1', 3921,
       'CF-247 s1904 (Platform Admin approval 11 Dec 2026 19:28, field contracts)'
  from ref.english_tests t where t.code = (select min(code) from ref.english_tests where code ilike 'ielts')
on conflict do nothing;

create table if not exists pipeline.field_gap_asks (
  reason_like text primary key,         -- a LIKE pattern over the held reason
  ask text not null,
  sort integer not null default 100
);
comment on table pipeline.field_gap_asks is 'CF-247 s1904 (engine role, gap requests): what a UniFinder lane must bring for a held reason (held reason pattern -> ask). Global rows; the first matching row by sort wins.';
alter table pipeline.field_gap_asks enable row level security;
revoke all on pipeline.field_gap_asks from anon, authenticated;
insert into pipeline.field_gap_asks(reason_like, ask, sort) values
  ('NO_PAGE', 'the course''s own current page (official link)', 10),
  ('OFFICIAL_COURSE_BINDING_MISSING', 'the course''s own current page (official link)', 10),
  ('LINK\_%', 'the course''s own current page (official link)', 20),
  ('IDENTITY_UNPROVED', 'a page that prints the course''s own CRICOS code or course code', 20),
  ('TARGET_YEAR_UNPROVED', 'the line on the page that names the year', 30),
  ('INTERNATIONAL_VIEW_UNPROVED', 'the international view of the page (its audience quote)', 30),
  ('DOMESTIC_VIEW_SELECTED', 'the international view of the page (its audience quote)', 30),
  ('QUOTE_NOT_ON_PAGE', 'a fresh capture of the page', 40),
  ('SOURCE_CHANGED%', 'a fresh capture of the page', 40),
  ('IELTS\_%', 'the full English block of the page (overall and every band)', 50),
  ('ELR\_%', 'the full English block of the page (overall and every band)', 50),
  ('TEST\_%', 'the full English block of the page (overall and every band)', 50),
  ('FEE\_%', 'the fee line with its period and year', 50),
  ('AUD\_%', 'the fee line with its period and year', 50),
  ('NATIVE_FEE%', 'the fee line with its period and year', 50),
  ('RULE_B\_%', 'the start period and its date in the university''s calendar', 50),
  ('CAMPUS_UNPROVED', 'the campus line of the intake', 50),
  ('CONTRACT\_%', 'a value that keeps its field contract (see the reason)', 60),
  ('VALIDATOR\_%', 'a value the validator accepts (see the reason)', 60),
  ('LAYER4\_%', 'the Layer 4 decision (see the reason)', 60),
  ('%', 'look at the reason', 1000)
on conflict (reason_like) do nothing;

create table if not exists pipeline.field_gap_requests (
  course_id uuid not null,
  field text not null,
  reporting_year integer not null,
  provider_id uuid,
  state text not null check (state in ('open', 'closed')),
  reasons text[] not null default '{}',
  ask text not null,
  evidence_id uuid,
  opened_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  times_seen integer not null default 1,
  closed_at timestamptz,
  closed_by text,                       -- the ledger outcome that closed it
  primary key (course_id, field, reporting_year)
);
comment on table pipeline.field_gap_requests is 'CF-247 s1904 (engine role, gap requests to UniFinder): one request per course, field and year while the field check ledger says held or no page, or a field contract breaks; closed when a later check says new, changed, same or absent on page. Says what to bring (pipeline.field_gap_asks).';
create index if not exists field_gap_requests_provider_open_idx on pipeline.field_gap_requests (provider_id) where state = 'open';
alter table pipeline.field_gap_requests enable row level security;
revoke all on pipeline.field_gap_requests from anon, authenticated;

-- 1. the contract check
create or replace function security.field_contract_check_v1(p_field text, p_value jsonb, p_year integer, p_course uuid default null)
returns text[]
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare c record; el jsonb; v jsonb; out text[] := '{}'; ok boolean; s jsonb; t text; k text; n numeric;
begin
  if p_value is null then return out; end if;
  for c in select * from pipeline.field_contracts where field = p_field and active order by id loop
    if c.rule = 'course_bound' then
      if p_course is not null and not exists (
           select 1 from catalogue.courses x join pipeline.coverage_course_pages b on b.course_id = x.id and b.status = 'bound'
            where x.id = p_course and x.lifecycle_status = coalesce(c.params->>'lifecycle_status', 'active')) then
        out := out || ('CONTRACT_COURSE_BOUND');
      end if;
      continue;
    end if;
    for el in select e from jsonb_array_elements(case when jsonb_typeof(p_value) = 'array' then p_value else jsonb_build_array(p_value) end) e loop
      v := case when c.part = '*' then el when jsonb_typeof(el) = 'object' then el->c.part end;
      ok := true;
      if c.rule = 'required' then
        ok := v is not null and v <> 'null'::jsonb and coalesce(v #>> '{}', '') <> '';
      elsif v is null or v = 'null'::jsonb then
        continue;                         -- an absent part is the 'required' rule's concern
      elsif c.rule = 'number_range' then
        ok := jsonb_typeof(v) = 'number'
              and (c.params->>'min_exclusive' is null or (v #>> '{}')::numeric > (c.params->>'min_exclusive')::numeric)
              and (c.params->>'min' is null or (v #>> '{}')::numeric >= (c.params->>'min')::numeric)
              and (c.params->>'max' is null or (v #>> '{}')::numeric <= (c.params->>'max')::numeric);
      elsif c.rule = 'ref_member' then
        if to_regclass(c.params->>'table') is null then continue; end if;
        execute format('select exists (select 1 from %s r where r.%I::text = $1)', to_regclass(c.params->>'table')::text, c.params->>'column')
          into ok using (v #>> '{}');
      elsif c.rule = 'year_equals' then
        ok := (v #>> '{}') ~ '^[0-9]{4}$' and (v #>> '{}')::integer = p_year;
      elsif c.rule = 'date_in_year' then
        ok := (v #>> '{}') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
              and substr(v #>> '{}', 1, 4)::integer = coalesce(nullif(el->>(c.params->>'year_part'), '')::integer, p_year);
      elsif c.rule = 'scale_range' then
        t := coalesce(el->>(c.params->>'test_part'),
                      case when c.params->>'default_test_from' = 'english_field_default' then security.toolset_setting('pipeline', 'field_contract.english_default_test') #>> '{}' end);
        select score_scale into s from ref.english_tests where code = t;
        if s is null or not (s ? 'max') then continue; end if;  -- a test with no scale in the reference table is not checked (and not refused)
        for k, n in select key, (value #>> '{}')::numeric from jsonb_each(case when jsonb_typeof(v) = 'object' then v else jsonb_build_object('overall', v) end)
                     where jsonb_typeof(value) = 'number' loop
          if n < (s->>'min')::numeric or n > (s->>'max')::numeric then ok := false; end if;
        end loop;
      end if;
      if not coalesce(ok, false) then out := out || ('CONTRACT_' || upper(c.rule) || '_' || upper(replace(c.part, '*', 'VALUE'))); end if;
    end loop;
  end loop;
  return array(select distinct x from unnest(out) x order by 1);
end
$$;
comment on function security.field_contract_check_v1(text, jsonb, integer, uuid) is
  'CF-247 s1904: checks a value against the rows of pipeline.field_contracts for its field (each element of a list on its own) and returns every breach as CONTRACT_<RULE>_<PART>. Generic; every rule, table and range is a row.';

-- 2 and 3. after every ledger write: contracts, then the gap requests
create or replace function security.field_gap_followup_tg_v1()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  begin
    with c as (
      select n.*, case when n.outcome in ('new', 'changed', 'same') then security.field_contract_check_v1(n.field, n.value_after, n.reporting_year, n.course_id) end breaches
        from new_rows n
    ), want as (
      select c.course_id, c.field, c.reporting_year, c.provider_id, c.evidence_id, c.last_checked_at,
             case when c.outcome = 'no_page' then array['NO_PAGE'] when c.outcome = 'held' then coalesce(c.held_reasons, array['HELD']) else c.breaches end reasons
        from c
       where c.outcome in ('held', 'no_page') or cardinality(coalesce(c.breaches, '{}')) > 0
    ), opened as (
      insert into pipeline.field_gap_requests as g (course_id, field, reporting_year, provider_id, state, reasons, ask, evidence_id, opened_at, last_seen_at)
      select w.course_id, w.field, w.reporting_year, w.provider_id, 'open', w.reasons,
             coalesce((select a.ask from pipeline.field_gap_asks a where w.reasons[1] like a.reason_like order by a.sort, a.reason_like limit 1), 'look at the reason'),
             w.evidence_id, w.last_checked_at, w.last_checked_at
        from want w
       order by w.course_id, w.field, w.reporting_year
      on conflict (course_id, field, reporting_year) do update set
        provider_id = coalesce(excluded.provider_id, g.provider_id), reasons = excluded.reasons, ask = excluded.ask,
        evidence_id = coalesce(excluded.evidence_id, g.evidence_id), last_seen_at = excluded.last_seen_at,
        times_seen = case when g.state = 'open' then g.times_seen + 1 else 1 end,
        opened_at = case when g.state = 'open' then g.opened_at else excluded.opened_at end,
        state = 'open', closed_at = null, closed_by = null
      returning 1
    )
    update pipeline.field_gap_requests g set state = 'closed', closed_at = c.last_checked_at, closed_by = c.outcome
      from c
     where g.course_id = c.course_id and g.field = c.field and g.reporting_year = c.reporting_year and g.state = 'open'
       and (c.outcome = 'absent_on_page' or (c.outcome in ('new', 'changed', 'same') and cardinality(coalesce(c.breaches, '{}')) = 0));
  exception when others then
    perform security.field_check_error_v1('field_gap_requests', sqlstate, sqlerrm);
  end;
  return null;
end
$$;
create or replace trigger field_gap_followup_ins after insert on pipeline.field_check_ledger
  referencing new table as new_rows for each statement execute function security.field_gap_followup_tg_v1();
create or replace trigger field_gap_followup_upd after update on pipeline.field_check_ledger
  referencing new table as new_rows for each statement execute function security.field_gap_followup_tg_v1();

-- what one university's UniFinder lane must bring
create or replace function security.field_gap_requests_v1(p_provider uuid, p_field text default null)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select jsonb_build_object('provider_id', p_provider, 'as_at', now(),
    'open', (select count(*) from pipeline.field_gap_requests g where g.provider_id = p_provider and g.state = 'open' and (p_field is null or g.field = p_field)),
    'by_ask', coalesce((select jsonb_agg(jsonb_build_object('ask', a.ask, 'field', a.field, 'requests', a.n) order by a.n desc)
                          from (select g.ask, g.field, count(*) n from pipeline.field_gap_requests g
                                 where g.provider_id = p_provider and g.state = 'open' and (p_field is null or g.field = p_field) group by 1, 2) a), '[]'::jsonb),
    'requests', coalesce((select jsonb_agg(jsonb_build_object('course_id', g.course_id, 'course_code', x.course_code, 'field', g.field,
                            'year', g.reporting_year, 'reasons', g.reasons, 'ask', g.ask, 'evidence_id', g.evidence_id, 'since', g.opened_at,
                            'times_seen', g.times_seen) order by g.field, x.course_code)
                            from pipeline.field_gap_requests g left join catalogue.courses x on x.id = g.course_id
                           where g.provider_id = p_provider and g.state = 'open' and (p_field is null or g.field = p_field)), '[]'::jsonb))
$$;
comment on function security.field_gap_requests_v1(uuid, text) is
  'CF-247 s1904: the open gap requests of one university (for its UniFinder lane): each course, field and year with its reasons and what to bring.';

-- the report per university: s1902 report plus open requests and contract breaches (live body md5-checked first)
do $$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.field_check_report_v1(timestamptz,text)'::regprocedure) <> 'ce9c40d1323716e2255e6c1600ae0782' then
    raise exception 's1904: security.field_check_report_v1 is not the expected live body (CF-247 s1902)';
  end if;
end
$$;
create or replace function security.field_check_report_v1(p_since timestamptz default null, p_field text default null)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  with s as (select coalesce(p_since, now() - make_interval(hours => greatest(1, least(
                      security.pipeline_num_v1('field_check.report_window_hours', 24)::integer, 720)))) since),  -- fixed: the setting's own range
  l as (select l.* from pipeline.field_check_ledger l, s where l.last_checked_at >= s.since and (p_field is null or l.field = p_field)),
  u as (select l.provider_id, count(*) checked, count(*) filter (where outcome = 'new') new_, count(*) filter (where outcome = 'changed') changed,
               count(*) filter (where outcome = 'same') same, count(*) filter (where outcome = 'absent_on_page') absent,
               count(*) filter (where outcome = 'held') held, count(*) filter (where outcome = 'no_page') no_page,
               count(distinct course_id) courses, max(last_checked_at) last_checked
          from l group by 1),
  g as (select g.provider_id, count(*) open_requests, count(*) filter (where exists (select 1 from unnest(g.reasons) r where r like 'CONTRACT\_%')) contract_breaches
          from pipeline.field_gap_requests g where g.state = 'open' and (p_field is null or g.field = p_field) group by 1)
  select jsonb_build_object(
    'as_at', now(), 'since', (select since from s), 'field', p_field,
    'fields', coalesce((select jsonb_agg(distinct f.field order by f.field) from pipeline.field_check_ledger f, s where f.last_checked_at >= s.since), '[]'::jsonb),
    'writer_errors', (select count(*) from pipeline.field_check_ledger_errors e, s where e.at >= s.since),
    'totals', (select jsonb_build_object('checked', coalesce(sum(u.checked), 0), 'new', coalesce(sum(u.new_), 0), 'changed', coalesce(sum(u.changed), 0),
                                         'same', coalesce(sum(u.same), 0), 'absent', coalesce(sum(u.absent), 0), 'held', coalesce(sum(u.held), 0),
                                         'no_page', coalesce(sum(u.no_page), 0), 'universities', count(*),
                                         'open_requests', (select coalesce(sum(open_requests), 0) from g),
                                         'contract_breaches', (select coalesce(sum(contract_breaches), 0) from g)) from u),
    'universities', coalesce((select jsonb_agg(jsonb_build_object(
        'provider_id', u.provider_id, 'university', coalesce(p.canonical_name, 'Unknown university'), 'courses', u.courses,
        'checked', u.checked, 'new', u.new_, 'changed', u.changed, 'same', u.same, 'absent', u.absent, 'held', u.held, 'no_page', u.no_page,
        'open_requests', coalesce(g.open_requests, 0), 'contract_breaches', coalesce(g.contract_breaches, 0),
        'last_checked', u.last_checked) order by u.checked desc, p.canonical_name)
      from u left join g using (provider_id) left join catalogue.providers p on p.id = u.provider_id), '[]'::jsonb))
$$;

revoke all on function security.field_contract_check_v1(text, jsonb, integer, uuid), security.field_gap_requests_v1(uuid, text) from public, anon, authenticated;

-- 4. seed: an open request for every course field the ledger holds as held or no page now
insert into pipeline.field_gap_requests (course_id, field, reporting_year, provider_id, state, reasons, ask, evidence_id, opened_at, last_seen_at)
select l.course_id, l.field, l.reporting_year, l.provider_id, 'open',
       case when l.outcome = 'no_page' then array['NO_PAGE'] else coalesce(l.held_reasons, array['HELD']) end,
       coalesce((select a.ask from pipeline.field_gap_asks a
                  where (case when l.outcome = 'no_page' then 'NO_PAGE' else coalesce(l.held_reasons[1], 'HELD') end) like a.reason_like
                  order by a.sort, a.reason_like limit 1), 'look at the reason'),
       l.evidence_id, l.last_checked_at, l.last_checked_at
  from pipeline.field_check_ledger l
 where l.outcome in ('held', 'no_page')
on conflict (course_id, field, reporting_year) do nothing;

-- self-test, rolled back: the fee and English contracts on good and bad values, and a request opened then closed through the ledger
do $$
declare y integer := 2999; cur text; c uuid := gen_random_uuid(); st text;
begin
  select code into cur from ref.currencies order by code limit 1;
  begin
    if cardinality(security.field_contract_check_v1('fees', jsonb_build_object('amount', 1000, 'currency_code', cur, 'basis', (select min(code) from ref.fee_periods), 'fee_year', y), y)) <> 0 then
      raise exception 'S1904_SELFTEST a good fee breaks: %', security.field_contract_check_v1('fees', jsonb_build_object('amount', 1000, 'currency_code', cur, 'basis', (select min(code) from ref.fee_periods), 'fee_year', y), y);
    end if;
    if not security.field_contract_check_v1('fees', jsonb_build_array(jsonb_build_object('amount', 'ten', 'currency_code', 'ZZZ', 'basis', 'never-a-period', 'fee_year', y - 1)), y)
           @> array['CONTRACT_NUMBER_RANGE_AMOUNT', 'CONTRACT_REF_MEMBER_CURRENCY_CODE', 'CONTRACT_REF_MEMBER_BASIS', 'CONTRACT_YEAR_EQUALS_FEE_YEAR'] then
      raise exception 'S1904_SELFTEST a bad fee passes';
    end if;
    if not security.field_contract_check_v1('intakes', jsonb_build_object('start_date', (y + 1)::text || '-02-01', 'intake_year', y), y) @> array['CONTRACT_DATE_IN_YEAR_START_DATE'] then
      raise exception 'S1904_SELFTEST an intake outside its year passes';
    end if;
    if exists (select 1 from ref.english_tests t where t.code = security.toolset_setting('pipeline', 'field_contract.english_default_test') #>> '{}' and t.score_scale ? 'max')
       and not security.field_contract_check_v1('english', jsonb_build_object('overall_score', 99, 'component_scores', jsonb_build_object('reading', 99)), y) @> array['CONTRACT_SCALE_RANGE_OVERALL_SCORE', 'CONTRACT_SCALE_RANGE_COMPONENT_SCORES'] then
      raise exception 'S1904_SELFTEST an English score outside the scale passes';
    end if;
    perform security.field_check_apply_v1(jsonb_build_array(jsonb_build_object('course_id', c, 'field', 'fees', 'reporting_year', y, 'outcome', 'held',
      'held_reason', 'TARGET_YEAR_UNPROVED', 'changed_by', 'engine', 'source_kind', 'self_test')));
    select state into st from pipeline.field_gap_requests where course_id = c;
    if st is distinct from 'open' or (select ask from pipeline.field_gap_requests where course_id = c) <> 'the line on the page that names the year' then
      raise exception 'S1904_SELFTEST the request did not open (%)', st;
    end if;
    perform security.field_check_apply_v1(jsonb_build_array(jsonb_build_object('course_id', c, 'field', 'fees', 'reporting_year', y, 'outcome', 'absent_on_page',
      'changed_by', 'engine', 'source_kind', 'self_test')));
    select state into st from pipeline.field_gap_requests where course_id = c;
    if st is distinct from 'closed' then raise exception 'S1904_SELFTEST the request did not close (%)', st; end if;
    raise exception using errcode = 'P0001', message = 'S1904_SELFTEST_ROLLBACK';
  exception when raise_exception then
    if sqlerrm <> 'S1904_SELFTEST_ROLLBACK' then raise; end if;
  end;
  raise notice 'CF-247 s1904 self-test passed (rolled back)';
end
$$;
