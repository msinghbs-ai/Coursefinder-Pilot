-- CF-247 s1632 (S2-Dev-B, 5 Dec 2026, Chat B; COORD-20261205-106 (3)(a); ruling C54 under C58): the write validator proves a removal by the row
--   being absent.
--   A removal receipt has after = null and the removed row in before. Until now the validator could not name its row (no row_id), so every one
--   was cannot_validate / no_row_named: the 7,589 manual_lock_release_all receipts of 5 Dec 07:17 (Platform Admin 07:15, "All 7,589 locks";
--   each carries the decision and a reverse statement; pipeline.manual_locks holds 0 rows now).
--   (a) pipeline.pilot_write_validator_targets gains key_columns (the columns of the before row that name a row, for a table with no single id)
--       and absent_requires (null: removals on that table are not validated; else the receipt parts a removal must carry, from decision,
--       reverse, evidence and source). pipeline.manual_locks is registered with key (entity, entity_id, field), its primary key, and requires
--       decision and reverse (a lock is a control row: it has no evidence or source of its own).
--   (b) security.pilot_write_receipt_target_v1: a removal on a table with key_columns is named by those columns of before (kind absent); any other
--       receipt on such a table is key_target_not_removal (cannot_validate), so a keyed table is never read by a partial key. Every other receipt
--       resolves exactly as before.
--   (c) security.pilot_write_validate_v1: a removal is valid (reason row_absent) when no row has that key and every required part is present;
--       a required part missing gives cannot_validate (receipt_incomplete) naming it; cited evidence missing or differing, or a cited source not
--       registered, is invalid (removal_evidence_*, removal_source_missing) where the table requires them; a row with the key present and equal
--       to before is invalid (row_still_present); present but changed, or written again by a newer receipt, is cannot_validate (row_set_again,
--       row_written_again_by_newer_receipt). Recorded in checks.absent. Other receipts are validated exactly as in s1631.
--   Recovery (s1621) is unchanged: it acts only on its own list of failure reasons, none of which a removal produces, so it never restores a
--   removed row. The validator md5 changes (targets and functions), so any earlier qualification would not count (there are none).
--   validator.recovery_writes and validator.unattended_writes stay 0.
-- Replaces: security.pilot_write_receipt_target_v1 as shipped by s1620 and security.pilot_write_validate_v1 as shipped by s1631 (same signatures,
--   owner and grants; replaced in place).
-- Retires: nothing.
-- No new table, job or setting; two nullable columns on this lane's own targets table. No reader, controller or pilot write path is changed; no
-- other chat's function is touched; pipeline.manual_locks is only read. Nothing dropped or deleted. Consumer APIs untouched (G3).

do $pre$
begin
  if md5(pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure)) <> 'a81622586a5fabe84567eecfbbb3db9a' then
    raise exception 'CF247_S1632_PRECHECK: security.pilot_write_validate_v1 is not the s1631 definition';
  end if;
  if md5(pg_get_functiondef('security.pilot_write_receipt_target_v1(jsonb,text,text)'::regprocedure)) <> '13c04852b3b5b2c91bace97ad795bb4d' then
    raise exception 'CF247_S1632_PRECHECK: security.pilot_write_receipt_target_v1 is not the s1620 definition';
  end if;
  if md5(pg_get_functiondef('security.pilot_write_validator_md5_v1'::regproc)) <> '7628fbe583d3a9e46311777cea008fb8' then
    raise exception 'CF247_S1632_PRECHECK: security.pilot_write_validator_md5_v1 is not the s1621 definition';
  end if;
  if (select pg_get_indexdef(i.indexrelid) from pg_index i where i.indrelid = 'pipeline.manual_locks'::regclass and i.indisprimary)
     is distinct from 'CREATE UNIQUE INDEX manual_locks_pkey ON pipeline.manual_locks USING btree (entity, entity_id, field)' then
    raise exception 'CF247_S1632_PRECHECK: pipeline.manual_locks primary key is not (entity, entity_id, field)';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1632_PRECHECK: a validator write switch is on';
  end if;
end
$pre$;

-- (a) keyed targets and removals
alter table pipeline.pilot_write_validator_targets
  add column key_columns text[] check (key_columns is null or cardinality(key_columns) between 1 and 8),
  add column absent_requires text[] check (absent_requires is null or absent_requires <@ '{decision,reverse,evidence,source}'::text[]);
