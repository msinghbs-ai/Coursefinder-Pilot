-- CF-247 s1620 (S2-Dev-B, 5 Dec 2026 overnight, Chat B; COORD-20261204-120 PR-C): validator outcomes for pilot write receipts.
--   A pilot write receipt is a row in pipeline.admin_control_events with detail.contract = 'pilot_write_v1' (pack section 13, ruling C36), or an
--   older row with action = 'pilot_write_v1'. Live at 23:45 AEDT 4 Dec: 1,039 + 207 receipts, 0 validator outcomes. A receipt says what a lane wrote;
--   nothing yet checked that the live row still holds it. This adds the validator and its outcomes, beside the receipts:
--   (a) pipeline.pilot_write_validator_targets and pipeline.pilot_write_validator_routes: which live table and key a receipt names (configuration,
--       not code). Routes match the action code first (C36 keeps it stable) or the write label; lanes coin new write labels often. A receipt that names its table (detail.table, or detail.entity as a table name) uses it; one that does not is routed by
--       (area, write or action, entity). A receipt that names no row and no after value (batch summaries, holds) is not a row write.
--   (b) pipeline.pilot_write_outcomes: append-only. One row per validation, state one of exactly five (locked): valid, invalid, cannot_validate,
--       recovered, superseded_by_newer_valid; a reason code; the target; expected and observed values; mismatched keys; evidence check; consumer
--       read-back (fees and intakes, through security.fee_readback_v2 and security.intake_readback_v1, read only).
--   (c) security.pilot_write_validate_v1(event): validates one receipt now and records the outcome. It only reads the live rows (no lock on them,
--       no trigger on the receipts), so a writer is never held by it and a receipt is never coupled to its outcome. An invalid outcome changes no
--       data, quarantines nothing and suspends no lane.
--   (d) security.pilot_write_validate_batch_v1(limit): newest receipts first, those without an outcome in the re-validation window. Consumer
--       read-back costs about 0.6 s a value (4 Dec), so a run reads back at most validator.consumer_readbacks_per_run valid fees or intakes.
--   (e) security.pilot_write_outcomes_report_v1(since) and pipeline.pilot_write_outcomes_latest_v1: outcomes by state, area and reason. A receipt
--       with no outcome is counted as not validated, never shown as an outcome.
--   Decision order for one receipt: no resolvable target -> cannot_validate (reason); cited evidence missing or its sha-256 or storage path differs
--   -> invalid; every compared key equal -> valid (recovered when the previous outcome for the receipt was invalid); otherwise a newer receipt for the
--   same row whose latest outcome is valid or recovered -> superseded_by_newer_valid; a manual lock on the field set after the receipt ->
--   cannot_validate (a person decided); else invalid (value_differs or row_missing).
-- Replaces: nothing (new objects only).
-- Retires: nothing.
-- No cron and no job: nothing runs until called (on demand; PR-D's harness and any schedule are separate, deliberate steps). Execute is held by the
-- owner only (no service_role, anon or authenticated grant); service identities are PR-E (s1622). No existing function, reader, controller or pilot
-- write path is changed; security.fee_readback_v2 (md5 efa700d3…) and security.intake_readback_v1 (md5 141bf61d…) are only called, and checked
-- unchanged first. Nothing dropped or deleted. Consumer APIs untouched (G3).

do $pre$
begin
  if md5(pg_get_functiondef('security.fee_readback_v2(uuid)'::regprocedure)) <> 'efa700d3b797ac93ccf5911195a85353' then
    raise exception 's1620 pre-check: security.fee_readback_v2 is not the definition read on 4 Dec'; end if;
  if md5(pg_get_functiondef('security.intake_readback_v1(uuid)'::regprocedure)) <> '141bf61dac63cc2852f5d024e3cb4872' then
    raise exception 's1620 pre-check: security.intake_readback_v1 is not the definition read on 4 Dec'; end if;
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
  readback_fn regprocedure,
  lock_entity text,
  lock_entity_column text,
  lock_fields text[] not null default '{}',
  note text
);
comment on table pipeline.pilot_write_validator_targets is 'CF-247 s1620: live tables a pilot write receipt can name, for security.pilot_write_validate_v1. id_column is the key detail.row_id holds; compare_keys (null: every key of the receipt''s after value the row also has) less ignore_keys are compared; readback_fn is a read-only consumer check; lock_* map a row to pipeline.manual_locks. kind queue: a request row, not a value (cannot_validate). Configuration, edited with a reason.';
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

