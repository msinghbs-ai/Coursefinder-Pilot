-- CF-247 s1620 (S2-Dev-B, 5 Dec 2026, Chat B; COORD-20261204-120 PR-C; rulings C36, C58 (COORD-20261205-062)): validator outcomes for pilot write receipts.
--   A pilot write receipt is a row in pipeline.admin_control_events with detail.contract = 'pilot_write_v1' (pack section 13, ruling C36), or an
--   older row with action = 'pilot_write_v1' (read as the contract). This adds the validator and its outcomes, beside the receipts:
--   (a) pipeline.pilot_write_validator_targets and pipeline.pilot_write_validator_routes: which live table and key a receipt names, and what each
--       table's writes must prove (configuration, not code). Routes match the stable action code (C36) or the write label.
--   (b) pipeline.pilot_write_outcomes: append-only history; the current outcome per receipt is pipeline.pilot_write_outcomes_latest_v1 (C58 (c)).
--       States: valid, invalid, cannot_validate (with the parts missing), recovered, superseded_by_newer_valid (plan section 3), needs_review
--       (a row the layer 1 plausibility checks flag, C58) and would_restore (s1621 recovery while switched off, D44). Latency recorded on each.
--   (c) security.pilot_write_validate_v1(event): C58, a write is valid only if all of these hold: the cited evidence exists with its sha256; the
--       source exists; the written row's course equals the receipt's course; the stored value equals the receipt's after value; the field's own
--       machine check passes where one exists; and, for a consumer-facing course field, an acknowledged refresh revision for the course after the
--       receipt plus read-back showing on both consumers (Website v3 and Zoho v3 through security.fee_readback_v2 / security.intake_readback_v1 for
--       fees and intakes; the stored Website v2 and Zoho items through security.sync_item_readback_v1, C49, for every course field).
--       Decision order: no resolvable target -> cannot_validate; a definite failure (evidence missing or its sha256 or path differs, source
--       missing, another course, value differs or row gone with no newer valid receipt) -> invalid (superseded_by_newer_valid where a newer receipt
--       on the row is valid; cannot_validate where a manual lock set after the receipt explains it); a required receipt part missing ->
--       cannot_validate naming every missing part; machine check failed -> invalid; machine check unavailable -> cannot_validate; plausibility flag
--       -> needs_review; refresh not acknowledged or a consumer not showing -> cannot_validate; else valid (recovered after an invalid).
--       A course that is not published on a consumer, or not in Zoho's countries, counts as nothing to show there (recorded).
--       It only reads live rows and calls the read-only read-back and check functions: no lock on live rows, no trigger on the receipts, nothing
--       quarantined or suspended; an invalid outcome changes no data.
--   (d) security.pilot_write_validate_batch_v1(limit): newest first. Read-back is slow (a fee read-back about 0.6 s), so a run spends at most
--       validator.consumer_readbacks_per_run of them; a receipt that needs one beyond that is left for the next run, never passed without it.
--   (e) security.pilot_write_outcomes_report_v1(since): by state, area, reason and missing part, latency percentiles; receipts without an outcome
--       are counted as not validated, never as an outcome.
--   (f) security.fee_plausibility_row_v1(fee): the four reasons of security.fee_plausibility_check_v1 (live md5 113fadd4642c4053578a4213038793b9,
--       read 5 Dec) for one fee, read only: that check raises and releases flags and keeps only a sample, so the validator never calls it (C61 (2)).
--       security.fee_plausibility_parity_v1(): every fee in a raised flag's sample must get that flag's reason from the row function.
--   States: C58 adds needs_review and would_restore to the five locked states of plan section 3 (COORD-20261205-075).
--   C61: descriptions and AER pass their machine check only through the receipt's Layer 4 item decided approved or edited_approved (read, never
--   re-run; their check functions refuse anything not pending). Missing receipt parts are cannot_validate, never invalid. Scholarships are
--   cannot_validate on read-back (missing consumer_readback) until a scholarship read-back exists.
-- Replaces: nothing (new objects only).
-- Retires: nothing.
-- No cron and no job. Execute owner-only (service identities are s1622). The read-back and check functions are only called, each checked against
-- its live md5 first. No existing function, reader, controller or pilot write path is changed. Nothing dropped or deleted. Consumer APIs untouched (G3).

do $pre$
begin
  if md5(pg_get_functiondef('security.fee_readback_v2(uuid)'::regprocedure)) <> 'efa700d3b797ac93ccf5911195a85353' then
    raise exception 's1620 pre-check: security.fee_readback_v2 is not the definition read on 4 Dec'; end if;
  if md5(pg_get_functiondef('security.intake_readback_v1(uuid)'::regprocedure)) <> '141bf61dac63cc2852f5d024e3cb4872' then
    raise exception 's1620 pre-check: security.intake_readback_v1 is not the definition read on 4 Dec'; end if;
  if md5(pg_get_functiondef('security.sync_item_readback_v1(uuid[])'::regprocedure)) <> '79a4ccdfef50fc8da5fe8653e5ef77e5' then
    raise exception 's1620 pre-check: security.sync_item_readback_v1 is not the definition read on 5 Dec'; end if;
  if md5(pg_get_functiondef('security.scholarship_publishability_for_v1(uuid[])'::regprocedure)) <> 'dc2d742d9e60ce00210da479c6ce1485' then
    raise exception 's1620 pre-check: security.scholarship_publishability_for_v1 is not the definition read on 5 Dec'; end if;
  if md5(pg_get_functiondef('security.fee_plausibility_check_v1()'::regprocedure)) <> '113fadd4642c4053578a4213038793b9' then
    raise exception 's1620 pre-check: security.fee_plausibility_check_v1 is not the definition the row check copies (5 Dec)'; end if;
  if to_regclass('pipeline.pilot_write_outcomes') is not null then
    raise exception 's1620 pre-check: pipeline.pilot_write_outcomes already exists'; end if;
end $pre$;

