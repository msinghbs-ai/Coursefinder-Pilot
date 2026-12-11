-- CF-247 s1902: the field check ledger (item 6 of lane S1-Build-Admission, step 1).
-- APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 (in the S1-Build-Admission chat, 20:18 AEDT), under the 19:28 approval of the
-- engine role ("check the value, ask for proof, track what is missing"): "build a field check ledger as part of item 6: one row per course, field
-- and year, written on every check (last checked time, evidence id, outcome New / Changed / Same / Absent on page / Held with reason / No page,
-- value before and after, changed by engine, validator or Layer 4). The reader records 'no 2027 value on this page' per course and field so Absent
-- on page is provable. D74 re-confirmations update last checked. New table beside the data, frozen consumer API untouched, global with no
-- university settings. Add a report per university (checked, new, changed, same, absent, held, no page) on the Admin screen. Build first in item 6."
-- Generic engine and UI work (RULE 0.1): no university, course, address, pattern, amount, date or period wording.
--
-- 1. pipeline.field_check_ledger: one row per (course, field, reporting year), upserted on every check; beside the data (no catalogue or consumer
--    object is read into or changed). pipeline.field_check_fields lines up the engine's field names with Layer 4 field codes and the validator's
--    target tables (global rows only). pipeline.field_check_ledger_errors keeps any failure of the ledger writers, which never stop a check.
-- 2. Writers are triggers on the existing record tables, so every current and future writer is covered:
--    a. D74 row dispositions (statement trigger): ADMITTED -> new, or changed / same against the ledger's last value; FIELD_ALREADY_FILLED -> same
--       (a re-confirmation moves last checked); OFFICIAL_COURSE_BINDING_MISSING -> no page; any other reason -> held with that reason. Several rows
--       for one course and field in one batch roll up (admitted, then same, then held with every reason).
--    b. Validator outcomes on course rows: invalid -> held (VALIDATOR_<reason>); valid or anything else -> last checked only.
--    c. Layer 4 decisions on course items: approve / edit and approve -> new, changed or same by layer4; reject -> held LAYER4_REJECTED.
--    d. Reader results (fields_v1): the reader's year_presence record makes fees or intakes absent on page for each course bound to that page
--       (its fetch plan or its bound course page), with the years the page prints instead.
-- 3. Report: security.field_check_report_v1(since, field) per university: checked, new, changed, same, absent, held, no page, last checked; public
--    entry public.admin_field_check_report_v1 (Curator and above) for Layer 2/3 > Universities > Field checks. Window: field_check.report_window_hours.
-- 4. Seed: today's D74 dispositions (since midnight Melbourne), last check per course and field, so the report is not empty at release.
-- Replaces: nothing (no ledger existed; a re-confirmation used to leave no trace)
-- Retires: nothing
-- G1: no job (triggers on existing writes). G2: field_check.report_window_hours. G3: no consumer object read into or changed. No AI. Nothing
-- dropped or deleted. Functions are named field_check_* (not d74_*) so the D74 build and judgement keys are unchanged.

create table if not exists pipeline.field_check_fields (
  id serial primary key,
  source text not null check (source in ('validator', 'layer4')),
  match_table text not null,            -- validator: the outcome's target table; layer4: the review item's entity type
  match_field text,                     -- validator: the outcome's target field (null = no target field, '*' = any); layer4: the field code
  field text not null,                  -- the engine field name used by D74 batches and the ledger
  course_column text not null default 'course_id',
  year_column text,                     -- the target row's year column, when the field is per year
  unique (source, match_table, match_field)
);
comment on table pipeline.field_check_fields is
  'CF-247 s1902: lines up the engine''s field names (D74 batch fields) with validator target tables and Layer 4 field codes, for the field check ledger. Global rows only, never per university.';