insert into pipeline.pilot_write_validator_targets (table_name, id_column, kind, compare_keys, ignore_keys, readback_fn, lock_entity, lock_entity_column, lock_fields, note) values
  ('catalogue.course_fees', 'id', 'value', '{course_id,fee_year,audience,fee_type,amount,currency_code,basis,status,evidence_id,source_id}', '{}',
   'security.fee_readback_v2(uuid)'::regprocedure, 'course', 'course_id', '{tuition}', 'fees (fee list rows, page fees)'),
  ('catalogue.course_intakes', 'id', 'value', '{course_id,intake_year,intake_label,start_date,application_deadline,campus_id,status,evidence_id,source_id}', '{}',
   'security.intake_readback_v1(uuid)'::regprocedure, 'course', 'course_id', '{intakes}', 'intakes'),
  ('catalogue.course_english_requirements', 'id', 'value', '{course_id,english_test_id,overall_score,component_scores,score_grade,subtest_grades,status,evidence_id,source_id}', '{}',
   null, 'course', 'course_id', '{english}', 'English requirements'),
  ('catalogue.course_entry_requirements', 'id', 'value', '{course_id,kind,audience,country_id,min_grade,min_value,grade_scale,min_entry_score,min_entry_score_basis,benchmark_band,quote,status,evidence_id}', '{}',
   null, null, null, '{}', 'academic entry requirements (no manual lock field exists for them)'),
  ('catalogue.course_links', 'id', 'value', '{course_id,link_type,url,audience,status,is_primary}', '{}',
   null, 'course', 'course_id', '{official_url,course_url}', 'course links'),
  ('catalogue.courses', 'id', 'value', null, '{created_at,updated_at,last_verified_at}',
   null, 'course', 'id', '{}', 'course fields; a receipt naming a column in detail.field compares that column only'),
  ('scholarship.scholarships', 'id', 'value', null, '{created_at,updated_at}',
   null, 'scholarship', 'id', '{}', 'scholarship values and publication'),
  ('pipeline.layer4_review_items', 'id', 'review', '{entity_type,entity_id,field_code,evidence_id,proposed_value}', '{}',
   null, null, null, '{}', 'a review item a lane opened; its later status is a person''s decision and is not compared'),
  ('pipeline.coverage_course_pages', 'course_id', 'value', '{course_id,provider_id,url,status,basis}', '{}',
   null, null, null, '{}', 'course page bindings (rebind)'),
  ('pipeline.sources', 'id', 'value', '{provider_id,country_id,source_type,url,label,status}', '{}',
   null, null, null, '{}', 'registered sources'),
  ('pipeline.fee_schedule_registrations', 'schedule_key', 'value', '{provider_cricos,url,fee_year,basis,fee_period,skip_vet,capture_only,state}', '{}',
   null, null, null, '{}', 'fee list registrations'),
  ('search.course_refresh_requests', 'id', 'queue', null, '{}', null, null, null, '{}', 'projection refresh requests are consumed by the refresh; not a value');

insert into pipeline.pilot_write_validator_routes (area, write_like, entity_kind, table_name, note) values
  ('fees', 'fee_list_row_apply', '', 'catalogue.course_fees', 'FI fee list rows'),
  ('fees', 'c42_%fee', '', 'catalogue.course_fees', 'C42 page and sweep fees'),
  ('fees_intakes', 'c42_%intake', '', 'catalogue.course_intakes', 'C42 intakes'),
  ('links', 'course_link_%', '', 'catalogue.course_links', 'link deactivations'),
  ('aer', 'entry_%', '', 'catalogue.course_entry_requirements', 'entry read admit, reject, exclude, value from quote'),
  ('aer', 'rule11_completion', '', 'catalogue.course_entry_requirements', 'rule 11 completing events'),
  ('coverage', 'rebind%', '', 'pipeline.coverage_course_pages', 'rebinds'),
  ('fees', 'layer4_%', '', 'pipeline.layer4_review_items', 'fee checks opened for a person'),
  ('fees', 'fee_list_qualify%', '', 'pipeline.fee_schedule_registrations', 'fee list qualification'),
  ('fees', 'fi_fee_list_qualify', '', 'pipeline.fee_schedule_registrations', 'fee list qualification (action)'),
  ('fees', 'd40_fee_write', '', 'catalogue.course_fees', 'every fee write by its action code (C36), whatever its write label (c44_* labels appeared overnight 5 Dec)'),
  ('fees_intakes', 'd40_intake_write', '', 'catalogue.course_intakes', 'every intake write by its action code (C36)'),
  ('links', 'course_url_set', '', 'catalogue.courses', 'course URL fills (row_id is the course)');

