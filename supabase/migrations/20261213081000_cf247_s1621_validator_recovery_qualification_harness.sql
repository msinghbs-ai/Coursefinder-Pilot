-- CF-247 s1621 (S2-Dev-B, 5 Dec 2026, Chat B; COORD-20261204-120 PR-D; rulings C22, D44, C25, C45, C58 (COORD-20261205-062)): recovery and qualification
-- harness for the s1620 validator.
--   (a) Recovery (C22, D44): security.pilot_write_recover_v1(event) for a receipt whose current outcome is invalid for a reason that makes the
--       written value bad (evidence missing or differing, source missing, another course, machine check failed). In one transaction it locks the
--       live row, then re-checks: the bad write is still the current revision (the newest receipt for the row; a newer receipt is validated first,
--       kept and recorded as superseded_by_newer_valid if valid, and becomes the head of the chain if invalid), the row still holds that receipt's
--       value (else something changed without a receipt: restore nothing), no manual lock on the row's fields, no pending Layer 4 item for the
--       row's course. Then D44: walk back the row's earlier receipts over invalid ones to the newest valid one (never past it, and never over an
--       unsettled one); none -> restore nothing (no_previous_valid_value). Restore = the same row update of the compared columns from the last
--       valid receipt's value, with the full row before and after kept in the validator's own pilot_write_v1 receipt (area validator, by
--       'validator', source and evidence of the value restored). Behind validator.recovery_writes, which ships 0: off, it restores nothing and
--       records would_restore with the row and the values it would set. Nothing is deleted; locks and Layer 4 holds win; a held recovery is
--       recorded as invalid with reason recovery_held:<why>.
--   (b) Runs: pipeline.pilot_write_validator_runs and security.pilot_write_validator_run_v1(kind, limit), kinds batch, recheck, recover, qualify.
--         R1 one run at a time: a second run is refused at once (RUN_IN_PROGRESS), recorded, never queued;
--         R2 a run and its outcomes commit together or not at all;
--         R3 every outcome written in a run carries its run id (insert trigger reads the transaction-local cf.validator_run);
--         R4 reconciled from the outcome rows: no receipt twice in a batch run, batch outcomes = validated + errors; otherwise kept unreconciled;
--         R5 batch, recheck and recover need a passing qualification of the validator as it is now (validator.require_qualification 1).
--   (c) Qualification pack (D44): security.pilot_write_validator_qualify_v1() runs the validator's fixture cases and the seven C22 recovery cases
--       (ordinary invalid write; manual lock appears; Layer 4 hold appears; no previous valid value; newer valid correction lands between
--       validation and recovery; newer invalid value lands; repeated recovery) plus the switched-off case, all in a sub-transaction that is always
--       rolled back, with validator.recovery_writes set to 1 inside it. Fixture rows live in pipeline.pilot_write_validator_fixtures; the lock and
--       the Layer 4 hold the cases need exist only inside the rolled-back block. The pack records the validator md5 (its functions, targets, routes
--       and validator.* settings, the two switches excepted), the case results and the live missing-part counts by area (COORD-20261205-076 (3)).
--       A passing qualification permits runs; it schedules and switches on nothing.
--   Concurrency: scripts/ci/validator-concurrency.sh (rolled-back sessions) via .github/workflows/pilot-write-validator-harness.yml, after deploy.
-- Replaces: nothing (new objects; s1620's outcomes table gains a nullable run_id column and an insert trigger that fills it).
-- Retires: nothing.
-- No cron and no job. Execute owner-only (service identities are s1622). No s1620 function is replaced (each checked against its rehearsed md5).
-- Recovery writes catalogue rows only when validator.recovery_writes is 1 (the Platform Admin's, after the live qualification, C25). Nothing dropped
-- or deleted. Consumer APIs untouched (G3).

do $pre$
begin
  if to_regclass('pipeline.pilot_write_outcomes') is null then raise exception 's1621 pre-check: s1620 (pipeline.pilot_write_outcomes) is not deployed'; end if;
  if md5(pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure)) <> '4937a8ea27c12c98b9fa4dbcdf9941ab' then
    raise exception 's1621 pre-check: security.pilot_write_validate_v1 is not the s1620 definition'; end if;
  if md5(pg_get_functiondef('security.pilot_write_validate_batch_v1(integer)'::regprocedure)) <> 'c9715b9f8d0f4b7f6734ace153e701b2' then
    raise exception 's1621 pre-check: security.pilot_write_validate_batch_v1 is not the s1620 definition'; end if;
  if md5(pg_get_functiondef('security.pilot_write_receipt_target_v1(jsonb,text,text)'::regprocedure)) <> '13c04852b3b5b2c91bace97ad795bb4d' then
    raise exception 's1621 pre-check: security.pilot_write_receipt_target_v1 is not the s1620 definition'; end if;
  if md5(pg_get_functiondef('security.fee_plausibility_row_v1(uuid)'::regprocedure)) <> 'bcde738736877ab6acb036982c35a457' then
    raise exception 's1621 pre-check: security.fee_plausibility_row_v1 is not the s1620 definition'; end if;
  if to_regclass('pipeline.pilot_write_validator_runs') is not null then raise exception 's1621 pre-check: pipeline.pilot_write_validator_runs already exists'; end if;
end $pre$;

-- (b) runs
create table pipeline.pilot_write_validator_runs (
  id bigint generated always as identity primary key,
  kind text not null check (kind in ('batch', 'recheck', 'recover', 'qualify')),
  state text not null check (state in ('running', 'done', 'unreconciled', 'refused')),
  refused_code text,
  requested_limit integer,
  validator_md5 text,
  qualification_id bigint,
  validated integer not null default 0,
  errors integer not null default 0,
  outcomes integer not null default 0,
  receipts integer not null default 0,
  by_state jsonb not null default '{}',
  reconciled boolean,
  result jsonb not null default '{}',
  started_by text not null default session_user,
  started_at timestamptz not null default now(),
  finished_at timestamptz
);
comment on table pipeline.pilot_write_validator_runs is 'CF-247 s1621: one row per run of the s1620 validator (batch, recheck, recover, qualify) by security.pilot_write_validator_run_v1, refused runs included (RUN_IN_PROGRESS, NOT_QUALIFIED). A run and its outcomes commit together; reconciled says whether its outcomes match its counts (R4).';
create index pilot_write_validator_runs_kind_idx on pipeline.pilot_write_validator_runs (kind, id desc);
alter table pipeline.pilot_write_validator_runs enable row level security;

alter table pipeline.pilot_write_outcomes add column run_id bigint references pipeline.pilot_write_validator_runs (id);
comment on column pipeline.pilot_write_outcomes.run_id is 'CF-247 s1621: the validator run that wrote this outcome (null: a direct call outside a run)';
create index pilot_write_outcomes_run_idx on pipeline.pilot_write_outcomes (run_id) where run_id is not null;

create or replace function security.pilot_write_outcomes_run_id_v1()
 returns trigger
 language plpgsql
 set search_path to ''
as $function$
begin
  new.run_id := coalesce(new.run_id, nullif(current_setting('cf.validator_run', true), '')::bigint);
  return new;
end $function$;

create trigger pilot_write_outcomes_run_id before insert on pipeline.pilot_write_outcomes
  for each row execute function security.pilot_write_outcomes_run_id_v1();

-- (c) qualification store and fixtures
create table pipeline.pilot_write_validator_qualifications (
  id bigint generated always as identity primary key,
  validator_md5 text not null,
  validator_version text not null,
  cases integer not null,
  passed integer not null,
  failed integer not null,
  verdict text not null check (verdict in ('pass', 'fail')),
  results jsonb not null,
  live_missing_by_area jsonb not null default '{}',
  run_id bigint references pipeline.pilot_write_validator_runs (id),
  qualified_by text not null default session_user,
  qualified_at timestamptz not null default now()
);
comment on table pipeline.pilot_write_validator_qualifications is 'CF-247 s1621 (D44 pack): results of security.pilot_write_validator_qualify_v1: the validator and C22 recovery cases run against the validator as it was (validator_md5), each with expected and actual outcome, plus the live missing receipt parts by area. A pass permits validator runs (R5); it switches nothing on.';
alter table pipeline.pilot_write_validator_qualifications enable row level security;

create table pipeline.pilot_write_validator_fixtures (
  id uuid primary key,
  value text,
  amount numeric,
  status text
);
comment on table pipeline.pilot_write_validator_fixtures is 'CF-247 s1621: fixture rows for the validator qualification. Rows exist only inside the qualification''s rolled-back sub-transaction; the table is empty at all other times.';
alter table pipeline.pilot_write_validator_fixtures enable row level security;

insert into pipeline.pilot_write_validator_targets (table_name, id_column, kind, compare_keys, ignore_keys, course_column, consumer_scope, readback_fn, machine_check, plausibility_entity,
                                                    lock_entity, lock_entity_column, lock_fields, note)
values ('pipeline.pilot_write_validator_fixtures', 'id', 'value', '{value,amount,status}', '{}', null, 'none', null, null, null,
        'course', 'id', '{validator_fixture_value}', 'qualification fixtures only (s1621); its lock entity is course (manual_locks_entity_check) with a random fixture id that is no course');
insert into pipeline.pilot_write_validator_routes (area, write_like, entity_kind, table_name, note)
values ('validator_qualification', 'fixture_%', '', 'pipeline.pilot_write_validator_fixtures', 'qualification fixtures only (s1621)');

-- validator md5: functions, configuration and settings (the two switches excepted)
create or replace function security.pilot_write_validator_md5_v1()
 returns text
 language sql
 stable
 security definer
 set search_path to ''
as $function$
  select md5(
    (select string_agg(md5(pg_get_functiondef(p.oid)), ',' order by p.proname)
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'security' and p.proname in ('pilot_write_receipt_target_v1', 'pilot_write_validate_v1', 'pilot_write_validate_batch_v1',
                                                     'fee_plausibility_row_v1', 'pilot_write_recover_v1'))
    || '|' || coalesce((select string_agg(to_jsonb(t)::text, ',' order by t.table_name) from pipeline.pilot_write_validator_targets t), '')
    || '|' || coalesce((select string_agg(to_jsonb(r)::text, ',' order by r.area, r.write_like, r.entity_kind) from pipeline.pilot_write_validator_routes r), '')
    || '|' || coalesce((select string_agg(s.key || '=' || s.value::text, ',' order by s.key) from pipeline.platform_toolset_settings s
                         where s.toolset_key = 'pipeline' and s.key like 'validator.%' and s.key not in ('validator.unattended_writes', 'validator.recovery_writes')), ''));
$function$;

-- (a) recovery, one receipt
create or replace function security.pilot_write_recover_v1(p_event bigint)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  c_version constant text := 'pilot-write-recovery-v1 (s1621, C22, D44)';
  c_uuid constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
  e pipeline.admin_control_events%rowtype; h pipeline.admin_control_events%rowtype; lv pipeline.admin_control_events%rowtype;
  t pipeline.pilot_write_validator_targets%rowtype;
  o pipeline.pilot_write_outcomes%rowtype; x pipeline.pilot_write_outcomes%rowtype;
  tg jsonb; v_cur jsonb; v_after jsonb; v_vals jsonb; v_n jsonb; v_idtype text; v_keys text[]; v_bad text[]; v_chain bigint[] := '{}';
  v_ent text; v_course text; v_hold text; v_set text; v_rid bigint; r record;
begin
  perform pg_advisory_xact_lock(hashtext('cf247_s1621_pilot_write_recover'), (p_event % 2147483647)::int);  -- fixed: one recovery of a receipt at a time
  select * into e from pipeline.admin_control_events z where z.id = p_event;
  select * into o from pipeline.pilot_write_outcomes z where z.receipt_event_id = p_event order by z.id desc limit 1;
  if e.id is null or o.id is null or o.state <> 'invalid'
     or o.reason not in ('evidence_missing', 'evidence_sha256_differs', 'evidence_storage_path_differs', 'source_missing', 'course_differs', 'machine_check_failed') then
    return jsonb_build_object('ok', false, 'code', 'NOT_RECOVERABLE', 'event', p_event, 'state', o.state, 'reason', o.reason);
  end if;
  tg := security.pilot_write_receipt_target_v1(e.detail, e.area, e.action);
  select * into t from pipeline.pilot_write_validator_targets z where z.table_name = tg->>'table';
  if t.table_name is null or t.kind <> 'value' then return jsonb_build_object('ok', false, 'code', 'NOT_RECOVERABLE', 'event', p_event, 'reason', 'not_a_value_target'); end if;
  select format_type(a.atttypid, a.atttypmod) into v_idtype from pg_attribute a
   where a.attrelid = t.table_name::regclass and a.attname = t.id_column and a.attnum > 0 and not a.attisdropped;

  -- C22: lock the row, then re-check under the lock
  execute format('select to_jsonb(x) from %s x where x.%I = $1::%s for update', t.table_name::regclass, t.id_column, v_idtype) into v_cur using tg->>'row';
  if v_cur is null then v_hold := 'row_missing'; end if;

  -- the current revision: the newest receipt for the row; a newer one is validated first
  if v_hold is null then
    select * into h from pipeline.admin_control_events z
     where z.id >= p_event and (z.detail->>'contract' = 'pilot_write_v1' or z.action = 'pilot_write_v1')
       and (z.detail->>'row_id' = tg->>'row' or z.detail->>'entity_id' = tg->>'row')
     order by z.id desc limit 1;
    if h.id <> p_event then
      v_n := security.pilot_write_validate_v1(h.id, 0, true);
      if v_n->>'state' in ('valid', 'recovered') then
        insert into pipeline.pilot_write_outcomes (receipt_event_id, state, reason, area, action, target_table, target_row, superseded_by_event_id, prior_outcome_id, receipt_at, detail, validator_version)
        values (p_event, 'superseded_by_newer_valid', 'newer_write_valid', e.area, e.action, t.table_name, tg->>'row', h.id, o.id, e.created_at,
                jsonb_build_object('recovery', 'restored nothing: a newer valid write is current (C22)'), c_version);
        return jsonb_build_object('ok', true, 'restored', false, 'code', 'NEWER_VALID', 'event', p_event, 'newer_event', h.id);
      elsif coalesce(v_n->>'state', '') <> 'invalid' then
        v_hold := 'newer_write_unsettled';
      end if;
    end if;
  end if;

  -- the head's value must still be in the row
  if v_hold is null then
    select coalesce(array_agg(k order by k), '{}') into v_keys from jsonb_object_keys(case when jsonb_typeof(h.detail->'after') = 'object' then h.detail->'after' else '{}'::jsonb end) k
     where (t.compare_keys is null or k = any (t.compare_keys)) and not (k = any (t.ignore_keys)) and v_cur ? k;
    if h.detail->>'field' is not null and v_cur ? (h.detail->>'field') and h.detail->'after' ? (h.detail->>'field') then v_keys := array[h.detail->>'field']; end if;
    select coalesce(array_agg(k), '{}') into v_bad from unnest(v_keys) k where (v_cur->k) is distinct from (h.detail->'after'->k);
    if cardinality(v_keys) = 0 then v_hold := 'nothing_to_compare';
    elsif cardinality(v_bad) > 0 then v_hold := 'changed_without_receipt'; end if;
  end if;

  -- locks and Layer 4 holds win
  if v_hold is null and t.lock_entity is not null then
    v_ent := coalesce(v_cur->>t.lock_entity_column, case when t.lock_entity_column = t.id_column then tg->>'row' end);
    if v_ent ~ c_uuid and exists (select 1 from pipeline.manual_locks l where l.entity = t.lock_entity and l.entity_id = v_ent::uuid
                                    and (l.field = any (t.lock_fields) or l.field = any (v_keys) or l.field = 'all')) then
      v_hold := 'manual_lock'; end if;
  end if;
  if v_hold is null then
    v_course := coalesce(v_cur->>t.course_column, tg->>'row');
    if v_course ~ c_uuid and exists (select 1 from pipeline.layer4_review_items i where i.entity_id = v_course::uuid and i.status = 'pending') then
      v_hold := 'layer4_hold'; end if;
  end if;

  -- D44: back over the bad chain to the newest valid receipt, never past it, never over an unsettled one
  if v_hold is null then
    v_chain := array[h.id];
    for r in
      select z.id from pipeline.admin_control_events z
       where z.id < h.id and (z.detail->>'contract' = 'pilot_write_v1' or z.action = 'pilot_write_v1')
         and (z.detail->>'row_id' = tg->>'row' or z.detail->>'entity_id' = tg->>'row')
       order by z.id desc
    loop
      select * into x from pipeline.pilot_write_outcomes y where y.receipt_event_id = r.id order by y.id desc limit 1;
      if x.state in ('valid', 'recovered') then select * into lv from pipeline.admin_control_events z where z.id = r.id; exit;
      elsif x.state in ('invalid', 'superseded_by_newer_valid', 'would_restore') then v_chain := v_chain || r.id;
      else v_hold := 'chain_unsettled'; exit; end if;
      x := null;
    end loop;
    if v_hold is null and lv.id is null then v_hold := 'no_previous_valid_value'; end if;
  end if;
  if v_hold is null then
    select jsonb_object_agg(k, lv.detail->'after'->k) into v_vals from unnest(v_keys) k where jsonb_typeof(lv.detail->'after') = 'object' and lv.detail->'after' ? k;
    if v_vals is null or (select count(*) from jsonb_object_keys(v_vals)) < cardinality(v_keys) then v_hold := 'previous_value_incomplete'; end if;
  end if;

  if v_hold is not null then
    insert into pipeline.pilot_write_outcomes (receipt_event_id, state, reason, area, action, target_table, target_row, prior_outcome_id, receipt_at, detail, validator_version)
    values (p_event, 'invalid', 'recovery_held:' || v_hold, e.area, e.action, t.table_name, tg->>'row', o.id, e.created_at,
            jsonb_build_object('recovery', 'restored nothing (C22, D44)', 'head_event', h.id), c_version);
    return jsonb_build_object('ok', true, 'restored', false, 'code', upper(v_hold), 'event', p_event, 'head_event', h.id);
  end if;

  -- switched off: record what it would restore
  if security.pipeline_num_v1('validator.recovery_writes', 0) < 1 then
    insert into pipeline.pilot_write_outcomes (receipt_event_id, state, reason, area, action, target_table, target_row, expected, observed, prior_outcome_id, receipt_at, detail, validator_version)
    values (h.id, 'would_restore', 'recovery_writes_off', h.area, h.action, t.table_name, tg->>'row', v_vals, (select jsonb_object_agg(k, v_cur->k) from unnest(v_keys) k),
            (select y.id from pipeline.pilot_write_outcomes y where y.receipt_event_id = h.id order by y.id desc limit 1), h.created_at,
            jsonb_build_object('restore_from_event', lv.id, 'chain', to_jsonb(v_chain), 'row', tg->>'row'), c_version);
    return jsonb_build_object('ok', true, 'restored', false, 'code', 'WOULD_RESTORE', 'event', h.id, 'from_event', lv.id, 'values', v_vals);
  end if;

  -- restore: the same row update, full before and after in the validator's own receipt
  select string_agg(format('%I = r.%I', k, k), ', ') into v_set from unnest(v_keys) k;
  execute format('update %s x set %s from jsonb_populate_record(null::%s, $1) r where x.%I = $2::%s',
                 t.table_name::regclass, v_set, t.table_name::regclass, t.id_column, v_idtype) using v_vals, tg->>'row';
  execute format('select to_jsonb(x) from %s x where x.%I = $1::%s', t.table_name::regclass, t.id_column, v_idtype) into v_after using tg->>'row';
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('validator', 'validator_restore', 'validator:' || t.table_name || ':' || (tg->>'row'),
          jsonb_build_object('contract', 'pilot_write_v1', 'lane', 'validator', 'by', 'validator', 'table', t.table_name, 'row_id', tg->>'row',
                             'course_id', case when t.course_column is not null then v_after->>t.course_column end, 'field', to_jsonb(v_keys),
                             'before', v_cur, 'after', v_after, 'restored_from_event', lv.id, 'bad_events', to_jsonb(v_chain),
                             'source_id', lv.detail->'source_id', 'evidence', lv.detail->'evidence',
                             'reason', 'C22/D44 recovery: the last valid value restored while the bad value was current', 'decision', 'validator.recovery_writes 1'))
  returning id into v_rid;
  insert into pipeline.pilot_write_outcomes (receipt_event_id, state, reason, area, action, target_table, target_row, expected, observed, prior_outcome_id, receipt_at, detail, validator_version)
  select c, 'recovered', 'restored_last_valid', z.area, z.action, t.table_name, tg->>'row', v_vals, (select jsonb_object_agg(k, v_cur->k) from unnest(v_keys) k),
         (select y.id from pipeline.pilot_write_outcomes y where y.receipt_event_id = c order by y.id desc limit 1), z.created_at,
         jsonb_build_object('restore_event', v_rid, 'from_event', lv.id), c_version
    from unnest(v_chain) c join pipeline.admin_control_events z on z.id = c;
  return jsonb_build_object('ok', true, 'restored', true, 'code', 'RESTORED', 'event', h.id, 'restore_event', v_rid, 'from_event', lv.id, 'values', v_vals);
end $function$;

-- (c) one validator qualification case: a synthetic receipt (with real evidence and source unless the case says otherwise), validated now
create or replace function security.pilot_write_validator_qcase_v1(p_case text, p_area text, p_action text, p_detail jsonb, p_expect text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare v_id bigint; v jsonb; v_got text; v_def jsonb;
begin
  if p_area <> 'validator_qualification' then raise exception 's1621: qualification receipts use area validator_qualification only'; end if;
  select jsonb_build_object('evidence', jsonb_build_object('id', a.id, 'sha256', a.content_hash, 'storage_path', a.storage_path), 'source_id', a.source_id)
    into v_def from pipeline.evidence_artifacts a
   where a.storage_path is not null and a.content_hash ~ '^[0-9a-f]{64}$' and a.source_id is not null
     and exists (select 1 from pipeline.sources s where s.id = a.source_id) limit 1;
  insert into pipeline.admin_control_events (area, action, target, detail) values (p_area, p_action, 's1621-qualification', coalesce(v_def, '{}'::jsonb) || p_detail) returning id into v_id;
  v := security.pilot_write_validate_v1(v_id, 0, false);
  v_got := case when (v->>'ok')::boolean then (v->>'state') || '/' || (v->>'reason') else 'refused/' || (v->>'code') end;
  return jsonb_build_object('case', p_case, 'event', v_id, 'expect', p_expect, 'got', v_got, 'pass', v_got = p_expect, 'missing', v->'missing');
end $function$;

-- (c) the C22 recovery cases, always rolled back by the caller's block
create or replace function security.pilot_write_recovery_cases_v1()
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  res jsonb := '[]'::jsonb; v jsonb; v_def jsonb; f uuid; b1 bigint; b2 bigint; v0 bigint; c2 bigint;
  c_area constant text := 'validator_qualification';
  c_t constant text := 'pipeline.pilot_write_validator_fixtures';
begin
  select jsonb_build_object('evidence', jsonb_build_object('id', a.id, 'sha256', a.content_hash, 'storage_path', a.storage_path), 'source_id', a.source_id)
    into v_def from pipeline.evidence_artifacts a
   where a.storage_path is not null and a.content_hash ~ '^[0-9a-f]{64}$' and a.source_id is not null
     and exists (select 1 from pipeline.sources s where s.id = a.source_id) limit 1;

  -- 1 ordinary invalid write: A valid, then B with missing evidence; recovery restores A
  f := gen_random_uuid(); insert into pipeline.pilot_write_validator_fixtures values (f, 'A', 1, 'active');
  insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_r1_valid', 's1621-recovery', v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', f, 'after', jsonb_build_object('value', 'A'))) returning id into v0;
  v := security.pilot_write_validate_v1(v0, 0, false);
  update pipeline.pilot_write_validator_fixtures set value = 'B' where id = f;
  insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_r1_bad', 's1621-recovery', v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', f, 'after', jsonb_build_object('value', 'B'), 'evidence', jsonb_build_object('id', gen_random_uuid(), 'sha256', repeat('0', 64)))) returning id into b1;
  v := security.pilot_write_validate_v1(b1, 0, false);
  v := security.pilot_write_recover_v1(b1);
  res := res || jsonb_build_object('case', 'ordinary_invalid_write', 'expect', 'RESTORED, row A, one validator receipt',
    'got', (v->>'code') || ', row ' || (select value from pipeline.pilot_write_validator_fixtures where id = f),
    'pass', v->>'code' = 'RESTORED' and (select value from pipeline.pilot_write_validator_fixtures where id = f) = 'A'
            and (select count(*) from pipeline.admin_control_events z where z.area = 'validator' and z.detail->>'row_id' = f::text) = 1
            and exists (select 1 from pipeline.admin_control_events z where z.area = 'validator' and z.detail->>'row_id' = f::text and z.detail->'before'->>'value' = 'B' and z.detail->'after'->>'value' = 'A'));
  -- 7 repeated recovery: nothing more happens
  v := security.pilot_write_recover_v1(b1);
  res := res || jsonb_build_object('case', 'repeated_recovery', 'expect', 'NOT_RECOVERABLE, row A, still one validator receipt', 'got', (v->>'code'),
    'pass', v->>'code' = 'NOT_RECOVERABLE' and (select value from pipeline.pilot_write_validator_fixtures where id = f) = 'A'
            and (select count(*) from pipeline.admin_control_events z where z.area = 'validator' and z.detail->>'row_id' = f::text) = 1);

  -- 2 manual lock appears
  f := gen_random_uuid(); insert into pipeline.pilot_write_validator_fixtures values (f, 'A', 1, 'active');
  insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_r2_valid', 's1621-recovery', v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', f, 'after', jsonb_build_object('value', 'A'))) returning id into v0;
  v := security.pilot_write_validate_v1(v0, 0, false);
  update pipeline.pilot_write_validator_fixtures set value = 'B' where id = f;
  insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_r2_bad', 's1621-recovery', v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', f, 'after', jsonb_build_object('value', 'B'), 'source_id', gen_random_uuid())) returning id into b1;
  v := security.pilot_write_validate_v1(b1, 0, false);
  insert into pipeline.manual_locks (entity, entity_id, field, mode) values ('course', f, 'validator_fixture_value', 'value');  -- a random fixture id, no course; rolled back
  v := security.pilot_write_recover_v1(b1);
  res := res || jsonb_build_object('case', 'manual_lock_appears', 'expect', 'MANUAL_LOCK, row B', 'got', (v->>'code') || ', row ' || (select value from pipeline.pilot_write_validator_fixtures where id = f),
    'pass', v->>'code' = 'MANUAL_LOCK' and (select value from pipeline.pilot_write_validator_fixtures where id = f) = 'B');

  -- 3 Layer 4 hold appears
  f := gen_random_uuid(); insert into pipeline.pilot_write_validator_fixtures values (f, 'A', 1, 'active');
  insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_r3_valid', 's1621-recovery', v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', f, 'after', jsonb_build_object('value', 'A'))) returning id into v0;
  v := security.pilot_write_validate_v1(v0, 0, false);
  update pipeline.pilot_write_validator_fixtures set value = 'B' where id = f;
  insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_r3_bad', 's1621-recovery', v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', f, 'after', jsonb_build_object('value', 'B'), 'source_id', gen_random_uuid())) returning id into b1;
  v := security.pilot_write_validate_v1(b1, 0, false);
  insert into pipeline.layer4_review_items (entity_type, entity_id, field_code, status) values ('validator_fixture', f, 'validator_fixture', 'pending');
  v := security.pilot_write_recover_v1(b1);
  res := res || jsonb_build_object('case', 'layer4_hold_appears', 'expect', 'LAYER4_HOLD, row B', 'got', (v->>'code') || ', row ' || (select value from pipeline.pilot_write_validator_fixtures where id = f),
    'pass', v->>'code' = 'LAYER4_HOLD' and (select value from pipeline.pilot_write_validator_fixtures where id = f) = 'B');

  -- 4 no previous valid value
  f := gen_random_uuid(); insert into pipeline.pilot_write_validator_fixtures values (f, 'B', 1, 'active');
  insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_r4_bad', 's1621-recovery', v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', f, 'after', jsonb_build_object('value', 'B'), 'source_id', gen_random_uuid())) returning id into b1;
  v := security.pilot_write_validate_v1(b1, 0, false);
  v := security.pilot_write_recover_v1(b1);
  res := res || jsonb_build_object('case', 'no_previous_valid_value', 'expect', 'NO_PREVIOUS_VALID_VALUE, row B', 'got', (v->>'code') || ', row ' || (select value from pipeline.pilot_write_validator_fixtures where id = f),
    'pass', v->>'code' = 'NO_PREVIOUS_VALID_VALUE' and (select value from pipeline.pilot_write_validator_fixtures where id = f) = 'B');

  -- 5 newer valid correction lands between validation and recovery
  f := gen_random_uuid(); insert into pipeline.pilot_write_validator_fixtures values (f, 'A', 1, 'active');
  insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_r5_valid', 's1621-recovery', v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', f, 'after', jsonb_build_object('value', 'A'))) returning id into v0;
  v := security.pilot_write_validate_v1(v0, 0, false);
  update pipeline.pilot_write_validator_fixtures set value = 'B' where id = f;
  insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_r5_bad', 's1621-recovery', v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', f, 'after', jsonb_build_object('value', 'B'), 'source_id', gen_random_uuid())) returning id into b1;
  v := security.pilot_write_validate_v1(b1, 0, false);
  update pipeline.pilot_write_validator_fixtures set value = 'C' where id = f;
  insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_r5_correction', 's1621-recovery', v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', f, 'after', jsonb_build_object('value', 'C'))) returning id into c2;
  v := security.pilot_write_recover_v1(b1);
  res := res || jsonb_build_object('case', 'newer_valid_correction_lands', 'expect', 'NEWER_VALID, row C', 'got', (v->>'code') || ', row ' || (select value from pipeline.pilot_write_validator_fixtures where id = f),
    'pass', v->>'code' = 'NEWER_VALID' and (select value from pipeline.pilot_write_validator_fixtures where id = f) = 'C'
            and (select o.state from pipeline.pilot_write_outcomes o where o.receipt_event_id = b1 order by o.id desc limit 1) = 'superseded_by_newer_valid');

  -- 6 newer invalid value lands: the chain goes back to the last valid one
  f := gen_random_uuid(); insert into pipeline.pilot_write_validator_fixtures values (f, 'A', 1, 'active');
  insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_r6_valid', 's1621-recovery', v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', f, 'after', jsonb_build_object('value', 'A'))) returning id into v0;
  v := security.pilot_write_validate_v1(v0, 0, false);
  update pipeline.pilot_write_validator_fixtures set value = 'B' where id = f;
  insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_r6_bad1', 's1621-recovery', v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', f, 'after', jsonb_build_object('value', 'B'), 'source_id', gen_random_uuid())) returning id into b1;
  v := security.pilot_write_validate_v1(b1, 0, false);
  update pipeline.pilot_write_validator_fixtures set value = 'D' where id = f;
  insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_r6_bad2', 's1621-recovery', v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', f, 'after', jsonb_build_object('value', 'D'), 'source_id', gen_random_uuid())) returning id into b2;
  v := security.pilot_write_recover_v1(b1);
  res := res || jsonb_build_object('case', 'newer_invalid_value_lands', 'expect', 'RESTORED from the first valid, row A', 'got', (v->>'code') || ', row ' || (select value from pipeline.pilot_write_validator_fixtures where id = f),
    'pass', v->>'code' = 'RESTORED' and (v->>'from_event')::bigint = v0 and (select value from pipeline.pilot_write_validator_fixtures where id = f) = 'A');

  -- switched off: would_restore, nothing written
  update pipeline.platform_toolset_settings set value = to_jsonb(0) where toolset_key = 'pipeline' and key = 'validator.recovery_writes';
  f := gen_random_uuid(); insert into pipeline.pilot_write_validator_fixtures values (f, 'A', 1, 'active');
  insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_r8_valid', 's1621-recovery', v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', f, 'after', jsonb_build_object('value', 'A'))) returning id into v0;
  v := security.pilot_write_validate_v1(v0, 0, false);
  update pipeline.pilot_write_validator_fixtures set value = 'B' where id = f;
  insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_r8_bad', 's1621-recovery', v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', f, 'after', jsonb_build_object('value', 'B'), 'source_id', gen_random_uuid())) returning id into b1;
  v := security.pilot_write_validate_v1(b1, 0, false);
  v := security.pilot_write_recover_v1(b1);
  res := res || jsonb_build_object('case', 'switched_off_would_restore', 'expect', 'WOULD_RESTORE, row B, no validator receipt', 'got', (v->>'code') || ', row ' || (select value from pipeline.pilot_write_validator_fixtures where id = f),
    'pass', v->>'code' = 'WOULD_RESTORE' and (select value from pipeline.pilot_write_validator_fixtures where id = f) = 'B'
            and not exists (select 1 from pipeline.admin_control_events z where z.area = 'validator' and z.detail->>'row_id' = f::text)
            and (select o.state from pipeline.pilot_write_outcomes o where o.receipt_event_id = b1 order by o.id desc limit 1) = 'would_restore');
  return res;