insert into pipeline.field_check_fields(source, match_table, match_field, field, course_column, year_column) values
  ('validator', 'catalogue.course_fees', null, 'fees', 'course_id', 'fee_year'),
  ('validator', 'catalogue.course_intakes', null, 'intakes', 'course_id', 'intake_year'),
  ('validator', 'catalogue.course_intakes', 'application_deadline', 'deadline', 'course_id', 'intake_year'),
  ('validator', 'catalogue.course_english_requirements', null, 'english', 'course_id', null),
  ('validator', 'catalogue.course_links', '*', 'official_link', 'course_id', null),
  ('validator', 'catalogue.courses', 'course_url', 'official_link', 'id', null),
  ('validator', 'catalogue.course_entry_requirements', null, 'entry', 'course_id', null),
  ('layer4', 'course', 'official_course_url', 'official_link', 'course_id', null),
  ('layer4', 'course', 'course_description_first_read', 'description', 'course_id', null),
  ('layer4', 'course', 'course_entry_first_read', 'entry', 'course_id', null)
on conflict (source, match_table, match_field) do nothing;

create table if not exists pipeline.field_check_ledger (
  course_id uuid not null,
  field text not null,
  reporting_year integer not null,
  provider_id uuid,
  first_checked_at timestamptz not null default now(),
  last_checked_at timestamptz not null default now(),
  checks integer not null default 1,
  evidence_id uuid,
  outcome text not null check (outcome in ('new', 'changed', 'same', 'absent_on_page', 'held', 'no_page')),
  held_reasons text[],
  value_before jsonb,
  value_after jsonb,
  changed_by text not null check (changed_by in ('engine', 'validator', 'layer4')),
  source_kind text not null,            -- d74_batch, validator_outcome, layer4_decision, reader_result
  source_id text,
  detail jsonb not null default '{}'::jsonb,
  primary key (course_id, field, reporting_year)
);
comment on table pipeline.field_check_ledger is
  'CF-247 s1902 (Platform Admin approval 11 Dec 2026): one row per course, field and reporting year, written on every check by D74, the validator, Layer 4 and the reader: last checked, evidence, outcome (new, changed, same, absent_on_page, held, no_page), held reasons, value before and after, who changed it. Beside the data; never read by the consumer API.';
create index if not exists field_check_ledger_provider_checked_idx on pipeline.field_check_ledger (provider_id, last_checked_at desc);
create index if not exists field_check_ledger_checked_idx on pipeline.field_check_ledger (last_checked_at desc);

create table if not exists pipeline.field_check_ledger_errors (
  id bigserial primary key,
  at timestamptz not null default now(),
  source text not null,
  sqlstate text,
  message text
);
comment on table pipeline.field_check_ledger_errors is
  'CF-247 s1902: a failure of a field check ledger writer (the check itself is never stopped by the ledger). Read by security.field_check_report_v1 as writer_errors.';

alter table pipeline.field_check_fields enable row level security;
alter table pipeline.field_check_ledger enable row level security;
alter table pipeline.field_check_ledger_errors enable row level security;
revoke all on pipeline.field_check_fields, pipeline.field_check_ledger, pipeline.field_check_ledger_errors from anon, authenticated;

-- fresh course captures are found by their evidence when the reader records a result
create index if not exists university_fetch_plans_course_evidence_idx on pipeline.university_fetch_plans (evidence_id)
  where kind = 'course' and course_id is not null and evidence_id is not null;

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values ('pipeline', 'field_check.report_window_hours', 'Field checks: report window',
        'Layer 2/3 > Universities > Field checks counts the course fields checked within this many hours (the screen can ask for another window).',
        'number', to_jsonb(24), 1, 720, 'hours', 'Field check ledger', 'security.field_check_report_v1', 3920,
        'CF-247 s1902 (Platform Admin approval 11 Dec 2026, field check ledger)')
on conflict do nothing;