-- (b) outcomes, append-only
create table pipeline.pilot_write_outcomes (
  id bigint generated always as identity primary key,
  receipt_event_id bigint not null,
  state text not null check (state in ('valid', 'invalid', 'cannot_validate', 'recovered', 'superseded_by_newer_valid')),
  reason text not null,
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
  consumer jsonb,
  superseded_by_event_id bigint,
  prior_outcome_id bigint references pipeline.pilot_write_outcomes (id),
  detail jsonb not null default '{}',
  validator_version text not null,
  validated_by text not null default session_user,
  validated_at timestamptz not null default now()
);
comment on table pipeline.pilot_write_outcomes is 'CF-247 s1620: validator outcomes for pilot write receipts (pipeline.admin_control_events, contract pilot_write_v1), append-only: one row per validation by security.pilot_write_validate_v1; the latest row per receipt is its current outcome (pipeline.pilot_write_outcomes_latest_v1). State is one of five (valid, invalid, cannot_validate, recovered, superseded_by_newer_valid). A receipt with no row here has not been validated; it is never an outcome.';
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

-- (c) validate one receipt
create or replace function security.pilot_write_validate_v1(p_event bigint, p_depth integer default 0, p_consumer boolean default true)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  c_version constant text := 'pilot-write-validator-v1 (s1620)';
  e pipeline.admin_control_events%rowtype;
  t pipeline.pilot_write_validator_targets%rowtype;
  p pipeline.pilot_write_outcomes%rowtype;
  o pipeline.pilot_write_outcomes%rowtype;
  tg jsonb; v_exp jsonb; v_obs jsonb; v_cons jsonb; v_detail jsonb := '{}'::jsonb;
  v_state text; v_reason text; v_ev text := 'not_cited'; v_idtype text; v_fn text; v_ent text;
  v_keys text[] := '{}'; v_bad text[] := '{}'; v_sup bigint; v_lock_at timestamptz; v_lock_field text; n record; v_n jsonb;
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

  -- evidence the receipt cites
  if jsonb_typeof(e.detail->'evidence') = 'object' and coalesce(e.detail->'evidence'->>'id', '') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    select case when a.id is null then 'missing'
                when coalesce(e.detail->'evidence'->>'sha256', '') <> '' and a.content_hash is distinct from e.detail->'evidence'->>'sha256' then 'sha256_differs'
                when coalesce(e.detail->'evidence'->>'storage_path', '') <> '' and a.storage_path is distinct from e.detail->'evidence'->>'storage_path' then 'storage_path_differs'
                else 'matches' end
      into v_ev
      from (select 1) d left join pipeline.evidence_artifacts a on a.id = (e.detail->'evidence'->>'id')::uuid;
  elsif coalesce(e.detail->>'evidence_id', '') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    select case when exists (select 1 from pipeline.evidence_artifacts a where a.id = (e.detail->>'evidence_id')::uuid) then 'id_exists' else 'missing' end into v_ev;
  end if;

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
          execute format('select to_jsonb(x) from %s x where x.%I = $1::%s', t.table_name::regclass, t.id_column, v_idtype) into v_obs using tg->>'row';
        exception when invalid_text_representation or datatype_mismatch then
          v_state := 'cannot_validate'; v_reason := 'row_id_not_valid';
        end;
      end if;
    end if;
  end if;

  if v_state is null then
    -- the keys compared: the named column alone when detail.field is one, else the target's keys the receipt carries
    if tg->>'field' is not null and v_exp ? (tg->>'field') and (v_obs is null or v_obs ? (tg->>'field')) then
      v_keys := array[tg->>'field'];
    else
      select coalesce(array_agg(k order by k), '{}') into v_keys
        from jsonb_object_keys(v_exp) k
       where (t.compare_keys is null or k = any (t.compare_keys))
         and not (k = any (t.ignore_keys))
         and (v_obs is null or v_obs ? k);
    end if;
    if v_obs is not null then
      select coalesce(array_agg(k order by k), '{}') into v_bad from unnest(v_keys) k where (v_obs->k) is distinct from (v_exp->k);
      v_obs := (select coalesce(jsonb_object_agg(k, v_obs->k), '{}'::jsonb) from unnest(v_keys) k);
    end if;
    v_exp := (select coalesce(jsonb_object_agg(k, v_exp->k), '{}'::jsonb) from unnest(v_keys) k);

    if v_ev in ('missing', 'sha256_differs', 'storage_path_differs') then
      v_state := 'invalid'; v_reason := 'evidence_' || v_ev;
    elsif cardinality(v_keys) = 0 then
      v_state := 'cannot_validate'; v_reason := 'nothing_to_compare';
    elsif v_obs is not null and cardinality(v_bad) = 0 then
      v_state := case when p.state = 'invalid' then 'recovered' else 'valid' end;
      v_reason := case when p.state = 'invalid' then 'matches_after_invalid' else 'matches' end;
    else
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
          v_ent := coalesce(v_obs->>t.lock_entity_column, e.detail->'after'->>t.lock_entity_column, case when t.lock_entity_column = t.id_column then tg->>'row' end);
          if v_ent ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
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
          v_state := 'invalid'; v_reason := case when v_obs is null then 'row_missing' else 'value_differs' end;
        end if;
      end if;
    end if;
  end if;

  -- consumer read-back (read only; recorded beside the state, never changes it)
  if p_consumer and v_state in ('valid', 'recovered') and t.readback_fn is not null and security.pipeline_num_v1('validator.consumer_readback', 1) >= 1 then
    select format('%I.%I', ns.nspname, pr.proname) into v_fn from pg_proc pr join pg_namespace ns on ns.oid = pr.pronamespace where pr.oid = t.readback_fn;
    begin
      execute format('select %s($1::uuid)', v_fn) into v_cons using tg->>'row';
    exception when others then
      v_cons := jsonb_build_object('class', 'readback_error', 'sqlstate', sqlstate);
    end;
  end if;

  if v_lock_at is not null then v_detail := v_detail || jsonb_build_object('manual_lock', jsonb_build_object('field', v_lock_field, 'set_at', v_lock_at)); end if;
  if v_sup is not null then v_detail := v_detail || jsonb_build_object('superseded_by', v_sup); end if;

  insert into pipeline.pilot_write_outcomes (receipt_event_id, state, reason, area, action, target_table, target_row, target_field, compared_keys, mismatched_keys,
                                             expected, observed, evidence_check, consumer, superseded_by_event_id, prior_outcome_id, detail, validator_version)
  values (p_event, v_state, v_reason, e.area, e.action, coalesce(tg->>'table', t.table_name), tg->>'row', tg->>'field', v_keys, v_bad,
          case when v_state = 'cannot_validate' and v_reason not in ('nothing_to_compare', 'manual_lock_after_receipt') then null else v_exp end,
          v_obs, v_ev, v_cons, v_sup, p.id, v_detail, c_version)
  returning * into o;
  return jsonb_build_object('ok', true, 'outcome_id', o.id, 'event', p_event, 'state', o.state, 'reason', o.reason, 'target_table', o.target_table,
                            'target_row', o.target_row, 'mismatched_keys', to_jsonb(o.mismatched_keys), 'evidence_check', o.evidence_check, 'consumer', o.consumer);