end $function$;

-- (c) the qualification pack
create or replace function security.pilot_write_validator_qualify_v1(p_run bigint default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_md5 text := security.pilot_write_validator_md5_v1();
  v_cases jsonb := '[]'::jsonb; v jsonb; v_q bigint; v_pass int; v_total int; v_missing jsonb;
  r1 uuid := gen_random_uuid(); r2 uuid := gen_random_uuid(); r3 uuid := gen_random_uuid(); r4 uuid := gen_random_uuid(); rx uuid := gen_random_uuid();
  ev record; e_old bigint; e_new bigint; e_rec bigint; e_unval bigint; v_b boolean; v_def jsonb;
  c_area constant text := 'validator_qualification';
  c_t constant text := 'pipeline.pilot_write_validator_fixtures';
begin
  select coalesce(jsonb_object_agg(area, m), '{}'::jsonb) into v_missing from (
    select l.area, jsonb_object_agg(x.part, x.n) m from (
      select o.area, p.part, count(*) n from pipeline.pilot_write_outcomes_latest_v1 o, unnest(o.missing) p(part) group by 1, 2) x
      join (select distinct area from pipeline.pilot_write_outcomes_latest_v1) l on l.area = x.area group by l.area) y;
  begin
    insert into pipeline.pilot_write_validator_fixtures (id, value, amount, status)
    values (r1, 'A', 100, 'active'), (r2, 'B', 200, 'active'), (r3, 'C', 300, 'active'), (r4, 'D', 400, 'active');
    select a.id, a.content_hash, a.storage_path, a.source_id into ev from pipeline.evidence_artifacts a
     where a.storage_path is not null and a.content_hash ~ '^[0-9a-f]{64}$' and a.source_id is not null
       and exists (select 1 from pipeline.sources s where s.id = a.source_id) limit 1;
    v_def := jsonb_build_object('evidence', jsonb_build_object('id', ev.id, 'sha256', ev.content_hash, 'storage_path', ev.storage_path), 'source_id', ev.source_id);
    update pipeline.platform_toolset_settings set value = to_jsonb(1) where toolset_key = 'pipeline' and key = 'validator.recovery_writes';

    v_cases := v_cases || security.pilot_write_validator_qcase_v1('valid', c_area, 'q_valid',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r1, 'after', jsonb_build_object('value', 'A', 'amount', 100, 'status', 'active')), 'valid/matches');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('value_differs', c_area, 'q_differs',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r2, 'after', jsonb_build_object('value', 'X', 'amount', 200)), 'invalid/value_differs');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('row_missing', c_area, 'q_missing',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', rx, 'after', jsonb_build_object('value', 'A')), 'invalid/row_missing');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('numeric_scale', c_area, 'q_scale',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r2, 'after', jsonb_build_object('value', 'B', 'amount', 200.00)), 'valid/matches');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('field_column_only', c_area, 'q_field',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r1, 'field', 'value', 'after', jsonb_build_object('value', 'A', 'amount', 999)), 'valid/matches');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('routed_without_table', c_area, 'q_routed',
      jsonb_build_object('contract', 'pilot_write_v1', 'write', 'fixture_routed', 'row_id', r1, 'after', jsonb_build_object('value', 'A')), 'valid/matches');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('older_action_receipt', c_area, 'pilot_write_v1',
      jsonb_build_object('table', c_t, 'row_id', r1, 'after', jsonb_build_object('status', 'active')), 'valid/matches');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('source_missing', c_area, 'q_src_missing',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r1, 'after', jsonb_build_object('value', 'A'), 'source_id', gen_random_uuid()), 'invalid/source_missing');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('receipt_without_source', c_area, 'q_src_absent',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r1, 'after', jsonb_build_object('value', 'A'), 'source_id', null), 'cannot_validate/receipt_incomplete');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('receipt_without_sha256', c_area, 'q_ev_nosha',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r1, 'after', jsonb_build_object('value', 'A'), 'evidence', jsonb_build_object('id', ev.id)), 'cannot_validate/receipt_incomplete');

    -- superseded: an older receipt on r3 says Z, a newer one says C (the row's value)
    insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_old', 's1621-qualification',
      v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r3, 'after', jsonb_build_object('value', 'Z'))) returning id into e_old;
    insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_new', 's1621-qualification',
      v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r3, 'after', jsonb_build_object('value', 'C'))) returning id into e_new;
    v := security.pilot_write_validate_v1(e_old, 0, false);
    v_cases := v_cases || jsonb_build_object('case', 'superseded_by_newer_valid', 'event', e_old, 'expect', 'superseded_by_newer_valid/newer_receipt_valid',
      'got', (v->>'state') || '/' || (v->>'reason'), 'pass', (v->>'state') || '/' || (v->>'reason') = 'superseded_by_newer_valid/newer_receipt_valid');

    -- recovered on re-validation: invalid, the row is repaired, then recovered
    insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_recover', 's1621-qualification',
      v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r4, 'after', jsonb_build_object('value', 'D2'))) returning id into e_rec;
    v := security.pilot_write_validate_v1(e_rec, 0, false);
    v_cases := v_cases || jsonb_build_object('case', 'before_repair', 'event', e_rec, 'expect', 'invalid/value_differs',
      'got', (v->>'state') || '/' || (v->>'reason'), 'pass', (v->>'state') || '/' || (v->>'reason') = 'invalid/value_differs');
    update pipeline.pilot_write_validator_fixtures set value = 'D2' where id = r4;
    v := security.pilot_write_validate_v1(e_rec, 0, false);
    v_cases := v_cases || jsonb_build_object('case', 'recovered_on_revalidation', 'event', e_rec, 'expect', 'recovered/matches_after_invalid',
      'got', (v->>'state') || '/' || (v->>'reason'), 'pass', (v->>'state') || '/' || (v->>'reason') = 'recovered/matches_after_invalid');

    -- cannot validate
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('no_row_named', c_area, 'q_summary',
      jsonb_build_object('contract', 'pilot_write_v1', 'write', 'q_batch_summary', 'counts', jsonb_build_object('n', 3)), 'cannot_validate/no_row_named');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('no_route', c_area, 'q_unrouted',
      jsonb_build_object('contract', 'pilot_write_v1', 'write', 'unrouted_write', 'row_id', r1, 'after', jsonb_build_object('value', 'A')), 'cannot_validate/no_route');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('queue_request', c_area, 'q_queue',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', 'search.course_refresh_requests', 'row_id', 'q', 'after', jsonb_build_object('queued', true)), 'cannot_validate/queue_request');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('target_not_registered', c_area, 'q_unregistered',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', 'pipeline.not_a_validator_target', 'row_id', r1, 'after', jsonb_build_object('value', 'A')), 'cannot_validate/target_not_registered');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('row_id_not_valid', c_area, 'q_badid',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', 'not-a-uuid', 'after', jsonb_build_object('value', 'A')), 'cannot_validate/row_id_not_valid');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('nothing_to_compare', c_area, 'q_nokeys',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r1, 'after', jsonb_build_object('unrelated', 1)), 'cannot_validate/nothing_to_compare');

    -- evidence
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('evidence_missing', c_area, 'q_ev_missing',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r1, 'after', jsonb_build_object('value', 'A'),
                         'evidence', jsonb_build_object('id', gen_random_uuid(), 'sha256', ev.content_hash)), 'invalid/evidence_missing');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('evidence_sha256_differs', c_area, 'q_ev_sha',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r1, 'after', jsonb_build_object('value', 'A'),
                         'evidence', jsonb_build_object('id', ev.id, 'sha256', repeat('0', 64))), 'invalid/evidence_sha256_differs');

    -- refused, never recorded
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('not_a_receipt', c_area, 'q_plain_event', jsonb_build_object('note', 'an ordinary event', 'contract', 'none'), 'refused/NOT_A_RECEIPT');

    -- append-only
    begin
      update pipeline.pilot_write_outcomes set reason = 'changed' where receipt_event_id = e_rec;
      v_cases := v_cases || jsonb_build_object('case', 'append_only', 'expect', 'update refused', 'got', 'update allowed', 'pass', false);
    exception when raise_exception then
      v_cases := v_cases || jsonb_build_object('case', 'append_only', 'expect', 'update refused', 'got', 'update refused', 'pass', true);
    end;

    -- a receipt without an outcome is not validated, never an outcome
    insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_unvalidated', 's1621-qualification',
      v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r1, 'after', jsonb_build_object('value', 'A'))) returning id into e_unval;
    v := security.pilot_write_outcomes_report_v1(now() - interval '1 minute');  -- fixed: the qualification's own receipts only
    v_cases := v_cases || jsonb_build_object('case', 'unvalidated_is_not_an_outcome', 'event', e_unval, 'expect', 'not_validated >= 1 and no outcome row',
      'got', coalesce(v->'by_area'->c_area->>'not_validated', '0'),
      'pass', coalesce((v->'by_area'->c_area->>'not_validated')::int, 0) >= 1 and not exists (select 1 from pipeline.pilot_write_outcomes o where o.receipt_event_id = e_unval));

    -- the C22 recovery cases (validator.recovery_writes is 1 inside this block)
    v_cases := v_cases || security.pilot_write_recovery_cases_v1();

    raise exception using errcode = 'CFQ21', message = 's1621 qualification rollback';
  exception
    when sqlstate 'CFQ21' then
      null;  -- every synthetic receipt, fixture row, lock, review item, setting and outcome is rolled back; v_cases is kept
    when others then
      v_cases := v_cases || jsonb_build_object('case', 'qualification_error', 'expect', 'no error', 'got', sqlstate || ' ' || left(sqlerrm, 300), 'pass', false);
  end;

  if exists (select 1 from pipeline.pilot_write_validator_fixtures) then raise exception 's1621: fixture rows survived the qualification'; end if;
  v_total := jsonb_array_length(v_cases);
  select count(*) into v_pass from jsonb_array_elements(v_cases) c where (c->>'pass')::boolean;
  insert into pipeline.pilot_write_validator_qualifications (validator_md5, validator_version, cases, passed, failed, verdict, results, live_missing_by_area, run_id)
  values (v_md5, 'pilot-write-validator-v2 (s1620, C58) + recovery-v1 (s1621)', v_total, v_pass, v_total - v_pass,
          case when v_pass = v_total then 'pass' else 'fail' end, v_cases, v_missing, p_run)
  returning id into v_q;
  return jsonb_build_object('ok', true, 'qualification_id', v_q, 'validator_md5', v_md5, 'cases', v_total, 'passed', v_pass,
                            'verdict', case when v_pass = v_total then 'pass' else 'fail' end, 'live_missing_by_area', v_missing,
                            'failed_cases', (select coalesce(jsonb_agg(c), '[]'::jsonb) from jsonb_array_elements(v_cases) c where not (c->>'pass')::boolean));