-- the one writer every source goes through: rows are rolled up per course, field and year, then upserted
create or replace function security.field_check_apply_v1(p_rows jsonb)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare v_n integer := 0; v_t integer := 0;
begin
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) = 0 then return 0; end if;
  with r as (
    select x.course_id, x.field, x.reporting_year, x.provider_id, x.evidence_id, x.outcome, x.held_reason, x.value_after, x.changed_by,
           x.source_kind, x.source_id, coalesce(x.detail, '{}'::jsonb) detail, coalesce(x.checked_at, now()) checked_at,
           case x.outcome when 'new' then 1 when 'same' then 2 when 'held' then 3 when 'absent_on_page' then 4 when 'no_page' then 5 else 6 end rk
      from jsonb_to_recordset(p_rows) x(course_id uuid, field text, reporting_year integer, provider_id uuid, evidence_id uuid, outcome text,
                                        held_reason text, value_after jsonb, changed_by text, source_kind text, source_id text, detail jsonb,
                                        checked_at timestamptz)
     where x.course_id is not null and x.field is not null and x.reporting_year is not null
       and x.outcome in ('new', 'same', 'held', 'absent_on_page', 'no_page')
       and x.changed_by in ('engine', 'validator', 'layer4') and x.source_kind is not null
  ), best as (
    select course_id, field, reporting_year, min(rk) rk from r group by 1, 2, 3
  ), g as (
    select r.course_id, r.field, r.reporting_year,
           (array_agg(r.provider_id order by r.checked_at desc) filter (where r.provider_id is not null))[1] provider_id,
           max(r.checked_at) checked_at,
           (array_agg(r.evidence_id order by r.checked_at desc) filter (where r.rk = b.rk and r.evidence_id is not null))[1] evidence_id,
           (array_agg(r.outcome) filter (where r.rk = b.rk))[1] outcome,
           array(select distinct h.held_reason from r h
                  where (h.course_id, h.field, h.reporting_year) = (r.course_id, r.field, r.reporting_year) and h.held_reason is not null
                  order by 1) reasons,
           case when count(*) filter (where r.rk = b.rk and r.rk <= 2 and r.value_after is not null) = 1
                then (array_agg(r.value_after) filter (where r.rk = b.rk and r.rk <= 2 and r.value_after is not null))[1]
                else (select jsonb_agg(v order by v::text) from (select distinct v.value_after v from r v
                        where (v.course_id, v.field, v.reporting_year) = (r.course_id, r.field, r.reporting_year)
                          and v.rk = b.rk and v.rk <= 2 and v.value_after is not null) q) end value_after,
           (array_agg(r.changed_by order by r.checked_at desc) filter (where r.rk = b.rk))[1] changed_by,
           (array_agg(r.source_kind order by r.checked_at desc) filter (where r.rk = b.rk))[1] source_kind,
           (array_agg(r.source_id order by r.checked_at desc) filter (where r.rk = b.rk))[1] source_id,
           (array_agg(r.detail order by r.checked_at desc) filter (where r.rk = b.rk))[1] detail,
           count(*) n_rows
      from r join best b using (course_id, field, reporting_year)
     group by r.course_id, r.field, r.reporting_year, b.rk
  )
  insert into pipeline.field_check_ledger as l (course_id, field, reporting_year, provider_id, first_checked_at, last_checked_at, checks, evidence_id,
                                                outcome, held_reasons, value_before, value_after, changed_by, source_kind, source_id, detail)
  select g.course_id, g.field, g.reporting_year, g.provider_id, g.checked_at, g.checked_at, 1, g.evidence_id,
         g.outcome, case when g.outcome = 'held' and cardinality(g.reasons) > 0 then g.reasons end, null, g.value_after, g.changed_by,
         g.source_kind, g.source_id, g.detail || jsonb_build_object('rows', g.n_rows)
    from g
   order by g.course_id, g.field, g.reporting_year  -- one lock order, so two writers never deadlock on the same rows
  on conflict (course_id, field, reporting_year) do update set
    provider_id = coalesce(excluded.provider_id, l.provider_id),
    last_checked_at = greatest(l.last_checked_at, excluded.last_checked_at),
    checks = l.checks + 1,
    evidence_id = coalesce(excluded.evidence_id, l.evidence_id),
    outcome = case when excluded.outcome = 'new' then
                     case when l.value_after is null then 'new' when l.value_after = excluded.value_after then 'same' else 'changed' end
                   else excluded.outcome end,
    held_reasons = excluded.held_reasons,
    value_before = l.value_after,
    value_after = case excluded.outcome when 'new' then coalesce(excluded.value_after, l.value_after)
                                        when 'same' then coalesce(l.value_after, excluded.value_after)
                                        else l.value_after end,
    changed_by = excluded.changed_by,
    source_kind = excluded.source_kind,
    source_id = excluded.source_id,
    detail = excluded.detail;
  get diagnostics v_n = row_count;
  return v_n;
