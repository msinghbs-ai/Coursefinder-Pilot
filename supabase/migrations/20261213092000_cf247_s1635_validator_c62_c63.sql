-- CF-247 s1635 (S2-Dev-B, 5 Dec 2026, Chat B; COORD-20261205-109 (2), (3); rulings C62, C63 under C58): withdrawals on their own proof, control
--   rows proven from the row, page_rejections registered, removal cases in the qualification pack.
--   (a) C62: a machine description withdrawal validates on its own proof: the field withdrawn as recorded (the stored value equals the receipt's
--       null), with its evidence and source (every C58 check still applies), and needs no Layer 4 decision. A target names such actions in
--       own_proof_actions; catalogue.courses names course_description_machine_withdraw_v1 (the 6 receipts 86593 to 86598).
--   (b) C63: a control-row target (proof_from_row) takes its evidence and source from the target row, the live row or, for a removal, the row
--       as recorded in before: row_evidence_column, and row_source_column or else the evidence artifact's own source. Its receipt must carry the
--       parts receipt_requires names (decision and reverse). Its failures carry their own reasons (row_evidence_*, row_source_missing), which
--       recovery (s1621) does not act on, so a queue row is never restored. pipeline.locked_field_updates (s1633; 37 receipts) becomes one.
--   (c) pipeline.page_rejections is registered: removals by its primary key (course_id, url), a control row whose evidence is evidence_id and
--       whose source is that evidence artifact's own source (the table has no source id); a removal needs decision, reverse, evidence and source.
--   (d) The qualification pack (security.pilot_write_validator_qualify_v1) gains five removal cases on a new keyed fixture table
--       pipeline.pilot_write_validator_key_fixtures (empty outside a qualification, like s1621's fixtures).
--   The validator md5 changes, so any earlier qualification would not count (there are none). validator.recovery_writes and
--   validator.unattended_writes stay 0.
-- Replaces: security.pilot_write_validate_v1 as shipped by s1632 and security.pilot_write_validator_qualify_v1 as shipped by s1621 (same
--   signatures, owner and grants; replaced in place).
-- Retires: nothing.
-- One new table (fixtures only, empty), five nullable or defaulted columns on this lane's targets table, target rows updated or added. No job or
-- setting. pipeline.page_rejections and pipeline.locked_field_updates are only read. No reader, controller or pilot write path is changed; no
-- other chat's function is touched. Nothing dropped or deleted. Consumer APIs untouched (G3).

do $pre$
begin
  if md5(pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure)) <> '227a63d50fe37ee5fe8cb5d1332e1a8e' then
    raise exception 'CF247_S1635_PRECHECK: security.pilot_write_validate_v1 is not the s1632 definition';
  end if;
  if md5(pg_get_functiondef('security.pilot_write_receipt_target_v1(jsonb,text,text)'::regprocedure)) <> 'c5d7177a2b7e2811838b15031405e187' then
    raise exception 'CF247_S1635_PRECHECK: security.pilot_write_receipt_target_v1 is not the s1632 definition';
  end if;
  if md5(pg_get_functiondef('security.pilot_write_validator_qualify_v1(bigint)'::regprocedure)) <> '01d06e2be8e145bf7f91d33ef26c09f7' then
    raise exception 'CF247_S1635_PRECHECK: security.pilot_write_validator_qualify_v1 is not the s1621 definition';
  end if;
  if not exists (select 1 from pipeline.pilot_write_validator_targets where table_name = 'pipeline.locked_field_updates') then
    raise exception 'CF247_S1635_PRECHECK: s1633 (pipeline.locked_field_updates target) is not applied';
  end if;
  if (select pg_get_indexdef(i.indexrelid) from pg_index i where i.indrelid = 'pipeline.page_rejections'::regclass and i.indisprimary)
     is distinct from 'CREATE UNIQUE INDEX page_rejections_pkey ON pipeline.page_rejections USING btree (course_id, url)' then
    raise exception 'CF247_S1635_PRECHECK: pipeline.page_rejections primary key is not (course_id, url)';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1635_PRECHECK: a validator write switch is on';
  end if;
end
$pre$;

-- (a), (b) target configuration
alter table pipeline.pilot_write_validator_targets
  add column own_proof_actions text[] not null default '{}',
  add column proof_from_row boolean not null default false,
  add column row_evidence_column text,
  add column row_source_column text,
  add column receipt_requires text[] not null default '{}' check (receipt_requires <@ '{decision,reverse}'::text[]);
alter table pipeline.pilot_write_validator_targets
  add constraint pilot_write_validator_targets_proof_from_row_needs_evidence check (not proof_from_row or row_evidence_column is not null);
comment on column pipeline.pilot_write_validator_targets.own_proof_actions is
  'CF-247 s1635 (C62): receipt actions that withdraw the compared field (after null) and pass the machine check on their own proof, with no Layer 4 decision.';