end $function$;

-- (d) batch: newest receipts first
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
  v_cons_left int := security.pipeline_num_v1('validator.consumer_readbacks_per_run', 10)::int;  -- a consumer read-back costs about 0.6 s (4 Dec)
  r record; v jsonb; v_counts jsonb := '{}'::jsonb; v_done int := 0; v_err int := 0; v_t0 timestamptz := clock_timestamp();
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
      if v->'consumer' is not null and jsonb_typeof(v->'consumer') = 'object' then v_cons_left := v_cons_left - 1; end if;
      v_done := v_done + 1;
      v_counts := jsonb_set(v_counts, array[coalesce(v->>'state', 'skipped')], to_jsonb(coalesce((v_counts->>coalesce(v->>'state', 'skipped'))::int, 0) + 1));
    exception when others then
      v_err := v_err + 1;
      insert into pipeline.pilot_write_outcomes (receipt_event_id, state, reason, area, action, detail, validator_version)
      select x.id, 'cannot_validate', 'validator_error', x.area, x.action, jsonb_build_object('sqlstate', sqlstate, 'message', left(sqlerrm, 300)), 'pilot-write-validator-v1 (s1620)'
        from pipeline.admin_control_events x where x.id = r.id;
    end;
  end loop;
  return jsonb_build_object('ok', true, 'validated', v_done, 'errors', v_err, 'by_state', v_counts, 'limit', v_limit,
                            'ms', round(extract(epoch from clock_timestamp() - v_t0) * 1000));