end
$$;
comment on function security.field_check_apply_v1(jsonb) is
  'CF-247 s1902: the one writer of pipeline.field_check_ledger. Rolls rows up per course, field and year (new, then same, then held with every reason, then absent, then no page) and upserts them; a new value is new, changed or same against the ledger''s last value.';

-- touch: a check that confirms without a new outcome (validator valid) moves last checked on rows that exist
create or replace function security.field_check_touch_v1(p_rows jsonb)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare v_n integer := 0;
begin
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) = 0 then return 0; end if;
  update pipeline.field_check_ledger l
     set last_checked_at = greatest(l.last_checked_at, t.checked_at), checks = l.checks + t.n
    from (select x.course_id, x.field, x.reporting_year, max(coalesce(x.checked_at, now())) checked_at, count(*)::int n
            from jsonb_to_recordset(p_rows) x(course_id uuid, field text, reporting_year integer, checked_at timestamptz)
           where x.course_id is not null and x.field is not null and x.reporting_year is not null
           group by 1, 2, 3) t
   where l.course_id = t.course_id and l.field = t.field and l.reporting_year = t.reporting_year;
  get diagnostics v_n = row_count;
  return v_n;
end
$$;

create or replace function security.field_check_error_v1(p_source text, p_state text, p_message text)
returns void
language sql
security definer
set search_path = pg_catalog, public
as $$ insert into pipeline.field_check_ledger_errors(source, sqlstate, message) values (p_source, p_state, left(p_message, 2000)) $$;

-- a. D74 dispositions
create or replace function security.field_check_d74_tg_v1()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  begin
    perform security.field_check_apply_v1(coalesce((
      select jsonb_agg(jsonb_build_object(
               'course_id', n.course_id, 'field', b.field, 'reporting_year', b.reporting_year, 'provider_id', b.provider_id,
               'evidence_id', n.evidence_id,
               'outcome', case n.reason when 'ADMITTED' then 'new' when 'FIELD_ALREADY_FILLED' then 'same'
                                        when 'OFFICIAL_COURSE_BINDING_MISSING' then 'no_page' else 'held' end,
               'held_reason', case when n.reason not in ('ADMITTED', 'FIELD_ALREADY_FILLED', 'OFFICIAL_COURSE_BINDING_MISSING') then n.reason end,
               'value_after', case when n.reason in ('ADMITTED', 'FIELD_ALREADY_FILLED') then n.proposed_value end,
               'changed_by', 'engine', 'source_kind', 'd74_batch', 'source_id', b.id::text,
               'detail', jsonb_build_object('reason', n.reason, 'job_id', b.job_id, 'receipt_id', n.receipt_id)))
        from new_rows n join pipeline.d74_field_batches b on b.id = n.batch_id
       where n.course_id is not null and b.reporting_year is not null), '[]'::jsonb));
  exception when others then
    perform security.field_check_error_v1('d74_row_dispositions', sqlstate, sqlerrm);
  end;
  return null;
end
$$;
create or replace trigger field_check_d74 after insert on pipeline.d74_row_dispositions
  referencing new table as new_rows for each statement execute function security.field_check_d74_tg_v1();