comment on column pipeline.pilot_write_validator_targets.proof_from_row is
  'CF-247 s1635 (C63): a control row: evidence and source come from the target row (for a removal, the before row), not the receipt.';
comment on column pipeline.pilot_write_validator_targets.row_evidence_column is 'CF-247 s1635 (C63): the control row''s evidence column.';
comment on column pipeline.pilot_write_validator_targets.row_source_column is
  'CF-247 s1635 (C63): the control row''s source column; null: the source is the evidence artifact''s own source.';
comment on column pipeline.pilot_write_validator_targets.receipt_requires is 'CF-247 s1635 (C63): receipt parts a control-row write must carry (decision, reverse).';

update pipeline.pilot_write_validator_targets set own_proof_actions = '{course_description_machine_withdraw_v1}'
 where table_name = 'catalogue.courses';
update pipeline.pilot_write_validator_targets
   set proof_from_row = true, row_evidence_column = 'evidence_id', row_source_column = 'source_id', receipt_requires = '{decision,reverse}',
       note = note || '; C63 control row: evidence and source from the row, receipt needs decision and reverse (s1635)'
 where table_name = 'pipeline.locked_field_updates';

-- (c) page_rejections
insert into pipeline.pilot_write_validator_targets (table_name, id_column, kind, consumer_scope, key_columns, absent_requires,
                                                    proof_from_row, row_evidence_column, row_source_column, receipt_requires, note)
values ('pipeline.page_rejections', 'course_id', 'value', 'none', '{course_id,url}', '{decision,reverse,evidence,source}',
        true, 'evidence_id', null, '{decision,reverse}',
        'CF-247 s1635 (C63): page rejections; removals proven by the row being absent by (course_id, url); evidence from the row, source from that evidence artifact');

-- (d) keyed qualification fixtures
create table pipeline.pilot_write_validator_key_fixtures (
  k1 text not null,
  k2 text not null,
  value text,
  primary key (k1, k2)
);
comment on table pipeline.pilot_write_validator_key_fixtures is 'CF-247 s1635: keyed fixture rows for the validator qualification''s removal cases. Rows exist only inside the qualification''s rolled-back sub-transaction; the table is empty at all other times.';
alter table pipeline.pilot_write_validator_key_fixtures enable row level security;
revoke all on pipeline.pilot_write_validator_key_fixtures from public, anon, authenticated, service_role;
insert into pipeline.pilot_write_validator_targets (table_name, id_column, kind, consumer_scope, key_columns, absent_requires, note)
values ('pipeline.pilot_write_validator_key_fixtures', 'k1', 'value', 'none', '{k1,k2}', '{decision,reverse}',
        'qualification keyed fixtures only (s1635)');
insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('table', 'pipeline.pilot_write_validator_key_fixtures', 'Operations', 'Admission', 'Keyed qualification fixture rows for removal cases (empty outside a qualification)', 'active', 's1635', 'COORD-20261205-109');

-- (a), (b) the validator
create or replace function security.pilot_write_validate_v1(p_event bigint, p_depth integer default 0, p_consumer boolean default true)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  c_version constant text := 'pilot-write-validator-v5 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63)';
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
  v_prow jsonb; v_pev text;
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
        if v_state is null and t.proof_from_row then
          v_prow := e.detail->'before';
          -- s1635 (C63): a control-row target takes its evidence and source from the target row (for a removal, the removed row as recorded in before): its source column, or else its evidence artifact's own source
          v_pev := nullif(v_prow->>t.row_evidence_column, '');
          v_ev := case when v_pev is null then 'not_cited' when v_pev !~ c_uuid then 'missing'
                       else coalesce((select case when coalesce(a.content_hash, '') = '' then 'no_sha256_cited' else 'matches' end from pipeline.evidence_artifacts a where a.id = v_pev::uuid), 'missing') end;
          v_src := case when t.row_source_column is not null then nullif(v_prow->>t.row_source_column, '')
                        when v_pev ~ c_uuid then (select a.source_id::text from pipeline.evidence_artifacts a where a.id = v_pev::uuid) end;
          v_checks := v_checks || jsonb_build_object('evidence', v_ev, 'proof_from_row', jsonb_build_object('evidence_id', v_pev, 'source_id', v_src,
            'source_from', case when t.row_source_column is null then 'evidence' else 'row' end));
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

  if v_state is null and t.proof_from_row and v_row is not null then
    v_prow := v_row;
    -- s1635 (C63): a control-row target takes its evidence and source from the target row (the live row): its source column, or else its evidence artifact's own source
    v_pev := nullif(v_prow->>t.row_evidence_column, '');
    v_ev := case when v_pev is null then 'not_cited' when v_pev !~ c_uuid then 'missing'
                 else coalesce((select case when coalesce(a.content_hash, '') = '' then 'no_sha256_cited' else 'matches' end from pipeline.evidence_artifacts a where a.id = v_pev::uuid), 'missing') end;
    v_src := case when t.row_source_column is not null then nullif(v_prow->>t.row_source_column, '')
                  when v_pev ~ c_uuid then (select a.source_id::text from pipeline.evidence_artifacts a where a.id = v_pev::uuid) end;
    v_checks := v_checks || jsonb_build_object('evidence', v_ev, 'proof_from_row', jsonb_build_object('evidence_id', v_pev, 'source_id', v_src,
      'source_from', case when t.row_source_column is null then 'evidence' else 'row' end));
    if 'decision' = any (t.receipt_requires) and coalesce(e.detail->>'decision', '') = '' then v_missing := v_missing || 'decision'::text; end if;
    if 'reverse' = any (t.receipt_requires) and coalesce(e.detail->>'reverse', '') = '' then v_missing := v_missing || 'reverse'::text; end if;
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
      v_state := 'invalid'; v_reason := case when t.proof_from_row then 'row_evidence_' else 'evidence_' end || v_ev;
    elsif v_checks->>'source' = 'missing' then
      v_state := 'invalid'; v_reason := case when t.proof_from_row then 'row_source_missing' else 'source_missing' end;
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
    elsif t.machine_check = 'review_item_decided' and e.action = any (t.own_proof_actions) and cardinality(v_keys) = 1 and v_exp -> v_keys[1] = 'null'::jsonb then
      -- s1635 (C62): a machine withdrawal validates on its own proof: the field withdrawn as recorded, with its evidence and source; no Layer 4 decision
      v_checks := v_checks || jsonb_build_object('machine_check', 'withdrawal_own_proof');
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