-- (a) targets and routes
create table pipeline.pilot_write_validator_targets (
  table_name text primary key check (table_name ~ '^[a-z_]+\.[a-z0-9_]+$'),
  id_column text not null,
  kind text not null check (kind in ('value', 'review', 'queue')),
  compare_keys text[],
  ignore_keys text[] not null default '{}',
  course_column text,
  consumer_scope text not null default 'none' check (consumer_scope in ('course', 'scholarship', 'none')),
  readback_fn regprocedure,
  machine_check text check (machine_check in ('scholarship_publishability', 'review_item_decided')),
  plausibility_entity text,
  lock_entity text,
  lock_entity_column text,
  lock_fields text[] not null default '{}',
  note text
);
comment on table pipeline.pilot_write_validator_targets is 'CF-247 s1620 (C58): live tables a pilot write receipt can name, for security.pilot_write_validate_v1. id_column is the key detail.row_id holds; compare_keys (null: every key of the receipt''s after value the row also has) less ignore_keys are compared; course_column is the row''s course (identity check); consumer_scope course needs an acknowledged refresh revision and the stored Website v2 and Zoho items showing, readback_fn adds the v3 read-back; machine_check names the field''s own check; plausibility_entity fees runs security.fee_plausibility_row_v1; lock_* map a row to pipeline.manual_locks. kind queue: a request row, not a value.';
alter table pipeline.pilot_write_validator_targets enable row level security;