-- b. validator outcomes: each mapped target table is looked up once per statement for its course (and year)
create or replace function security.field_check_validator_tg_v1()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare f record; v_rows jsonb; v_year integer := security.d74_reporting_year_v1();
begin
  begin
    for f in select distinct m.* from new_rows n
               join pipeline.field_check_fields m on m.source = 'validator' and m.match_table = n.target_table
                and (m.match_field = '*' or m.match_field is not distinct from n.target_field)
               join pg_catalog.pg_class c on c.oid = to_regclass(m.match_table)
              where n.target_row is not null loop
      execute format(
        'select coalesce(jsonb_agg(jsonb_build_object(''course_id'', t.%1$I, ''field'', $1, ''reporting_year'', %2$s, ''changed_by'', ''validator'',
                  ''source_kind'', ''validator_outcome'', ''source_id'', n.id::text, ''checked_at'', n.validated_at,
                  ''outcome'', case when n.state = ''invalid'' then ''held'' end,
                  ''held_reason'', case when n.state = ''invalid'' then ''VALIDATOR_'' || upper(coalesce(n.reason, ''INVALID'')) end,
                  ''detail'', jsonb_build_object(''state'', n.state, ''reason'', n.reason, ''area'', n.area, ''action'', n.action))), ''[]''::jsonb)
           from new_rows n join %3$s t on t.id::text = n.target_row
          where n.target_table = $2 and ($3 = ''*'' or n.target_field is not distinct from $3)',
        f.course_column, case when f.year_column is null then '$4' else format('coalesce(t.%I, $4)', f.year_column) end, to_regclass(f.match_table)::text)
        into v_rows using f.field, f.match_table, f.match_field, v_year;
      perform security.field_check_apply_v1(coalesce((select jsonb_agg(e) from jsonb_array_elements(v_rows) e where e->>'outcome' = 'held'), '[]'::jsonb));
      perform security.field_check_touch_v1(coalesce((select jsonb_agg(e) from jsonb_array_elements(v_rows) e where e->>'outcome' is null), '[]'::jsonb));
    end loop;
  exception when others then
    perform security.field_check_error_v1('pilot_write_outcomes', sqlstate, sqlerrm);
  end;
  return null;
end
$$;
create or replace trigger field_check_validator after insert on pipeline.pilot_write_outcomes
  referencing new table as new_rows for each statement execute function security.field_check_validator_tg_v1();

-- c. Layer 4 decisions on course items
create or replace function security.field_check_layer4_tg_v1()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare v_year integer := security.d74_reporting_year_v1();
begin
  begin
    perform security.field_check_apply_v1(coalesce((
      select jsonb_agg(jsonb_build_object(
               'course_id', i.entity_id, 'field', m.field, 'reporting_year', v_year, 'provider_id', c.provider_id,
               'evidence_id', coalesce(n.evidence_id, i.evidence_id),
               'outcome', case when n.action in ('approve', 'edit_and_approve') then 'new' else 'held' end,
               'held_reason', case when n.action not in ('approve', 'edit_and_approve') then 'LAYER4_' || upper(n.action) end,
               'value_after', case when n.action in ('approve', 'edit_and_approve') then coalesce(n.final_value, n.proposed_value, i.proposed_value) end,
               'changed_by', 'layer4', 'source_kind', 'layer4_decision', 'source_id', n.id::text, 'checked_at', n.created_at,
               'detail', jsonb_build_object('action', n.action, 'review_item_id', i.id, 'field_code', i.field_code)))
        from new_rows n
        join pipeline.layer4_review_items i on i.id = n.review_item_id
        join pipeline.field_check_fields m on m.source = 'layer4' and m.match_table = i.entity_type and m.match_field = i.field_code
        left join catalogue.courses c on c.id = i.entity_id
       where n.action is not null), '[]'::jsonb));
  exception when others then
    perform security.field_check_error_v1('layer4_decisions', sqlstate, sqlerrm);
  end;
  return null;
end
$$;
create or replace trigger field_check_layer4 after insert on pipeline.layer4_decisions
  referencing new table as new_rows for each statement execute function security.field_check_layer4_tg_v1();

