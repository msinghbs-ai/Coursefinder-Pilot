-- CF-247 s1649 (S2-Dev-C, 5 Dec 2026, taking over from S2-Dev-B; COORD-20261205-169, ruling C70 (COORD-20261205-146); C58): write validator v6.
--   Coordination's diagnosis (COORD-146): pilot writes never create a refresh revision, so every pilot course write stopped at
--   refresh_not_acknowledged (1,472); deactivation receipts (C44 supersedes, fees set inactive) stopped at consumer_not_showing (1,080) though
--   not showing is the right state; and some invalids were false alarms where a later receipted write changed a status column the earlier
--   write did not own. Last hour before this release: valid 17, cannot_validate 736.
--   (a) C70 (a): a course write with no refresh revision for its course since the receipt proves delivery by the stored consumer items rebuilt
--       after the write: security.sync_item_readback_v1 shows the stored Website v2 and Zoho items equal to the live builders, each stored at or
--       after the receipt (or the course not published there / not in Zoho's countries), plus v3 showing through the target's read-back where it
--       has one. A revision requested since the receipt and not yet acknowledged still waits (refresh_not_acknowledged), as before; an
--       acknowledged one is proven as before. Recorded in checks.refresh (acknowledged, no_revision) and checks.stored_rebuilt.
--   (b) C70 (b): a receipt whose after.status is one of its target's status_off_values (new column; fees inactive or superseded, intakes
--       inactive or withdrawn, English withdrawn, links inactive or deprecated), with the row still in such a state, validates when the target's
--       v3 read-back does not admit it (class not_admitted, or the course not served) and the stored items equal the live builders (which build
--       from active rows only), so they do not carry the value. No refresh revision is needed for a withdrawal. Failure: consumer_still_carries.
--   (c) C70 (c): compare only the fields the write owned. A compared key that is one of its target's status_keys (new column) and differs from
--       the row is released when a newer pilot write receipt on the same row carries that key with the row's current value (the later receipted
--       write owns it now). The receipt's own named field is never released. Recorded in checks.owned (released keys and the receipt for each).
--       Any other difference still counts (value_differs, or superseded_by_newer_valid as before).
--   (d) The qualification pack gains two fixture cases for (c): owned_status_released (valid/matches) and owned_status_not_released
--       (invalid/value_differs). (a) and (b) read live consumers, so they are proven by the rolled-back integration test
--       supabase/tests/s1649_validator_c70.sql on live receipts and by the post-release re-validation.
--   The validator md5 changes (function and targets), so the passing qualification id 2 (md5 e64f35f1) no longer counts and the standing jobs
--   pause (R5) until a new qualification run passes; that run follows the deploy. validator.recovery_writes and validator.unattended_writes
--   stay 0; recovery is not changed and never runs from a job.
-- Replaces: security.pilot_write_validate_v1 as shipped by s1635 (md5 af883f5b189af47dcd9b4ba8cc766c50) and
--           security.pilot_write_validator_qualify_v1 as shipped by s1635 (md5 829640dca9eefcc00a5c1b90efced440), in place by exact replacements,
--           each found once (same signatures, owner and grants).
-- Retires: the refresh-revision-only delivery proof for pilot course writes (C70 a) and the showing-only proof for withdrawals (C70 b).
-- Two nullable columns on this lane's targets table and their values. No new table, job or setting. No reader, controller or pilot write path is
-- changed; no other chat's function is touched. Nothing dropped or deleted. Consumer APIs untouched (G3).

do $pre$
begin
  if md5(pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure)) <> 'af883f5b189af47dcd9b4ba8cc766c50' then
    raise exception 'CF247_S1649_PRECHECK: security.pilot_write_validate_v1 is not the s1635 definition';
  end if;
  if md5(pg_get_functiondef('security.pilot_write_validator_qualify_v1(bigint)'::regprocedure)) <> '829640dca9eefcc00a5c1b90efced440' then
    raise exception 'CF247_S1649_PRECHECK: security.pilot_write_validator_qualify_v1 is not the s1635 definition';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1649_PRECHECK: a validator write switch is on';
  end if;