end $function$;

-- (b) the run
create or replace function security.pilot_write_validator_run_v1(p_kind text, p_limit integer default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_run bigint; v_md5 text; v_q bigint; v jsonb := '{}'::jsonb; v_validated int := 0; v_err int := 0; v_out int; v_rcpt int; v_by jsonb; v_ok boolean;
  v_limit int; v_minutes int; r record; w jsonb; v_restored int := 0;
begin
  if p_kind is null or p_kind not in ('batch', 'recheck', 'recover', 'qualify') then return jsonb_build_object('ok', false, 'code', 'UNKNOWN_KIND'); end if;
  -- R1: one run at a time; a second run is refused at once, never queued
  if not pg_try_advisory_xact_lock(hashtext('cf247_s1621_validator_run')) then  -- fixed: the run lock key
    insert into pipeline.pilot_write_validator_runs (kind, state, refused_code, requested_limit, finished_at)
    values (p_kind, 'refused', 'RUN_IN_PROGRESS', p_limit, now()) returning id into v_run;
    return jsonb_build_object('ok', false, 'code', 'RUN_IN_PROGRESS', 'run', v_run);
  end if;
  v_md5 := security.pilot_write_validator_md5_v1();
  -- R5: batch, recheck and recover need a passing qualification of the validator as it is now
  if p_kind <> 'qualify' then
    select q.id into v_q from pipeline.pilot_write_validator_qualifications q
     where q.validator_md5 = v_md5 and q.verdict = 'pass' order by q.id desc limit 1;
    if v_q is null and security.pipeline_num_v1('validator.require_qualification', 1) >= 1 then
      insert into pipeline.pilot_write_validator_runs (kind, state, refused_code, requested_limit, validator_md5, finished_at)
      values (p_kind, 'refused', 'NOT_QUALIFIED', p_limit, v_md5, now()) returning id into v_run;
      return jsonb_build_object('ok', false, 'code', 'NOT_QUALIFIED', 'run', v_run, 'validator_md5', v_md5);
    end if;
  end if;

  insert into pipeline.pilot_write_validator_runs (kind, state, requested_limit, validator_md5, qualification_id)
  values (p_kind, 'running', p_limit, v_md5, v_q) returning id into v_run;
  perform set_config('cf.validator_run', v_run::text, true);  -- R3: outcomes written now carry this run

  if p_kind = 'batch' then
    v := security.pilot_write_validate_batch_v1(p_limit);
    v_validated := coalesce((v->>'validated')::int, 0); v_err := coalesce((v->>'errors')::int, 0);
  elsif p_kind in ('recheck', 'recover') then
    v_limit := least(greatest(coalesce(p_limit, security.pipeline_num_v1(case p_kind when 'recheck' then 'validator.recheck_batch' else 'validator.recover_batch' end, 200)::int), 1),
                     security.pipeline_num_v1('validator.batch_size_max', 2000)::int);
    v_minutes := security.pipeline_num_v1('validator.recheck_minutes', 60)::int;
    for r in
      select l.receipt_event_id id from pipeline.pilot_write_outcomes_latest_v1 l
       where (p_kind = 'recheck' and (l.state = 'invalid' or (l.state = 'cannot_validate' and l.reason = 'validator_error'))
                                 and l.validated_at < now() - make_interval(mins => v_minutes))
          or (p_kind = 'recover' and l.state = 'invalid'
                                 and l.reason in ('evidence_missing', 'evidence_sha256_differs', 'evidence_storage_path_differs', 'source_missing', 'course_differs', 'machine_check_failed'))
       order by l.receipt_event_id desc
       limit v_limit
    loop
      begin
        w := case p_kind when 'recheck' then security.pilot_write_validate_v1(r.id, 0, false) else security.pilot_write_recover_v1(r.id) end;
        v_validated := v_validated + 1;
        if coalesce((w->>'restored')::boolean, false) then v_restored := v_restored + 1; end if;
      exception when others then
        v_err := v_err + 1;
        insert into pipeline.pilot_write_outcomes (receipt_event_id, state, reason, area, action, detail, validator_version)
        select x.id, 'cannot_validate', 'validator_error', x.area, x.action, jsonb_build_object('sqlstate', sqlstate, 'message', left(sqlerrm, 300), 'kind', p_kind), 'pilot-write-validator-v2 (s1620, C58)'
          from pipeline.admin_control_events x where x.id = r.id;
      end;
    end loop;
    v := jsonb_build_object('validated', v_validated, 'errors', v_err, 'restored', v_restored, 'limit', v_limit);
  else
    v := security.pilot_write_validator_qualify_v1(v_run);
    v_q := (v->>'qualification_id')::bigint;
  end if;
  perform set_config('cf.validator_run', '', true);

  -- R4: reconciliation from the outcome rows
  select count(*), count(distinct o.receipt_event_id) into v_out, v_rcpt from pipeline.pilot_write_outcomes o where o.run_id = v_run;
  select coalesce(jsonb_object_agg(y.state, y.n), '{}'::jsonb) into v_by from (select x.state, count(*) n from pipeline.pilot_write_outcomes x where x.run_id = v_run group by 1) y;
  v_ok := case p_kind when 'batch' then v_out = v_rcpt and v_out = v_validated + v_err
                      when 'recheck' then v_out = v_rcpt and v_out >= v_validated + v_err
                      when 'recover' then v_out >= v_validated + v_err
                      else v_out = 0 end;
  update pipeline.pilot_write_validator_runs
     set state = case when v_ok then 'done' else 'unreconciled' end, validated = v_validated, errors = v_err, outcomes = v_out, receipts = v_rcpt,
         by_state = v_by, reconciled = v_ok, result = v, qualification_id = coalesce(v_q, qualification_id), finished_at = now()
   where id = v_run;
  return jsonb_build_object('ok', true, 'run', v_run, 'kind', p_kind, 'state', case when v_ok then 'done' else 'unreconciled' end, 'reconciled', v_ok,
                            'validated', v_validated, 'errors', v_err, 'outcomes', v_out, 'by_state', v_by, 'result', v);
end $function$;

-- settings (G2); recovery writes ship off
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, unit, min_value, max_value, sort, section, used_by, reason) values
  ('pipeline', 'validator.require_qualification', 'Write validator: runs need a passing qualification',
   '1: a batch, recheck or recover run is refused (NOT_QUALIFIED) unless the validator as it is now (functions, targets, routes and settings) has passed its qualification. A pass permits runs and switches nothing on. 0: not required.',
   'number', to_jsonb(1), 'switch', 0, 1, 1107, 'Job sizes', 'security.pilot_write_validator_run_v1 (s1621)', 'CF-247 s1621: recovery and qualification harness (COORD-20261204-120 PR-D)'),
  ('pipeline', 'validator.recheck_minutes', 'Write validator: recheck an invalid outcome after',
   'A recheck run validates again receipts whose latest outcome is invalid (or a validator error) and older than this, so a lane''s own repair shows as recovered.',
   'number', to_jsonb(60), 'minutes', 5, 10080, 1108, 'Job sizes', 'security.pilot_write_validator_run_v1 (s1621)', 'CF-247 s1621: recovery and qualification harness (COORD-20261204-120 PR-D)'),
  ('pipeline', 'validator.recheck_batch', 'Write validator: receipts per recheck run',
   'How many invalid outcomes one recheck run validates again when no number is given, newest first.',
   'number', to_jsonb(200), 'receipts', 1, 2000, 1109, 'Job sizes', 'security.pilot_write_validator_run_v1 (s1621)', 'CF-247 s1621: recovery and qualification harness (COORD-20261204-120 PR-D)'),
  ('pipeline', 'validator.recover_batch', 'Write validator: receipts per recover run',
   'How many invalid writes one recover run takes when no number is given, newest first.',
   'number', to_jsonb(50), 'receipts', 1, 2000, 1113, 'Job sizes', 'security.pilot_write_validator_run_v1 (s1621)', 'CF-247 s1621: C22/D44 recovery (COORD-20261205-062)'),
  ('pipeline', 'validator.recovery_writes', 'Write validator: recovery restores values',
   '1: a recover run restores the last valid value of an invalid write while the bad value is current, with a full before-image and its own receipt (C22, D44). 0: it restores nothing and records would_restore with the row and the values. Ships at 0; switching it on is the Platform Admin''s, after the live qualification (C25).',
   'number', to_jsonb(0), 'switch', 0, 1, 1114, 'Job sizes', 'security.pilot_write_recover_v1 (s1621)', 'CF-247 s1621: C22/D44 recovery, shipped off (COORD-20261205-062)')