-- d. the reader's own record: absent on page for each course bound to the page
create or replace function security.field_check_reader_tg_v1()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare yp jsonb := new.output->'year_presence'; v_year integer;
begin
  if yp is null or jsonb_typeof(yp) <> 'object' then return null; end if;
  if coalesce((yp->>'fees_absent')::boolean, false) = false and coalesce((yp->>'intakes_absent')::boolean, false) = false then return null; end if;
  begin
    v_year := (yp->>'target_year')::integer;
    perform security.field_check_apply_v1(coalesce((
      select jsonb_agg(jsonb_build_object(
               'course_id', k.course_id, 'field', f.field, 'reporting_year', v_year, 'provider_id', c.provider_id, 'evidence_id', new.evidence_id,
               'outcome', 'absent_on_page', 'changed_by', 'engine', 'source_kind', 'reader_result', 'source_id', new.job_id::text,
               'checked_at', new.recorded_at,
               'detail', jsonb_build_object('years_printed', f.years, 'reader_status', f.status, 'reader_build', new.reader_build,
                                            'prints', case when jsonb_array_length(f.years) = 0 then 'no year printed'
                                                           else 'prints ' || (select string_agg(y::text, ', ') from jsonb_array_elements_text(f.years) y) || ' only' end)))
        from (select distinct x.course_id from (
                select p.course_id from pipeline.university_fetch_plans p
                 where p.evidence_id = new.evidence_id and p.kind = 'course' and p.course_id is not null
                union
                select b.course_id from pipeline.coverage_course_pages b where b.evidence_id = new.evidence_id and b.status = 'bound') x) k
        cross join lateral (values ('fees', coalesce((yp->>'fees_absent')::boolean, false), coalesce(yp->'fee_years', '[]'::jsonb), new.output->>'fee_status'),
                                   ('intakes', coalesce((yp->>'intakes_absent')::boolean, false), coalesce(yp->'intake_years', '[]'::jsonb), new.output->>'intake_status'))
                           f(field, absent, years, status)
        left join catalogue.courses c on c.id = k.course_id
       where f.absent and v_year is not null), '[]'::jsonb));
  exception when others then
    perform security.field_check_error_v1('reader_job_results', sqlstate, sqlerrm);
  end;
  return null;
end
$$;
create or replace trigger field_check_reader after insert or update of output on pipeline.reader_job_results
  for each row when (new.route = 'fields_v1' and new.status = 'ok') execute function security.field_check_reader_tg_v1();

-- 3. the report per university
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
          from l group by 1)
  select jsonb_build_object(
    'as_at', now(), 'since', (select since from s), 'field', p_field,
    'fields', coalesce((select jsonb_agg(distinct f.field order by f.field) from pipeline.field_check_ledger f, s where f.last_checked_at >= s.since), '[]'::jsonb),
    'writer_errors', (select count(*) from pipeline.field_check_ledger_errors e, s where e.at >= s.since),
    'totals', (select jsonb_build_object('checked', coalesce(sum(checked), 0), 'new', coalesce(sum(new_), 0), 'changed', coalesce(sum(changed), 0),
                                         'same', coalesce(sum(same), 0), 'absent', coalesce(sum(absent), 0), 'held', coalesce(sum(held), 0),
                                         'no_page', coalesce(sum(no_page), 0), 'universities', count(*)) from u),
    'universities', coalesce((select jsonb_agg(jsonb_build_object(
        'provider_id', u.provider_id, 'university', coalesce(p.canonical_name, 'Unknown university'), 'courses', u.courses,
        'checked', u.checked, 'new', u.new_, 'changed', u.changed, 'same', u.same, 'absent', u.absent, 'held', u.held, 'no_page', u.no_page,
        'last_checked', u.last_checked) order by u.checked desc, p.canonical_name)
      from u left join catalogue.providers p on p.id = u.provider_id), '[]'::jsonb))