end
$pre$;

-- (b), (c) configuration: which status columns a later receipted write may own, and which statuses take a row out of the consumers
alter table pipeline.pilot_write_validator_targets add column if not exists status_keys text[];
alter table pipeline.pilot_write_validator_targets add column if not exists status_off_values text[];
comment on column pipeline.pilot_write_validator_targets.status_keys is
  'CF-247 s1649 (C70 c): status columns of this table that a newer pilot write receipt on the same row may own; such a key is not counted against an earlier receipt when the newer receipt carries the row''s current value';
comment on column pipeline.pilot_write_validator_targets.status_off_values is
  'CF-247 s1649 (C70 b): statuses that take a row out of the consumers; a receipt setting one validates when v3 does not admit the row and the stored items equal the live builders';

update pipeline.pilot_write_validator_targets set status_keys = array['status'], status_off_values = array['inactive', 'superseded'] where table_name = 'catalogue.course_fees';
update pipeline.pilot_write_validator_targets set status_keys = array['status'], status_off_values = array['inactive', 'withdrawn'] where table_name = 'catalogue.course_intakes';
update pipeline.pilot_write_validator_targets set status_keys = array['status'], status_off_values = array['withdrawn'] where table_name = 'catalogue.course_english_requirements';
update pipeline.pilot_write_validator_targets set status_keys = array['status'] where table_name = 'catalogue.course_entry_requirements';
update pipeline.pilot_write_validator_targets set status_keys = array['status', 'is_primary'], status_off_values = array['inactive', 'deprecated'] where table_name = 'catalogue.course_links';
update pipeline.pilot_write_validator_targets set status_keys = array['publication_status', 'lifecycle_status'] where table_name = 'catalogue.courses';
update pipeline.pilot_write_validator_targets set status_keys = array['status'] where table_name = 'pipeline.pilot_write_validator_fixtures';

do $s1649$
declare d text; o text; n text;
  procedure_once constant text := 'not found once';
begin
  d := pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure);

  -- the version
  o := $o$c_version constant text := 'pilot-write-validator-v5 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63)';$o$;
  n := $n$c_version constant text := 'pilot-write-validator-v6 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63; s1649 C70)';$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1649: version %', procedure_once; end if;
  d := replace(d, o, n);

  -- new variables
  o := $o$  v_prow jsonb; v_pev text;$o$;
  n := $n$  v_prow jsonb; v_pev text;
  v_off boolean; v_rr_any boolean; v_rr_ack boolean; v_rel text[] := '{}'; v_relby jsonb := '{}'::jsonb;$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1649: declarations %', procedure_once; end if;
  d := replace(d, o, n);

  -- (c) compare only the fields the write owned
  o := $o$      select coalesce(array_agg(k order by k), '{}') into v_bad from unnest(v_keys) k where (v_row->k) is distinct from (v_exp->k);
$o$;
  n := $n$      select coalesce(array_agg(k order by k), '{}') into v_bad from unnest(v_keys) k where (v_row->k) is distinct from (v_exp->k);
      -- s1649 (C70 c): a status column a newer receipted write on the same row set to the row's current value is that write's, not this one's
      if cardinality(v_bad) > 0 and cardinality(t.status_keys) > 0 then
        select coalesce(array_agg(z.k order by z.k), '{}'), coalesce(jsonb_object_agg(z.k, z.id), '{}'::jsonb) into v_rel, v_relby
          from (select k, (select x.id from pipeline.admin_control_events x
                            where x.id > p_event and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')
                              and (x.detail->>'row_id' = tg->>'row' or x.detail->>'entity_id' = tg->>'row')
                              and jsonb_typeof(x.detail->'after') = 'object' and (x.detail->'after') ? k and (x.detail->'after'->k) = (v_row->k)
                            order by x.id desc limit 1) id
                  from unnest(v_bad) k
                 where k = any (t.status_keys) and k is distinct from tg->>'field') z
         where z.id is not null;
        if cardinality(v_rel) > 0 then
          v_keys := array(select k from unnest(v_keys) k where not (k = any (v_rel)));
          v_bad := array(select k from unnest(v_bad) k where not (k = any (v_rel)));
          v_checks := v_checks || jsonb_build_object('owned', jsonb_build_object('released', to_jsonb(v_rel), 'by', v_relby));
        end if;
      end if;