-- (d) the qualification pack with removal cases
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
  c_k constant text := 'pipeline.pilot_write_validator_key_fixtures';
  k1 text := 'q' || substr(md5(random()::text), 1, 8);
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

    -- s1635: removals (C54, s1632) on the keyed fixture table
    insert into pipeline.pilot_write_validator_key_fixtures (k1, k2, value) values (k1, 'present', 'A'), (k1, 'changed', 'B');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('removal_absent', c_area, 'q_rm_absent',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_k, 'after', null, 'decision', 'q', 'reverse', 'q',
                         'before', jsonb_build_object('k1', k1, 'k2', 'gone', 'value', 'A')), 'valid/row_absent');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('removal_still_present', c_area, 'q_rm_present',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_k, 'after', null, 'decision', 'q', 'reverse', 'q',
                         'before', jsonb_build_object('k1', k1, 'k2', 'present', 'value', 'A')), 'invalid/row_still_present');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('removal_set_again', c_area, 'q_rm_changed',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_k, 'after', null, 'decision', 'q', 'reverse', 'q',
                         'before', jsonb_build_object('k1', k1, 'k2', 'changed', 'value', 'A')), 'cannot_validate/row_set_again');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('removal_without_reverse', c_area, 'q_rm_noreverse',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_k, 'after', null, 'decision', 'q',
                         'before', jsonb_build_object('k1', k1, 'k2', 'gone2', 'value', 'A')), 'cannot_validate/receipt_incomplete');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('keyed_target_not_removal', c_area, 'q_rm_keyed',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_k, 'row_id', k1, 'after', jsonb_build_object('value', 'A')), 'cannot_validate/key_target_not_removal');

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
  if exists (select 1 from pipeline.pilot_write_validator_key_fixtures) then raise exception 's1635: key fixture rows survived the qualification'; end if;
  v_total := jsonb_array_length(v_cases);
  select count(*) into v_pass from jsonb_array_elements(v_cases) c where (c->>'pass')::boolean;
  insert into pipeline.pilot_write_validator_qualifications (validator_md5, validator_version, cases, passed, failed, verdict, results, live_missing_by_area, run_id)
  values (v_md5, 'pilot-write-validator-v5 (s1620 to s1635) + recovery-v1 (s1621)', v_total, v_pass, v_total - v_pass,
          case when v_pass = v_total then 'pass' else 'fail' end, v_cases, v_missing, p_run)
  returning id into v_q;
  return jsonb_build_object('ok', true, 'qualification_id', v_q, 'validator_md5', v_md5, 'cases', v_total, 'passed', v_pass,
                            'verdict', case when v_pass = v_total then 'pass' else 'fail' end, 'live_missing_by_area', v_missing,
                            'failed_cases', (select coalesce(jsonb_agg(c), '[]'::jsonb) from jsonb_array_elements(v_cases) c where not (c->>'pass')::boolean));
end $function$;

-- execute stays owner only (as s1620 and s1621)
revoke all on function security.pilot_write_validate_v1(bigint, integer, boolean), security.pilot_write_validator_qualify_v1(bigint)
  from public, anon, authenticated, service_role;