$$;
comment on function security.field_check_report_v1(timestamptz, text) is
  'CF-247 s1902: per university, the course fields checked since a time (default field_check.report_window_hours) and their last outcome: new, changed, same, absent on page, held, no page.';

create or replace function public.admin_field_check_report_v1(p_hours numeric default null, p_field text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare v_rank int := coalesce(security.current_role_rank(), 0);
begin
  if auth.uid() is null or v_rank < 3 then raise exception 'INVALID_INPUT: field checks need the Curator role or above' using errcode = '42501'; end if;
  if p_hours is not null and (p_hours < 1 or p_hours > 720) then raise exception 'INVALID_INPUT: hours must be 1 to 720'; end if;  -- fixed: the setting's own range
  return security.field_check_report_v1(case when p_hours is null then null else now() - make_interval(secs => (p_hours * 3600)::double precision) end, nullif(p_field, ''));
end
$$;
revoke all on function public.admin_field_check_report_v1(numeric, text) from public, anon;
grant execute on function public.admin_field_check_report_v1(numeric, text) to authenticated;
revoke all on function security.field_check_apply_v1(jsonb), security.field_check_touch_v1(jsonb), security.field_check_error_v1(text, text, text),
  security.field_check_report_v1(timestamptz, text) from public, anon, authenticated;

-- 4. seed: today's D74 dispositions, the last batch per course and field (its rows rolled up the same way)
do $$
declare v_from timestamptz := date_trunc('day', now() at time zone 'Australia/Melbourne') at time zone 'Australia/Melbourne'; v_n integer;
begin
  with d as (
    select n.course_id, b.field, b.reporting_year, b.provider_id, b.id batch_id, b.job_id, coalesce(b.completed_at, b.created_at) at_, n.evidence_id,
           n.reason, n.proposed_value, n.receipt_id
      from pipeline.d74_field_batches b join pipeline.d74_row_dispositions n on n.batch_id = b.id
     where b.created_at >= v_from and n.course_id is not null and b.reporting_year is not null
  ), last_b as (
    select distinct on (course_id, field, reporting_year) course_id, field, reporting_year, batch_id
      from d order by course_id, field, reporting_year, at_ desc, batch_id
  )
  select count(*) into v_n from (
    select security.field_check_apply_v1(jsonb_agg(jsonb_build_object(
             'course_id', d.course_id, 'field', d.field, 'reporting_year', d.reporting_year, 'provider_id', d.provider_id,
             'evidence_id', d.evidence_id, 'checked_at', d.at_,
             'outcome', case d.reason when 'ADMITTED' then 'new' when 'FIELD_ALREADY_FILLED' then 'same'
                                      when 'OFFICIAL_COURSE_BINDING_MISSING' then 'no_page' else 'held' end,
             'held_reason', case when d.reason not in ('ADMITTED', 'FIELD_ALREADY_FILLED', 'OFFICIAL_COURSE_BINDING_MISSING') then d.reason end,
             'value_after', case when d.reason in ('ADMITTED', 'FIELD_ALREADY_FILLED') then d.proposed_value end,
             'changed_by', 'engine', 'source_kind', 'd74_batch', 'source_id', d.batch_id::text,
             'detail', jsonb_build_object('reason', d.reason, 'job_id', d.job_id, 'receipt_id', d.receipt_id, 'seeded', true))))
      from d join last_b lb using (course_id, field, reporting_year, batch_id)
  ) q;
  -- the seed counts every batch of today as a check
  update pipeline.field_check_ledger l set checks = c.checks, first_checked_at = least(l.first_checked_at, c.first_at)
    from (select course_id, field, reporting_year, count(distinct batch_id)::int checks, min(coalesce(b.completed_at, b.created_at)) first_at
            from pipeline.d74_field_batches b join pipeline.d74_row_dispositions n on n.batch_id = b.id
           where b.created_at >= v_from and n.course_id is not null and b.reporting_year is not null
           group by 1, 2, 3) c
   where l.course_id = c.course_id and l.field = c.field and l.reporting_year = c.reporting_year;
end
$$;

-- self-test, rolled back: one course and field through new, same, changed, held and absent (a fresh random course id, so no real row is touched)
do $$
declare c uuid := gen_random_uuid(); r record;
begin
  begin
    perform security.field_check_apply_v1(jsonb_build_array(jsonb_build_object('course_id', c, 'field', 'fees', 'reporting_year', 2999, 'outcome', 'new',
      'value_after', jsonb_build_object('a', 1), 'changed_by', 'engine', 'source_kind', 'self_test')));
    select * into r from pipeline.field_check_ledger where course_id = c;
    if r.outcome <> 'new' or r.checks <> 1 then raise exception 'S1902_SELFTEST new: %', row_to_json(r); end if;
    perform security.field_check_apply_v1(jsonb_build_array(jsonb_build_object('course_id', c, 'field', 'fees', 'reporting_year', 2999, 'outcome', 'same',
      'value_after', jsonb_build_object('a', 9), 'changed_by', 'engine', 'source_kind', 'self_test')));
    select * into r from pipeline.field_check_ledger where course_id = c;
    if r.outcome <> 'same' or r.checks <> 2 or r.value_after <> jsonb_build_object('a', 1) then raise exception 'S1902_SELFTEST same: %', row_to_json(r); end if;
    perform security.field_check_apply_v1(jsonb_build_array(jsonb_build_object('course_id', c, 'field', 'fees', 'reporting_year', 2999, 'outcome', 'new',
      'value_after', jsonb_build_object('a', 2), 'changed_by', 'layer4', 'source_kind', 'self_test')));
    select * into r from pipeline.field_check_ledger where course_id = c;
    if r.outcome <> 'changed' or r.value_before <> jsonb_build_object('a', 1) or r.value_after <> jsonb_build_object('a', 2) or r.changed_by <> 'layer4'
      then raise exception 'S1902_SELFTEST changed: %', row_to_json(r); end if;
    perform security.field_check_apply_v1(jsonb_build_array(
      jsonb_build_object('course_id', c, 'field', 'fees', 'reporting_year', 2999, 'outcome', 'held', 'held_reason', 'B', 'changed_by', 'engine', 'source_kind', 'self_test'),
      jsonb_build_object('course_id', c, 'field', 'fees', 'reporting_year', 2999, 'outcome', 'held', 'held_reason', 'A', 'changed_by', 'engine', 'source_kind', 'self_test'),
      jsonb_build_object('course_id', c, 'field', 'fees', 'reporting_year', 2999, 'outcome', 'no_page', 'changed_by', 'engine', 'source_kind', 'self_test')));
    select * into r from pipeline.field_check_ledger where course_id = c;
    if r.outcome <> 'held' or r.held_reasons <> array['A', 'B'] or r.value_after <> jsonb_build_object('a', 2) then raise exception 'S1902_SELFTEST held: %', row_to_json(r); end if;
    perform security.field_check_apply_v1(jsonb_build_array(jsonb_build_object('course_id', c, 'field', 'fees', 'reporting_year', 2999, 'outcome', 'absent_on_page',
      'changed_by', 'engine', 'source_kind', 'self_test')));
    perform security.field_check_touch_v1(jsonb_build_array(jsonb_build_object('course_id', c, 'field', 'fees', 'reporting_year', 2999)));
    select * into r from pipeline.field_check_ledger where course_id = c;
    if r.outcome <> 'absent_on_page' or r.checks <> 6 or r.held_reasons is not null then raise exception 'S1902_SELFTEST absent: %', row_to_json(r); end if;
    raise exception using errcode = 'P0001', message = 'S1902_SELFTEST_ROLLBACK';
  exception when raise_exception then
    if sqlerrm <> 'S1902_SELFTEST_ROLLBACK' then raise; end if;
  end;
  raise notice 'CF-247 s1902 self-test passed (rolled back)';
end
$$;