end $function$;

-- (e) report: outcomes by state, area and reason; receipts without an outcome counted apart
create or replace function security.pilot_write_outcomes_report_v1(p_since timestamptz default null)
 returns jsonb
 language sql
 volatile  -- fixed: reads outcomes written earlier in the caller's transaction (a stable read keeps the statement's first snapshot; rehearsal 47339372213)
 security definer
 set search_path to ''
as $function$
  with rc as (
    select x.id, x.area, x.action from pipeline.admin_control_events x
     where x.created_at >= coalesce(p_since, now() - make_interval(days => security.pipeline_num_v1('validator.lookback_days', 14)::int))
       and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')
  ), lo as (
    select rc.id, rc.area, rc.action, l.state, l.reason, l.target_table, l.target_row, l.mismatched_keys, l.validated_at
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
  ('pipeline', 'validator.consumer_readback', 'Write validator: consumer read-back of fees and intakes',
   '1: a valid fee or intake outcome also records whether Website v3 (IN) and Zoho v3 show it (read only). 0: not read.', 'number', to_jsonb(1), 'switch', 0, 1, 1105,
   'Job sizes', 'security.pilot_write_validate_v1 (s1620)', 'CF-247 s1620: validator outcomes (COORD-20261204-120 PR-C)'),
  ('pipeline', 'validator.consumer_readbacks_per_run', 'Write validator: consumer read-backs per run',
   'How many valid fee or intake outcomes in one validator run also read Website v3 and Zoho v3 (each read takes about half a second). The rest are recorded without it.', 'number', to_jsonb(10), 'values', 0, 500, 1106,
   'Job sizes', 'security.pilot_write_validate_batch_v1 (s1620)', 'CF-247 s1620: rehearsal 47338921775 timed out at 1,400 receipts with every fee and intake read back')
on conflict do nothing;

-- component register (Decision 260)
insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('table', 'pipeline.pilot_write_outcomes', 'Operations', 'Admission', 'Validator outcomes for pilot write receipts (append-only)', 'active', 's1620', 'COORD-20261204-120 PR-C'),
  ('table', 'pipeline.pilot_write_validator_targets', 'Operations', 'Admission', 'Live tables a pilot write receipt can name', 'active', 's1620', 'COORD-20261204-120 PR-C'),
  ('table', 'pipeline.pilot_write_validator_routes', 'Operations', 'Admission', 'Routes receipts without a table to their target', 'active', 's1620', 'COORD-20261204-120 PR-C'),
  ('function', 'security.pilot_write_validate_v1', 'Operations', 'Admission', 'Validate one pilot write receipt and record the outcome', 'active', 's1620', 'COORD-20261204-120 PR-C'),
  ('function', 'security.pilot_write_validate_batch_v1', 'Operations', 'Admission', 'Validate receipts without a recent outcome, newest first', 'active', 's1620', 'COORD-20261204-120 PR-C'),
  ('function', 'security.pilot_write_outcomes_report_v1', 'Operations', 'Admission', 'Outcomes by state, area and reason', 'active', 's1620', 'COORD-20261204-120 PR-C')
on conflict (kind, name) do nothing;

-- execute: owner only (service identities are s1622)
revoke all on function security.pilot_write_receipt_target_v1(jsonb, text, text), security.pilot_write_validate_v1(bigint, integer, boolean),
  security.pilot_write_validate_batch_v1(integer), security.pilot_write_outcomes_report_v1(timestamptz),
  security.pilot_write_outcomes_append_only_v1() from public, anon, authenticated, service_role;
revoke all on pipeline.pilot_write_outcomes, pipeline.pilot_write_validator_targets, pipeline.pilot_write_validator_routes,
  pipeline.pilot_write_outcomes_latest_v1 from public, anon, authenticated, service_role;