alter table pipeline.pilot_write_validator_targets
  add constraint pilot_write_validator_targets_absent_needs_key check (absent_requires is null or key_columns is not null);
comment on column pipeline.pilot_write_validator_targets.key_columns is
  'CF-247 s1632 (C54): columns of a removal receipt''s before row that name the row, for a table with no single id; such a table is read only for removals.';
comment on column pipeline.pilot_write_validator_targets.absent_requires is
  'CF-247 s1632 (C54): null, removals on this table are not validated; else the receipt parts a removal must carry (decision, reverse, evidence, source).';

insert into pipeline.pilot_write_validator_targets (table_name, id_column, kind, consumer_scope, key_columns, absent_requires, note)
values ('pipeline.manual_locks', 'entity_id', 'value', 'none', '{entity,entity_id,field}', '{decision,reverse}',
        'CF-247 s1632 (C54): manual locks; removals proven by the lock being absent by its primary key; a lock is a control row with no evidence or source of its own');

-- (b) the target of a removal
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
    -- s1632 (C54): a removal (after null, a before row) on a table registered with key_columns is named by those columns of the before row
    if jsonb_typeof(p_detail->'before') = 'object' and v_table is not null then
      select * into t from pipeline.pilot_write_validator_targets x where x.table_name = v_table;
      if t.key_columns is not null
         and not exists (select 1 from unnest(t.key_columns) c where coalesce(p_detail->'before'->>c, '') = '') then
        return jsonb_build_object('table', t.table_name, 'kind', 'absent', 'field', v_field,
                                  'key', (select jsonb_object_agg(c, p_detail->'before'->c) from unnest(t.key_columns) c),
                                  'row', (select string_agg(p_detail->'before'->>c, '|' order by u.n) from unnest(t.key_columns) with ordinality u(c, n)));
      end if;
    end if;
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
  if t.key_columns is not null then return jsonb_build_object('reason', 'key_target_not_removal', 'table', v_table, 'row', v_row, 'field', v_field); end if;  -- s1632: a keyed table is only read for removals
  return jsonb_build_object('table', t.table_name, 'row', v_row, 'field', v_field, 'kind', t.kind);
end $function$;