on conflict do nothing;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('table', 'pipeline.pilot_write_validator_runs', 'Operations', 'Admission', 'Validator runs (batch, recheck, recover, qualify) and refusals', 'active', 's1621', 'COORD-20261204-120 PR-D'),
  ('table', 'pipeline.pilot_write_validator_qualifications', 'Operations', 'Admission', 'Validator qualification packs by validator md5', 'active', 's1621', 'COORD-20261204-120 PR-D; D44'),
  ('table', 'pipeline.pilot_write_validator_fixtures', 'Operations', 'Admission', 'Qualification fixture rows (empty outside a qualification)', 'active', 's1621', 'COORD-20261204-120 PR-D'),
  ('function', 'security.pilot_write_validator_run_v1', 'Operations', 'Admission', 'Run the validator (batch, recheck, recover, qualify) with recovery invariants', 'active', 's1621', 'COORD-20261204-120 PR-D'),
  ('function', 'security.pilot_write_recover_v1', 'Operations', 'Admission', 'C22/D44 recovery of one invalid write (off: would_restore)', 'active', 's1621', 'COORD-20261205-062'),
  ('function', 'security.pilot_write_recovery_cases_v1', 'Operations', 'Admission', 'The seven C22 recovery cases and the switched-off case (rolled back)', 'active', 's1621', 'COORD-20261205-062'),
  ('function', 'security.pilot_write_validator_qualify_v1', 'Operations', 'Admission', 'Qualification pack: validator and recovery cases (rolled back)', 'active', 's1621', 'COORD-20261204-120 PR-D; D44'),
  ('function', 'security.pilot_write_validator_md5_v1', 'Operations', 'Admission', 'md5 of the validator functions, configuration and settings', 'active', 's1621', 'COORD-20261204-120 PR-D')
on conflict (kind, name) do nothing;

revoke all on function security.pilot_write_outcomes_run_id_v1(), security.pilot_write_validator_md5_v1(), security.pilot_write_recover_v1(bigint),
  security.pilot_write_validator_qcase_v1(text, text, text, jsonb, text), security.pilot_write_recovery_cases_v1(),
  security.pilot_write_validator_qualify_v1(bigint), security.pilot_write_validator_run_v1(text, integer)
  from public, anon, authenticated, service_role;
revoke all on pipeline.pilot_write_validator_runs, pipeline.pilot_write_validator_qualifications, pipeline.pilot_write_validator_fixtures
  from public, anon, authenticated, service_role;