$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1649: owned keys %', procedure_once; end if;
  d := replace(d, o, n);

  -- (a), (b) delivery proof for a course-facing write
  o := $o$  if v_state is null and t.consumer_scope = 'course' then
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
  end if;$o$;
  n := $n$  if v_state is null and t.consumer_scope = 'course' then
    -- s1649 (C70 b): a receipt that takes its row out of the consumers, the row still out
    v_off := cardinality(t.status_off_values) > 0 and (e.detail->'after'->>'status') = any (t.status_off_values)
             and (v_row->>'status') = any (t.status_off_values);
    v_rr_ack := exists (select 1 from pipeline.refresh_revisions r
                         where r.course_id = v_course::uuid and r.state = 'acknowledged' and r.acknowledged_at >= e.created_at);
    v_rr_any := v_rr_ack or exists (select 1 from pipeline.refresh_revisions r where r.course_id = v_course::uuid and r.requested_at >= e.created_at);
    if not coalesce(v_off, false) and not v_rr_ack and v_rr_any then
      -- a revision requested since the receipt is not acknowledged yet: wait for it (as before)
      v_checks := v_checks || jsonb_build_object('refresh', 'not_acknowledged');
      v_missing := v_missing || 'refresh_acknowledged'::text; v_state := 'cannot_validate'; v_reason := 'refresh_not_acknowledged';
    else
      v_checks := v_checks || jsonb_build_object('refresh', case when coalesce(v_off, false) then 'not_required_withdrawal' when v_rr_ack then 'acknowledged' else 'no_revision' end);
      if not p_consumer then
        return jsonb_build_object('ok', true, 'deferred', true, 'event', p_event, 'reason', 'consumer_readback_budget');
      end if;
      select jsonb_build_object('website', s.website, 'zoho', s.zoho, 'website_stored_at', s.website_stored_at, 'zoho_stored_at', s.zoho_stored_at)
        into v_cons from security.sync_item_readback_v1(array[v_course::uuid]) s limit 1;
      v_ok := coalesce(v_cons->>'website', '') in ('showing', 'not_published') and coalesce(v_cons->>'zoho', '') in ('showing', 'not_in_scope');
      if not coalesce(v_off, false) and not v_rr_ack then
        -- s1649 (C70 a): no refresh revision: the stored items were rebuilt at or after the write
        v_checks := v_checks || jsonb_build_object('stored_rebuilt',
          (coalesce(v_cons->>'website', '') = 'not_published' or (v_cons->>'website_stored_at')::timestamptz >= e.created_at)
          and (coalesce(v_cons->>'zoho', '') = 'not_in_scope' or (v_cons->>'zoho_stored_at')::timestamptz >= e.created_at));
        v_ok := v_ok and coalesce((v_checks->>'stored_rebuilt')::boolean, false);
      end if;
      if t.readback_fn is not null then
        select format('%I.%I', ns.nspname, pr.proname) into v_fn from pg_proc pr join pg_namespace ns on ns.oid = pr.pronamespace where pr.oid = t.readback_fn;
        begin
          execute format('select %s($1::uuid)', v_fn) into v_x using tg->>'row';
        exception when others then
          v_x := jsonb_build_object('class', 'readback_error', 'sqlstate', sqlstate);
        end;
        v_cons := coalesce(v_cons, '{}'::jsonb) || jsonb_build_object('v3', v_x);
        if coalesce(v_off, false) then
          v_ok := v_ok and (v_x->>'class' = 'not_admitted' or v_x->>'reason' = 'course_not_served');
        else
          v_ok := v_ok and (v_x->>'class' = 'showing' or v_x->>'reason' = 'course_not_served');
        end if;
      end if;
      if not coalesce(v_ok, false) and coalesce(v_off, false) then
        v_missing := v_missing || 'consumer_withdrawn'::text; v_state := 'cannot_validate'; v_reason := 'consumer_still_carries';
      elsif not coalesce(v_ok, false) then
        v_missing := v_missing || 'consumer_showing'::text; v_state := 'cannot_validate'; v_reason := 'consumer_not_showing';
      end if;
    end if;
  end if;$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1649: consumer block %', procedure_once; end if;
  d := replace(d, o, n);
  execute d;

  -- (d) the qualification pack
  d := pg_get_functiondef('security.pilot_write_validator_qualify_v1(bigint)'::regprocedure);
  o := $o$rx uuid := gen_random_uuid();$o$;
  n := $n$r5 uuid := gen_random_uuid(); r6 uuid := gen_random_uuid(); rx uuid := gen_random_uuid();$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1649: qualify declarations %', procedure_once; end if;
  d := replace(d, o, n);
  o := $o$(r4, 'D', 400, 'active');$o$;
  n := $n$(r4, 'D', 400, 'active'), (r5, 'E', 500, 'inactive'), (r6, 'F', 600, 'active');$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1649: qualify fixtures %', procedure_once; end if;
  d := replace(d, o, n);
  o := $o$    -- recovered on re-validation: invalid, the row is repaired, then recovered