create table pipeline.pilot_write_validator_routes (
  area text not null,
  write_like text not null,
  entity_kind text not null default '',
  table_name text not null references pipeline.pilot_write_validator_targets (table_name),
  note text,
  primary key (area, write_like, entity_kind)
);
comment on table pipeline.pilot_write_validator_routes is 'CF-247 s1620: for receipts that do not name their table: (area, write_like matched with LIKE against detail.write or the action, entity_kind or '''' for any) -> target table. The longest matching pattern wins.';
alter table pipeline.pilot_write_validator_routes enable row level security;

insert into pipeline.pilot_write_validator_targets (table_name, id_column, kind, compare_keys, ignore_keys, course_column, consumer_scope, readback_fn, machine_check, plausibility_entity,
                                                    lock_entity, lock_entity_column, lock_fields, note) values
  ('catalogue.course_fees', 'id', 'value', '{course_id,fee_year,audience,fee_type,amount,currency_code,basis,status,evidence_id,source_id}', '{}',
   'course_id', 'course', 'security.fee_readback_v2(uuid)'::regprocedure, null, 'fees', 'course', 'course_id', '{tuition}', 'fees; machine check = the v3 read-back'),
  ('catalogue.course_intakes', 'id', 'value', '{course_id,intake_year,intake_label,start_date,application_deadline,campus_id,status,evidence_id,source_id}', '{}',
   'course_id', 'course', 'security.intake_readback_v1(uuid)'::regprocedure, null, null, 'course', 'course_id', '{intakes}', 'intakes; machine check = the v3 read-back'),
  ('catalogue.course_english_requirements', 'id', 'value', '{course_id,english_test_id,overall_score,component_scores,score_grade,subtest_grades,status,evidence_id,source_id}', '{}',
   'course_id', 'course', null, null, null, 'course', 'course_id', '{english}', 'English requirements'),
  ('catalogue.course_entry_requirements', 'id', 'value', '{course_id,kind,audience,country_id,min_grade,min_value,grade_scale,min_entry_score,min_entry_score_basis,benchmark_band,quote,status,evidence_id}', '{}',
   'course_id', 'course', null, 'review_item_decided', null, null, null, '{}', 'academic entry requirements; machine check = the receipt''s Layer 4 item decided'),
  ('catalogue.course_links', 'id', 'value', '{course_id,link_type,url,audience,status,is_primary}', '{}',
   'course_id', 'course', null, null, null, 'course', 'course_id', '{official_url,course_url}', 'course links'),
  ('catalogue.courses', 'id', 'value', null, '{created_at,updated_at,last_verified_at}',
   'id', 'course', null, 'review_item_decided', null, 'course', 'id', '{}', 'course fields; a receipt naming a column in detail.field compares that column only; descriptions need the Layer 4 item decided'),
  ('scholarship.scholarships', 'id', 'value', null, '{created_at,updated_at}',
   null, 'scholarship', null, 'scholarship_publishability', null, 'scholarship', 'id', '{}', 'scholarship values and publication; no consumer read-back exists'),
  ('pipeline.layer4_review_items', 'id', 'review', '{entity_type,entity_id,field_code,evidence_id,proposed_value}', '{}',
   null, 'none', null, null, null, null, null, '{}', 'a review item a lane opened; its later status is a person''s decision and is not compared'),
  ('pipeline.coverage_course_pages', 'course_id', 'value', '{course_id,provider_id,url,status,basis}', '{}',
   'course_id', 'none', null, null, null, null, null, '{}', 'course page bindings (rebind)'),
  ('pipeline.sources', 'id', 'value', '{provider_id,country_id,source_type,url,label,status}', '{}',
   null, 'none', null, null, null, null, null, '{}', 'registered sources'),
  ('pipeline.fee_schedule_registrations', 'schedule_key', 'value', '{provider_cricos,url,fee_year,basis,fee_period,skip_vet,capture_only,state}', '{}',
   null, 'none', null, null, null, null, null, '{}', 'fee list registrations'),
  ('search.course_refresh_requests', 'id', 'queue', null, '{}', null, 'none', null, null, null, null, null, '{}', 'projection refresh requests are consumed by the refresh; not a value');

insert into pipeline.pilot_write_validator_routes (area, write_like, entity_kind, table_name, note) values
  ('fees', 'fee_list_row_apply', '', 'catalogue.course_fees', 'FI fee list rows'),
  ('fees', 'c42_%fee', '', 'catalogue.course_fees', 'C42 page and sweep fees'),
  ('fees', 'd40_fee_write', '', 'catalogue.course_fees', 'every fee write by its action code (C36), whatever its write label'),
  ('fees_intakes', 'c42_%intake', '', 'catalogue.course_intakes', 'C42 intakes'),
  ('fees_intakes', 'd40_intake_write', '', 'catalogue.course_intakes', 'every intake write by its action code (C36)'),
  ('links', 'course_link_%', '', 'catalogue.course_links', 'link changes'),
  ('links', 'course_url_set', '', 'catalogue.courses', 'course URL fills (row_id is the course)'),
  ('aer', 'entry_%', '', 'catalogue.course_entry_requirements', 'entry read admit, reject, exclude, value from quote'),
  ('aer', 'rule11_completion', '', 'catalogue.course_entry_requirements', 'rule 11 completing events'),
  ('coverage', 'rebind%', '', 'pipeline.coverage_course_pages', 'rebinds'),
  ('bindings', 'rebind%', '', 'pipeline.coverage_course_pages', 'rebinds (area bindings, 5 Dec)'),
  ('fees', 'layer4_%', '', 'pipeline.layer4_review_items', 'fee checks opened for a person'),
  ('fees', 'fee_list_qualify%', '', 'pipeline.fee_schedule_registrations', 'fee list qualification'),
  ('fees', 'fi_fee_list_qualify', '', 'pipeline.fee_schedule_registrations', 'fee list qualification (action)');

-- (b) outcomes, append-only
create table pipeline.pilot_write_outcomes (
  id bigint generated always as identity primary key,
  receipt_event_id bigint not null,
  state text not null check (state in ('valid', 'invalid', 'cannot_validate', 'recovered', 'superseded_by_newer_valid', 'needs_review', 'would_restore')),
  reason text not null,
  missing text[] not null default '{}',
  area text not null,
  action text not null,
  target_table text,
  target_row text,
  target_field text,
  compared_keys text[] not null default '{}',
  mismatched_keys text[] not null default '{}',
  expected jsonb,
  observed jsonb,
  evidence_check text not null default 'not_cited',
  checks jsonb not null default '{}',
  consumer jsonb,
  superseded_by_event_id bigint,
  prior_outcome_id bigint references pipeline.pilot_write_outcomes (id),
  receipt_at timestamptz,
  latency_ms bigint,
  check_ms integer,
  detail jsonb not null default '{}',
  validator_version text not null,
  validated_by text not null default session_user,
  validated_at timestamptz not null default now()
);
comment on table pipeline.pilot_write_outcomes is 'CF-247 s1620 (C58): validator outcomes for pilot write receipts (pipeline.admin_control_events, contract pilot_write_v1), append-only: one row per validation; the latest row per receipt is its current outcome (pipeline.pilot_write_outcomes_latest_v1). missing lists what a cannot_validate lacked; checks holds each C58 check; latency_ms is receipt to outcome, check_ms the validation itself. A receipt with no row here has not been validated; it is never an outcome.';
create index pilot_write_outcomes_receipt_idx on pipeline.pilot_write_outcomes (receipt_event_id, id desc);
create index pilot_write_outcomes_target_idx on pipeline.pilot_write_outcomes (target_table, target_row, receipt_event_id desc);
create index pilot_write_outcomes_state_idx on pipeline.pilot_write_outcomes (state, validated_at desc);
alter table pipeline.pilot_write_outcomes enable row level security;

create or replace function security.pilot_write_outcomes_append_only_v1()
 returns trigger
 language plpgsql
 set search_path to ''
as $function$
begin
  raise exception 'pipeline.pilot_write_outcomes is append-only (CF-247 s1620): a new validation adds a row';
end $function$;

create trigger pilot_write_outcomes_append_only before update or delete on pipeline.pilot_write_outcomes
  for each row execute function security.pilot_write_outcomes_append_only_v1();

create view pipeline.pilot_write_outcomes_latest_v1 with (security_invoker = true) as
  select distinct on (o.receipt_event_id) o.*
    from pipeline.pilot_write_outcomes o
   order by o.receipt_event_id, o.id desc;
comment on view pipeline.pilot_write_outcomes_latest_v1 is 'CF-247 s1620: the current (latest) validator outcome per pilot write receipt.';

-- (c) target resolution
create or replace function security.pilot_write_receipt_target_v1(p_detail jsonb, p_area text, p_action text)
 returns jsonb
 language plpgsql
 stable
 security definer
 set search_path to ''
as $function$
declare
  v_table text := nullif(p_detail->>'table', '');
  v_row text := coalesce(nullif(p_detail->>'row_id', ''), nullif(p_detail->>'entity_id', ''));
  v_field text := nullif(p_detail->>'field', '');
  v_entity text := case jsonb_typeof(p_detail->'entity') when 'string' then p_detail->>'entity' when 'object' then p_detail->'entity'->>'kind' end;
  v_write text := coalesce(nullif(p_detail->>'write', ''), p_action);
  t pipeline.pilot_write_validator_targets%rowtype;
begin
  if v_row is null and (p_detail->'after' is null or jsonb_typeof(p_detail->'after') = 'null') then
    return jsonb_build_object('reason', 'no_row_named', 'field', v_field);
  end if;
  if v_table is null and v_entity ~ '^[a-z_]+\.[a-z0-9_]+$'
     and exists (select 1 from pipeline.pilot_write_validator_targets x where x.table_name = v_entity) then
    v_table := v_entity;
  end if;
  if v_table is null then
    select r.table_name into v_table
      from pipeline.pilot_write_validator_routes r
     where r.area = p_area
       and (v_write like r.write_like or p_action like r.write_like)
       and (r.entity_kind = '' or r.entity_kind = coalesce(v_entity, ''))
     order by length(r.write_like) desc, (r.entity_kind = '') asc
     limit 1;
    if v_table is null then return jsonb_build_object('reason', 'no_route', 'row', v_row, 'field', v_field); end if;
  end if;
  select * into t from pipeline.pilot_write_validator_targets x where x.table_name = v_table;
  if t.table_name is null then return jsonb_build_object('reason', 'target_not_registered', 'table', v_table, 'row', v_row, 'field', v_field); end if;
  if v_row is null then return jsonb_build_object('reason', 'no_row_named', 'table', v_table, 'field', v_field); end if;
  return jsonb_build_object('table', t.table_name, 'row', v_row, 'field', v_field, 'kind', t.kind);
end $function$;

-- (f) fee plausibility for one row, read only (rules of security.fee_plausibility_check_v1, md5 113fadd4..., 5 Dec)
create or replace function security.fee_plausibility_row_v1(p_fee uuid)
 returns text[]
 language plpgsql
 stable
 security definer
 set search_path to ''
as $function$
declare
  v_ymin numeric := security.pipeline_num_v1('fees.guard_year_min', 1990); v_ymax numeric := security.pipeline_num_v1('fees.guard_year_max', 2040);
  v_old int := security.pipeline_num_v1('fees.guard_year_old_gap', 2)::int; v_ahead int := security.pipeline_num_v1('fees.guard_year_ahead', 3)::int;
  v_min_years numeric := security.pipeline_num_v1('fees.guard_total_min_years', 1.4); v_pct numeric := security.pipeline_num_v1('fees.guard_total_match_pct', 2);
  v_year int := extract(year from now() at time zone 'Australia/Melbourne')::int;  -- fixed: the platform's calendar year
  l catalogue.course_fees%rowtype; v_out text[] := '{}'; v_hold text; v_reg numeric; v_years numeric;
begin
  if security.pipeline_num_v1('fees.guard_on', 1) < 1 then return v_out; end if;
  select * into l from catalogue.course_fees f
   where f.id = p_fee and f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.audience = 'international';
  if l.id is null then return v_out; end if;
  if l.basis in ('annual', 'indicative_annual', 'total_indicative') and l.amount = trunc(l.amount) and l.amount between v_ymin and v_ymax then
    v_out := v_out || 'fee_amount_is_a_year'::text; end if;
  if l.notes like '%AI fee reader (%' then
    v_hold := security.fee_reader_hold_v1(l.course_id);
    if v_hold is not null and (v_hold like 'a fee check hold%'
         or exists (select 1 from pipeline.uni_adapter_exclusions e where e.course_id = l.course_id and e.field = 'fee' and e.active and e.set_at < l.created_at)) then
      v_out := v_out || 'fee_ai_on_held_course'::text; end if;
  end if;
  if l.fee_year is not null and (l.fee_year < v_year - v_old or l.fee_year > v_year + v_ahead) then
    v_out := v_out || 'fee_year_out_of_range'::text; end if;
  if l.basis in ('annual', 'indicative_annual') then
    select t.amount into v_reg from catalogue.course_fees t
     where t.course_id = l.course_id and t.fee_type = 'tuition' and t.basis = 'registered_total_course' and t.status = 'active'
     order by t.created_at desc limit 1;
    select case c.duration_unit when 'weeks' then c.duration_value / 52.0 when 'months' then c.duration_value / 12.0 when 'years' then c.duration_value end  -- fixed: calendar conversions
      into v_years from catalogue.courses c where c.id = l.course_id;
    if v_reg > 0 and abs(l.amount - v_reg) <= v_reg * v_pct / 100.0 and v_years >= v_min_years then
      v_out := v_out || 'fee_annual_equals_registered_total'::text; end if;
  end if;
  return v_out;
end $function$;

-- (f) parity: every fee in a raised flag's sample gets that flag's reason from the row function
create or replace function security.fee_plausibility_parity_v1()
 returns jsonb
 language sql
 stable
 security definer
 set search_path to ''
as $function$
  with s as (
    select f.reason_code, (x->>'fee')::uuid fee
      from pipeline.enrichment_flags f, jsonb_array_elements(case when jsonb_typeof(f.evidence->'sample') = 'array' then f.evidence->'sample' else '[]'::jsonb end) x
     where f.entity = 'fees' and f.entity_key = 'plausibility' and f.state = 'raised')
  select jsonb_build_object(
    'sampled', (select count(*) from s),
    'agree', (select count(*) from s where s.reason_code = any (security.fee_plausibility_row_v1(s.fee))),
    'disagree', (select coalesce(jsonb_agg(jsonb_build_object('reason', s.reason_code, 'fee', s.fee, 'row_reasons', to_jsonb(security.fee_plausibility_row_v1(s.fee)))), '[]'::jsonb)
                   from s where not (s.reason_code = any (security.fee_plausibility_row_v1(s.fee)))),
    'parity', not exists (select 1 from s where not (s.reason_code = any (security.fee_plausibility_row_v1(s.fee)))));
$function$;

-- (c) validate one receipt
create or replace function security.pilot_write_validate_v1(p_event bigint, p_depth integer default 0, p_consumer boolean default true)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  c_version constant text := 'pilot-write-validator-v2 (s1620, C58)';
  c_uuid constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
  v_t0 timestamptz := clock_timestamp();
  e pipeline.admin_control_events%rowtype;
  t pipeline.pilot_write_validator_targets%rowtype;
  p pipeline.pilot_write_outcomes%rowtype;
  o pipeline.pilot_write_outcomes%rowtype;
  tg jsonb; v_exp jsonb; v_obs jsonb; v_row jsonb; v_cons jsonb; v_checks jsonb := '{}'::jsonb; v_detail jsonb := '{}'::jsonb; v_n jsonb; v_x jsonb;
  v_state text; v_reason text; v_ev text := 'not_cited'; v_idtype text; v_fn text; v_ent text; v_course text; v_src text; v_rcourse text; v_ri text;
  v_keys text[] := '{}'; v_bad text[] := '{}'; v_missing text[] := '{}'; v_sup bigint; v_lock_at timestamptz; v_lock_field text; n record; v_ok boolean;
  w record;
begin
  if p_depth > 3 then return null; end if;  -- fixed: recursion guard for the superseded check (newer receipts of one row)
  perform pg_advisory_xact_lock(hashtext('cf247_s1620_pilot_write_validate'), (p_event % 2147483647)::int);  -- fixed: one validation of a receipt at a time
  select * into e from pipeline.admin_control_events x where x.id = p_event;
  if e.id is null then return jsonb_build_object('ok', false, 'code', 'NOT_FOUND', 'event', p_event); end if;
  if not (e.detail->>'contract' is not distinct from 'pilot_write_v1' or e.action = 'pilot_write_v1') then
    return jsonb_build_object('ok', false, 'code', 'NOT_A_RECEIPT', 'event', p_event);
  end if;
  select * into p from pipeline.pilot_write_outcomes x where x.receipt_event_id = p_event order by x.id desc limit 1;

  tg := security.pilot_write_receipt_target_v1(e.detail, e.area, e.action);
  v_exp := case when jsonb_typeof(e.detail->'after') = 'object' then e.detail->'after' end;
  v_src := nullif(e.detail->>'source_id', '');
  v_rcourse := nullif(e.detail->>'course_id', '');

  -- evidence the receipt cites (C58: exists with its sha256)
  if jsonb_typeof(e.detail->'evidence') = 'object' and coalesce(e.detail->'evidence'->>'id', '') ~ c_uuid then
    select case when a.id is null then 'missing'
                when coalesce(e.detail->'evidence'->>'sha256', '') = '' then 'no_sha256_cited'
                when a.content_hash is distinct from e.detail->'evidence'->>'sha256' then 'sha256_differs'
                when coalesce(e.detail->'evidence'->>'storage_path', '') <> '' and a.storage_path is distinct from e.detail->'evidence'->>'storage_path' then 'storage_path_differs'
                else 'matches' end
      into v_ev
      from (select 1) d left join pipeline.evidence_artifacts a on a.id = (e.detail->'evidence'->>'id')::uuid;
  elsif coalesce(e.detail->>'evidence_id', '') ~ c_uuid then
    select case when exists (select 1 from pipeline.evidence_artifacts a where a.id = (e.detail->>'evidence_id')::uuid) then 'no_sha256_cited' else 'missing' end into v_ev;
  end if;
  v_checks := v_checks || jsonb_build_object('evidence', v_ev);

  if tg ? 'reason' then
    v_state := 'cannot_validate'; v_reason := tg->>'reason';
  else
    select * into t from pipeline.pilot_write_validator_targets x where x.table_name = tg->>'table';
    if t.kind = 'queue' then
      v_state := 'cannot_validate'; v_reason := 'queue_request';
    elsif v_exp is null then
      v_state := 'cannot_validate'; v_reason := 'no_after_value';
    else
      select format_type(a.atttypid, a.atttypmod) into v_idtype
        from pg_attribute a where a.attrelid = t.table_name::regclass and a.attname = t.id_column and a.attnum > 0 and not a.attisdropped;
      if v_idtype is null then
        v_state := 'cannot_validate'; v_reason := 'id_column_missing';
      else
        begin
          execute format('select to_jsonb(x) from %s x where x.%I = $1::%s', t.table_name::regclass, t.id_column, v_idtype) into v_row using tg->>'row';
        exception when invalid_text_representation or datatype_mismatch then
          v_state := 'cannot_validate'; v_reason := 'row_id_not_valid';
        end;
      end if;
    end if;
  end if;

  if v_state is null then
    -- the keys compared: the named column alone when detail.field is one, else the target's keys the receipt carries
    if tg->>'field' is not null and v_exp ? (tg->>'field') and (v_row is null or v_row ? (tg->>'field')) then
      v_keys := array[tg->>'field'];
    else
      select coalesce(array_agg(k order by k), '{}') into v_keys
        from jsonb_object_keys(v_exp) k
       where (t.compare_keys is null or k = any (t.compare_keys))
         and not (k = any (t.ignore_keys))
         and (v_row is null or v_row ? k);
    end if;
    if v_row is not null then
      select coalesce(array_agg(k order by k), '{}') into v_bad from unnest(v_keys) k where (v_row->k) is distinct from (v_exp->k);
      v_obs := (select coalesce(jsonb_object_agg(k, v_row->k), '{}'::jsonb) from unnest(v_keys) k);
    end if;
    v_exp := (select coalesce(jsonb_object_agg(k, v_exp->k), '{}'::jsonb) from unnest(v_keys) k);

    -- C58 checks: source, course identity, evidence parts
    if v_src is null then v_missing := v_missing || 'source'::text;
    elsif v_src !~ c_uuid or not exists (select 1 from pipeline.sources s where s.id = v_src::uuid) then v_checks := v_checks || jsonb_build_object('source', 'missing');
    else v_checks := v_checks || jsonb_build_object('source', 'exists'); end if;
    if t.course_column is not null then
      v_course := coalesce(v_row->>t.course_column, case when t.course_column = t.id_column then tg->>'row' end);
      if v_rcourse is null then v_missing := v_missing || 'receipt_course'::text;
      elsif v_course is not null and v_course <> v_rcourse then v_checks := v_checks || jsonb_build_object('course', 'differs', 'row_course', v_course);
      else v_checks := v_checks || jsonb_build_object('course', case when v_course is null then 'row_gone' else 'matches' end); end if;
    end if;
    if v_ev = 'not_cited' then v_missing := v_missing || 'evidence'::text;
    elsif v_ev = 'no_sha256_cited' then v_missing := v_missing || 'evidence_sha256'::text; end if;

    -- definite failures first
    if v_ev in ('missing', 'sha256_differs', 'storage_path_differs') then
      v_state := 'invalid'; v_reason := 'evidence_' || v_ev;
    elsif v_checks->>'source' = 'missing' then
      v_state := 'invalid'; v_reason := 'source_missing';
    elsif v_checks->>'course' = 'differs' then
      v_state := 'invalid'; v_reason := 'course_differs';
    elsif cardinality(v_keys) = 0 and v_row is not null then
      v_state := 'cannot_validate'; v_reason := 'nothing_to_compare';
    elsif v_row is null or cardinality(v_bad) > 0 then
      -- a newer receipt for the same row whose latest outcome is valid or recovered
      for n in
        select x.id from pipeline.admin_control_events x
         where x.id > p_event
           and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')
           and (x.detail->>'row_id' = tg->>'row' or x.detail->>'entity_id' = tg->>'row'
                or (jsonb_typeof(x.detail->'superseded_row_ids') = 'array' and x.detail->'superseded_row_ids' ? (tg->>'row')))
         order by x.id desc
      loop
        select * into o from pipeline.pilot_write_outcomes y where y.receipt_event_id = n.id order by y.id desc limit 1;
        if o.id is null then
          v_n := security.pilot_write_validate_v1(n.id, p_depth + 1, false);
          select * into o from pipeline.pilot_write_outcomes y where y.receipt_event_id = n.id order by y.id desc limit 1;
        end if;
        if o.id is not null and o.state in ('valid', 'recovered') and o.target_table = t.table_name then v_sup := n.id; exit; end if;
        o := null;
      end loop;
      if v_sup is not null then
        v_state := 'superseded_by_newer_valid'; v_reason := 'newer_receipt_valid';
      else
        if t.lock_entity is not null then
          v_ent := coalesce(v_row->>t.lock_entity_column, e.detail->'after'->>t.lock_entity_column, case when t.lock_entity_column = t.id_column then tg->>'row' end);
          if v_ent ~ c_uuid then
            select l.set_at, l.field into v_lock_at, v_lock_field
              from pipeline.manual_locks l
             where l.entity = t.lock_entity and l.entity_id = v_ent::uuid
               and (l.field = any (t.lock_fields) or l.field = tg->>'field' or l.field = any (v_keys))
             order by l.set_at desc limit 1;
          end if;
        end if;
        if v_lock_at is not null and v_lock_at > e.created_at then
          v_state := 'cannot_validate'; v_reason := 'manual_lock_after_receipt';
        else
          v_state := 'invalid'; v_reason := case when v_row is null then 'row_missing' else 'value_differs' end;
        end if;
      end if;
    elsif cardinality(v_missing) > 0 then
      v_state := 'cannot_validate'; v_reason := 'receipt_incomplete';
    end if;
  end if;

  -- value proven: machine check, plausibility, consumers
  if v_state is null then
    if t.machine_check = 'scholarship_publishability' then
      select * into w from security.scholarship_publishability_for_v1(array[(tg->>'row')::uuid]) s limit 1;
      v_checks := v_checks || jsonb_build_object('machine_check', case when w.publishable then 'passed' else 'failed' end, 'machine_missing', to_jsonb(w.missing));
      if not coalesce(w.publishable, false) then v_state := 'invalid'; v_reason := 'machine_check_failed'; end if;
    elsif t.machine_check = 'review_item_decided' and (t.table_name <> 'catalogue.courses' or tg->>'field' = 'description' or v_keys = array['description']) then
      v_ri := coalesce(nullif(e.detail->>'review_item_id', ''), case when jsonb_typeof(e.detail->'review_item') = 'string' then e.detail->>'review_item' end);
      if v_ri is null or v_ri !~ c_uuid then
        v_checks := v_checks || jsonb_build_object('machine_check', 'no_review_item'); v_missing := v_missing || 'machine_check'::text;
        v_state := 'cannot_validate'; v_reason := 'machine_check_unavailable';
      else
        select jsonb_build_object('status', i.status) into v_x from pipeline.layer4_review_items i where i.id = v_ri::uuid;
        v_checks := v_checks || jsonb_build_object('machine_check', coalesce(v_x->>'status', 'item_missing'));
        if coalesce(v_x->>'status', '') not in ('approved', 'edited_approved') then
          if v_x is null or v_x->>'status' = 'pending' then
            v_missing := v_missing || 'machine_check'::text; v_state := 'cannot_validate'; v_reason := 'machine_check_unavailable';
          else
            v_state := 'invalid'; v_reason := 'machine_check_failed';
          end if;
        end if;
      end if;
    end if;
  end if;
  if v_state is null and t.plausibility_entity = 'fees' then
    v_x := to_jsonb(security.fee_plausibility_row_v1((tg->>'row')::uuid));
    v_checks := v_checks || jsonb_build_object('plausibility', v_x);
    if jsonb_array_length(v_x) > 0 then v_state := 'needs_review'; v_reason := 'plausibility_flag'; end if;
  end if;
  if v_state is null and t.consumer_scope = 'scholarship' then
    v_missing := v_missing || 'consumer_readback'::text; v_state := 'cannot_validate'; v_reason := 'readback_unavailable';
  end if;
  if v_state is null and t.consumer_scope = 'course' then
    if not exists (select 1 from pipeline.refresh_revisions r
                    where r.course_id = v_course::uuid and r.state = 'acknowledged' and r.acknowledged_at >= e.created_at) then
      v_checks := v_checks || jsonb_build_object('refresh', 'not_acknowledged');
      v_missing := v_missing || 'refresh_acknowledged'::text; v_state := 'cannot_validate'; v_reason := 'refresh_not_acknowledged';
    else
      v_checks := v_checks || jsonb_build_object('refresh', 'acknowledged');
      if not p_consumer then
        return jsonb_build_object('ok', true, 'deferred', true, 'event', p_event, 'reason', 'consumer_readback_budget');
      end if;
      select jsonb_build_object('website', s.website, 'zoho', s.zoho, 'website_stored_at', s.website_stored_at, 'zoho_stored_at', s.zoho_stored_at)
        into v_cons from security.sync_item_readback_v1(array[v_course::uuid]) s limit 1;
      v_ok := coalesce(v_cons->>'website', '') in ('showing', 'not_published') and coalesce(v_cons->>'zoho', '') in ('showing', 'not_in_scope');
      if t.readback_fn is not null then
        select format('%I.%I', ns.nspname, pr.proname) into v_fn from pg_proc pr join pg_namespace ns on ns.oid = pr.pronamespace where pr.oid = t.readback_fn;
        begin
          execute format('select %s($1::uuid)', v_fn) into v_x using tg->>'row';
        exception when others then
          v_x := jsonb_build_object('class', 'readback_error', 'sqlstate', sqlstate);
        end;
        v_cons := coalesce(v_cons, '{}'::jsonb) || jsonb_build_object('v3', v_x);
        v_ok := v_ok and (v_x->>'class' = 'showing' or v_x->>'reason' = 'course_not_served');
      end if;
      if not coalesce(v_ok, false) then
        v_missing := v_missing || 'consumer_showing'::text; v_state := 'cannot_validate'; v_reason := 'consumer_not_showing';
      end if;
    end if;
  end if;
  if v_state is null then
    v_state := case when p.state = 'invalid' then 'recovered' else 'valid' end;
    v_reason := case when p.state = 'invalid' then 'matches_after_invalid' else 'matches' end;
  end if;

  if v_lock_at is not null then v_detail := v_detail || jsonb_build_object('manual_lock', jsonb_build_object('field', v_lock_field, 'set_at', v_lock_at)); end if;
  if v_sup is not null then v_detail := v_detail || jsonb_build_object('superseded_by', v_sup); end if;

  insert into pipeline.pilot_write_outcomes (receipt_event_id, state, reason, missing, area, action, target_table, target_row, target_field, compared_keys, mismatched_keys,
                                             expected, observed, evidence_check, checks, consumer, superseded_by_event_id, prior_outcome_id, receipt_at, latency_ms, check_ms,
                                             detail, validator_version)
  values (p_event, v_state, v_reason, v_missing, e.area, e.action, coalesce(tg->>'table', t.table_name), tg->>'row', tg->>'field', v_keys, v_bad,
          case when v_state = 'cannot_validate' and v_reason in ('no_row_named', 'no_route', 'target_not_registered', 'queue_request', 'no_after_value', 'id_column_missing', 'row_id_not_valid') then null else v_exp end,
          v_obs, v_ev, v_checks, v_cons, v_sup, p.id, e.created_at,
          (extract(epoch from (now() - e.created_at)) * 1000)::bigint, (extract(epoch from (clock_timestamp() - v_t0)) * 1000)::int,
          v_detail, c_version)
  returning * into o;
  return jsonb_build_object('ok', true, 'outcome_id', o.id, 'event', p_event, 'state', o.state, 'reason', o.reason, 'missing', to_jsonb(o.missing),
                            'target_table', o.target_table, 'target_row', o.target_row, 'mismatched_keys', to_jsonb(o.mismatched_keys),
                            'evidence_check', o.evidence_check, 'checks', o.checks, 'consumer', o.consumer, 'latency_ms', o.latency_ms);
end $function$;

-- (d) batch: newest receipts first; read-back within the run's allowance, the rest left for the next run
create or replace function security.pilot_write_validate_batch_v1(p_limit integer default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_limit int := least(greatest(coalesce(p_limit, security.pipeline_num_v1('validator.batch_size', 200)::int), 1),
                       security.pipeline_num_v1('validator.batch_size_max', 2000)::int);
  v_days int := security.pipeline_num_v1('validator.lookback_days', 14)::int;
  v_hours int := security.pipeline_num_v1('validator.revalidate_hours', 24)::int;
  v_cons_left int := security.pipeline_num_v1('validator.consumer_readbacks_per_run', 40)::int;
  r record; v jsonb; v_counts jsonb := '{}'::jsonb; v_done int := 0; v_err int := 0; v_def int := 0; v_t0 timestamptz := clock_timestamp();
begin
  for r in
    select x.id from pipeline.admin_control_events x
     where x.created_at >= now() - make_interval(days => v_days)
       and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')
       and not exists (select 1 from pipeline.pilot_write_outcomes o where o.receipt_event_id = x.id and o.validated_at > now() - make_interval(hours => v_hours))
     order by x.id desc
     limit v_limit
  loop
    begin
      v := security.pilot_write_validate_v1(r.id, 0, v_cons_left > 0);
      if coalesce((v->>'deferred')::boolean, false) then
        v_def := v_def + 1;
      else
        v_done := v_done + 1;
        if jsonb_typeof(v->'consumer') = 'object' then v_cons_left := v_cons_left - 1; end if;
        v_counts := jsonb_set(v_counts, array[coalesce(v->>'state', 'skipped')], to_jsonb(coalesce((v_counts->>coalesce(v->>'state', 'skipped'))::int, 0) + 1));
      end if;
    exception when others then
      v_err := v_err + 1;
      insert into pipeline.pilot_write_outcomes (receipt_event_id, state, reason, area, action, detail, validator_version)
      select x.id, 'cannot_validate', 'validator_error', x.area, x.action, jsonb_build_object('sqlstate', sqlstate, 'message', left(sqlerrm, 300)), 'pilot-write-validator-v2 (s1620, C58)'
        from pipeline.admin_control_events x where x.id = r.id;
    end;
  end loop;
  return jsonb_build_object('ok', true, 'validated', v_done, 'deferred', v_def, 'errors', v_err, 'by_state', v_counts, 'limit', v_limit,
                            'ms', round(extract(epoch from clock_timestamp() - v_t0) * 1000));
end $function$;

-- (e) report
create or replace function security.pilot_write_outcomes_report_v1(p_since timestamptz default null)
 returns jsonb
 language sql
 volatile  -- fixed: reads outcomes written earlier in the caller's transaction (a stable read keeps the statement's first snapshot)
 security definer
 set search_path to ''
as $function$
  with rc as (
    select x.id, x.area, x.action from pipeline.admin_control_events x
     where x.created_at >= coalesce(p_since, now() - make_interval(days => security.pipeline_num_v1('validator.lookback_days', 14)::int))
       and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')
  ), lo as (
    select rc.id, rc.area, rc.action, l.state, l.reason, l.missing, l.target_table, l.target_row, l.mismatched_keys, l.latency_ms, l.validated_at
      from rc left join pipeline.pilot_write_outcomes_latest_v1 l on l.receipt_event_id = rc.id
  )
  select jsonb_build_object(
    'receipts', (select count(*) from lo),
    'validated', (select count(*) from lo where state is not null),
    'not_validated', (select count(*) from lo where state is null),
    'by_state', (select coalesce(jsonb_object_agg(state, n), '{}'::jsonb) from (select state, count(*) n from lo where state is not null group by 1) s),
    'by_area', (select coalesce(jsonb_object_agg(area, st), '{}'::jsonb) from (
                  select area, jsonb_object_agg(coalesce(state, 'not_validated'), n) st from (select area, state, count(*) n from lo group by 1, 2) a group by 1) b),
    'by_reason', (select coalesce(jsonb_object_agg(state || ':' || reason, n), '{}'::jsonb) from (select state, reason, count(*) n from lo where state is not null group by 1, 2) r),
    'missing', (select coalesce(jsonb_object_agg(m, n), '{}'::jsonb) from (select m, count(*) n from lo, unnest(lo.missing) m group by 1) x),
    'latency_ms', (select jsonb_build_object('p50', percentile_disc(0.5) within group (order by latency_ms), 'p95', percentile_disc(0.95) within group (order by latency_ms),
                                             'max', max(latency_ms)) from lo where latency_ms is not null),
    'invalid', (select coalesce(jsonb_agg(jsonb_build_object('event', id, 'area', area, 'action', action, 'reason', reason, 'table', target_table,
                                                             'row', target_row, 'keys', to_jsonb(mismatched_keys), 'at', validated_at) order by id desc), '[]'::jsonb)
                  from (select * from lo where state = 'invalid' order by id desc limit 50) i)
  );
$function$;

-- settings (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, unit, min_value, max_value, sort, section, used_by, reason) values
  ('pipeline', 'validator.batch_size', 'Write validator: receipts per run',
   'How many pilot write receipts one validator run checks when no number is given, newest first.', 'number', to_jsonb(200), 'receipts', 1, 2000, 1101,
   'Job sizes', 'security.pilot_write_validate_batch_v1 (s1620)', 'CF-247 s1620: validator outcomes (COORD-20261204-120 PR-C)'),
  ('pipeline', 'validator.batch_size_max', 'Write validator: most receipts in one run',
   'The upper bound on a validator run, including a number given by the caller.', 'number', to_jsonb(2000), 'receipts', 1, 20000, 1102,
   'Job sizes', 'security.pilot_write_validate_batch_v1 (s1620)', 'CF-247 s1620: validator outcomes (COORD-20261204-120 PR-C)'),
  ('pipeline', 'validator.lookback_days', 'Write validator: receipts from the last',
   'Receipts older than this are not picked up by a validator run or counted in its report.', 'number', to_jsonb(14), 'days', 1, 365, 1103,
   'Job sizes', 'security.pilot_write_validate_batch_v1, security.pilot_write_outcomes_report_v1 (s1620)', 'CF-247 s1620: validator outcomes (COORD-20261204-120 PR-C)'),
  ('pipeline', 'validator.revalidate_hours', 'Write validator: check a receipt again after',
   'A receipt whose latest outcome is newer than this is not checked again by a run.', 'number', to_jsonb(24), 'hours', 1, 720, 1104,
   'Job sizes', 'security.pilot_write_validate_batch_v1 (s1620)', 'CF-247 s1620: validator outcomes (COORD-20261204-120 PR-C)'),
  ('pipeline', 'validator.consumer_readbacks_per_run', 'Write validator: consumer read-backs per run',
   'How many receipts in one validator run may read back the consumers (stored Website v2 and Zoho items, and v3 for fees and intakes); a fee read-back takes about half a second. A receipt that needs one beyond this is left for the next run, never passed without it.', 'number', to_jsonb(40), 'receipts', 0, 2000, 1106,
   'Job sizes', 'security.pilot_write_validate_batch_v1 (s1620)', 'CF-247 s1620: C58 (COORD-20261205-062): read-back is required, so the run defers rather than skips it')
on conflict do nothing;

-- component register (Decision 260)
insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('table', 'pipeline.pilot_write_outcomes', 'Operations', 'Admission', 'Validator outcomes for pilot write receipts (append-only)', 'active', 's1620', 'COORD-20261204-120 PR-C; C58'),
  ('table', 'pipeline.pilot_write_validator_targets', 'Operations', 'Admission', 'Live tables a pilot write receipt can name, and what each must prove', 'active', 's1620', 'COORD-20261204-120 PR-C; C58'),
  ('table', 'pipeline.pilot_write_validator_routes', 'Operations', 'Admission', 'Routes receipts without a table to their target', 'active', 's1620', 'COORD-20261204-120 PR-C'),
  ('function', 'security.pilot_write_validate_v1', 'Operations', 'Admission', 'Validate one pilot write receipt (C58) and record the outcome', 'active', 's1620', 'COORD-20261204-120 PR-C; C58'),
  ('function', 'security.pilot_write_validate_batch_v1', 'Operations', 'Admission', 'Validate receipts without a recent outcome, newest first', 'active', 's1620', 'COORD-20261204-120 PR-C'),
  ('function', 'security.pilot_write_outcomes_report_v1', 'Operations', 'Admission', 'Outcomes by state, area, reason, missing parts and latency', 'active', 's1620', 'COORD-20261204-120 PR-C'),
  ('function', 'security.fee_plausibility_row_v1', 'Operations', 'Admission', 'Fee plausibility reasons for one fee, read only (C61)', 'active', 's1620', 'COORD-20261205-076'),
  ('function', 'security.fee_plausibility_parity_v1', 'Operations', 'Admission', 'Parity of the fee row check with the raised plausibility flags', 'active', 's1620', 'COORD-20261205-076')
on conflict (kind, name) do nothing;

-- execute: owner only (service identities are s1622)
revoke all on function security.pilot_write_receipt_target_v1(jsonb, text, text), security.pilot_write_validate_v1(bigint, integer, boolean),
  security.pilot_write_validate_batch_v1(integer), security.pilot_write_outcomes_report_v1(timestamptz),
  security.pilot_write_outcomes_append_only_v1(), security.fee_plausibility_row_v1(uuid), security.fee_plausibility_parity_v1()
  from public, anon, authenticated, service_role;
revoke all on pipeline.pilot_write_outcomes, pipeline.pilot_write_validator_targets, pipeline.pilot_write_validator_routes,
  pipeline.pilot_write_outcomes_latest_v1 from public, anon, authenticated, service_role;