-- (c) the validator proves a removal by the row being absent
create or replace function security.pilot_write_validate_v1(p_event bigint, p_depth integer default 0, p_consumer boolean default true)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  c_version constant text := 'pilot-write-validator-v4 (s1620, C58; s1631 source correction; s1632 row absent)';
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
  v_corr_id bigint; v_corr jsonb; v_corr_ev text; v_corr_why text;
  v_where text; v_kcols integer;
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
  -- s1631: a receipt_source_correction event completing this receipt replaces its cited source, but only when it is anchored to the
  -- receipt's own evidence: it names the source the receipt cites and the receipt's evidence, that evidence artifact's own source is the
  -- corrected one, and that source exists. The newest correction counts. Rejected or applied, it is recorded in checks.source_correction.
  select x.id, x.detail into v_corr_id, v_corr
    from pipeline.admin_control_events x
   where x.action = 'receipt_source_correction' and x.detail->>'completes_event' = p_event::text and x.id > p_event
   order by x.id desc limit 1;
  if v_corr_id is not null then
    v_corr_ev := coalesce(nullif(e.detail->'evidence'->>'id', ''), nullif(e.detail->>'evidence_id', ''));
    v_corr_why := case
      when coalesce(v_corr->>'source_id', '') !~ c_uuid then 'source_id_not_valid'
      when (v_corr->>'source_id_cited') is distinct from v_src then 'cited_source_differs'
      when v_corr_ev is null or v_corr_ev !~ c_uuid or (v_corr->>'evidence_id') is distinct from v_corr_ev then 'evidence_differs'
      when not exists (select 1 from pipeline.evidence_artifacts a where a.id = v_corr_ev::uuid and a.source_id = (v_corr->>'source_id')::uuid)
        then 'evidence_source_differs'
      when not exists (select 1 from pipeline.sources s where s.id = (v_corr->>'source_id')::uuid) then 'source_missing'
    end;
    v_checks := v_checks || jsonb_build_object('source_correction',
      jsonb_build_object('event', v_corr_id, 'source_id_cited', v_src, 'source_id', v_corr->>'source_id', 'applied', v_corr_why is null)
      || case when v_corr_why is null then '{}'::jsonb else jsonb_build_object('rejected', v_corr_why) end);
    if v_corr_why is null then v_src := v_corr->>'source_id'; end if;
  end if;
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
    if tg->>'kind' = 'absent' then
      -- s1632 (C54): a removal receipt is proven by the row being absent by the target's key_columns, with the parts absent_requires names
      v_keys := t.key_columns;
      v_exp := tg->'key';
      if t.absent_requires is null then
        v_state := 'cannot_validate'; v_reason := 'removal_not_validated';
      else
        select string_agg(format('x.%I = ($1->>%L)::%s', c, c, format_type(a.atttypid, a.atttypmod)), ' and ' order by c), count(a.attname)
          into v_where, v_kcols
          from unnest(t.key_columns) c
          left join pg_attribute a on a.attrelid = t.table_name::regclass and a.attname = c and a.attnum > 0 and not a.attisdropped;
        if v_kcols <> cardinality(t.key_columns) then
          v_state := 'cannot_validate'; v_reason := 'id_column_missing';
        else
          begin
            execute format('select to_jsonb(x) from %s x where %s', t.table_name::regclass, v_where) into v_row using tg->'key';
          exception when invalid_text_representation or datatype_mismatch then
            v_state := 'cannot_validate'; v_reason := 'row_id_not_valid';
          end;
        end if;
        if v_state is null then
          if 'decision' = any (t.absent_requires) and coalesce(e.detail->>'decision', '') = '' then v_missing := v_missing || 'decision'::text; end if;
          if 'reverse' = any (t.absent_requires) and coalesce(e.detail->>'reverse', '') = '' then v_missing := v_missing || 'reverse'::text; end if;
          if 'evidence' = any (t.absent_requires) then
            if v_ev = 'not_cited' then v_missing := v_missing || 'evidence'::text;
            elsif v_ev = 'no_sha256_cited' then v_missing := v_missing || 'evidence_sha256'::text; end if;
          end if;
          if 'source' = any (t.absent_requires) then
            if v_src is null then v_missing := v_missing || 'source'::text;
            elsif v_src !~ c_uuid or not exists (select 1 from pipeline.sources s where s.id = v_src::uuid) then v_checks := v_checks || jsonb_build_object('source', 'missing');
            else v_checks := v_checks || jsonb_build_object('source', 'exists'); end if;
          end if;
          v_checks := v_checks || jsonb_build_object('absent', jsonb_build_object('key', tg->'key', 'row', case when v_row is null then 'absent' else 'present' end));
          if 'evidence' = any (t.absent_requires) and v_ev in ('missing', 'sha256_differs', 'storage_path_differs') then
            v_state := 'invalid'; v_reason := 'removal_evidence_' || v_ev;
          elsif v_checks->>'source' = 'missing' then
            v_state := 'invalid'; v_reason := 'removal_source_missing';
          elsif v_row is not null then
            v_obs := v_row;
            if exists (select 1 from jsonb_object_keys(e.detail->'before') k where v_row ? k and (v_row->k) is distinct from (e.detail->'before'->k)) then
              v_state := 'cannot_validate'; v_reason := 'row_set_again';
            elsif exists (select 1 from pipeline.admin_control_events z
                           where z.id > p_event and (z.detail->>'contract' = 'pilot_write_v1' or z.action = 'pilot_write_v1')
                             and z.detail->>'table' = t.table_name and jsonb_typeof(z.detail->'after') = 'object' and (z.detail->'after') @> (tg->'key')) then
              v_state := 'cannot_validate'; v_reason := 'row_written_again_by_newer_receipt';
            else
              v_state := 'invalid'; v_reason := 'row_still_present';
            end if;
          elsif cardinality(v_missing) > 0 then
            v_state := 'cannot_validate'; v_reason := 'receipt_incomplete';
          else
            v_state := case when p.state = 'invalid' then 'recovered' else 'valid' end;
            v_reason := 'row_absent';
          end if;
        end if;
      end if;
    elsif t.kind = 'queue' then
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

-- execute stays owner only (as s1620)
revoke all on function security.pilot_write_receipt_target_v1(jsonb, text, text), security.pilot_write_validate_v1(bigint, integer, boolean)
  from public, anon, authenticated, service_role;