$o$;
  n := $n$    -- s1649 (C70 c): a status column set later by another receipted write is released; without such a write the difference still counts
    insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_owned_old', 's1621-qualification',
      v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r5, 'after', jsonb_build_object('value', 'E', 'status', 'active'))) returning id into e_old;
    insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_owned_new', 's1621-qualification',
      v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r5, 'after', jsonb_build_object('status', 'inactive'))) returning id into e_new;
    v := security.pilot_write_validate_v1(e_old, 0, false);
    v_cases := v_cases || jsonb_build_object('case', 'owned_status_released', 'event', e_old, 'expect', 'valid/matches',
      'got', (v->>'state') || '/' || (v->>'reason'), 'pass', (v->>'state') || '/' || (v->>'reason') = 'valid/matches' and v->'checks'->'owned'->'released' = '["status"]'::jsonb);
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('owned_status_not_released', c_area, 'q_owned_alone',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r6, 'after', jsonb_build_object('value', 'F', 'status', 'inactive')), 'invalid/value_differs');

    -- recovered on re-validation: invalid, the row is repaired, then recovered
$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1649: qualify cases %', procedure_once; end if;
  d := replace(d, o, n);
  o := $o$'pilot-write-validator-v5 (s1620 to s1635) + recovery-v1 (s1621)'$o$;
  n := $n$'pilot-write-validator-v6 (s1620 to s1649) + recovery-v1 (s1621)'$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1649: qualify version %', procedure_once; end if;
  d := replace(d, o, n);
  execute d;
end
$s1649$;

-- execute stays owner only (as s1620, s1621 and s1635)
revoke all on function security.pilot_write_validate_v1(bigint, integer, boolean), security.pilot_write_validator_qualify_v1(bigint)
  from public, anon, authenticated, service_role;

do $post$
begin
  if pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure) not like '%pilot-write-validator-v6%' then
    raise exception 'CF247_S1649_POSTCHECK: validate_v1 is not v6';
  end if;
  if (select count(*) from pipeline.pilot_write_validator_targets where status_keys is not null) <> 7 then
    raise exception 'CF247_S1649_POSTCHECK: status_keys rows';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1649_POSTCHECK: a validator write switch is on';
  end if;
end
$post$;
