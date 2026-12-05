-- CF-247 s1667 (S2-Dev-C, 6 Dec 2026; COORD-20261206-211 and -212; C58; G2): write validator v11: receipts that are not row writes, summaries
--   without rows, and rows retired later get their own outcome reasons, so no_row_named and receipt_incomplete name only the lanes' real faults.
--   Live on 6 Dec 07:50 (DEVC-20261206-054): of 202 no_row_named receipts, 196 were not row writes (lifecycle proposals, decisions and
--   withdrawals, English holds, mapping drafts); of 37 AER receipt_incomplete receipts, 26 point at rows now inactive.
--   (a) not_a_row_write: a receipt with no row named (or no route) whose action is in the new list setting validator_lists.non_write_actions
--       (G2; kind list; outside the validator md5, so the list can change without voiding the qualification), or whose counts are holds only
--       (every count key starts with 'held'; FI 75617). cannot_validate.
--   (b) summary_without_rows: a receipt with no row named that reports counts but lists no rows (no results, rows, rows_in or row_ids; FI 75600,
--       75616). cannot_validate. No reconstruction from timestamps.
--   (c) row_retired_later: a receipt that would be receipt_incomplete, whose row's status is now in the new list setting
--       validator_lists.retired_row_statuses (G2; {inactive, superseded}; outside the md5), where a later pilot write receipt names that row
--       (row_id, entity_id or superseded_row_ids): cannot_validate, that event named in superseded_by. With no later event it stays
--       receipt_incomplete. The targets' status_off_values are not changed, so C70 (b) withdrawals keep their present scope.
--       Live: 9 of the 26 AER rows have such a later receipt; 17 were made inactive with no receipt at all (reported to Coordination).
--   (d) The qualification pack: the batch summary case (counts, no rows) becomes summary_without_rows; new cases no_row_named_write (a write
--       naming its table but no row, still no_row_named), not_a_row_write and row_retired_later: 44 cases.
--   Neither list is in security.pilot_write_validator_md5_v1 (it reads validator.* only). The validator md5 changes (the function), so the current qualification stops counting and the standing jobs pause (R5) until the
--   post-deploy qualification run passes. validator.recovery_writes and validator.unattended_writes stay 0.
-- Replaces: security.pilot_write_validate_v1 as shipped by s1664 (md5 9742d7eb939a6d2040d6ea0315673d1c) and security.pilot_write_validator_qualify_v1
--           as shipped by s1664 (md5 9ffe7db600af0bb88f9c7d71e3d60d8b), in place by exact replacements, each found once.
-- Retires: no_row_named for receipts that are not row writes or are row-less summaries; receipt_incomplete for rows retired by a later write.
-- Two new list settings. No new table, column or job. Nothing dropped or deleted. Consumer APIs untouched (G3).

do $pre$
begin
  if md5(pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure)) <> '9742d7eb939a6d2040d6ea0315673d1c' then
    raise exception 'CF247_S1667_PRECHECK: security.pilot_write_validate_v1 is not the s1664 definition';
  end if;
  if md5(pg_get_functiondef('security.pilot_write_validator_qualify_v1(bigint)'::regprocedure)) <> '9ffe7db600af0bb88f9c7d71e3d60d8b' then
    raise exception 'CF247_S1667_PRECHECK: security.pilot_write_validator_qualify_v1 is not the s1664 definition';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1667_PRECHECK: a validator write switch is on';
  end if;
end
$pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'validator_lists.non_write_actions', 'Write validator: receipt actions that are not row writes',
        'Receipts with these actions name no row by design (proposals, decisions, withdrawals, holds, drafts). The validator records them as not_a_row_write instead of no_row_named.',
        'list', '["course_lifecycle_proposal", "course_lifecycle_decided", "course_lifecycle_proposal_withdrawn", "eng_hold", "eng_mapping_draft"]'::jsonb,
        null, null, 'actions', 1116, 'Job sizes', 'security.pilot_write_validate_v1 (s1667)', 'CF-247 s1667 (COORD-20261206-211)'),
       ('pipeline', 'validator_lists.retired_row_statuses', 'Write validator: row statuses that mean the row was retired',
        'An incomplete receipt whose row now has one of these statuses, with a later receipt naming the row, is recorded as row_retired_later (that later receipt named) instead of receipt_incomplete.',
        'list', '["inactive", "superseded"]'::jsonb,
        null, null, 'statuses', 1117, 'Job sizes', 'security.pilot_write_validate_v1 (s1667)', 'CF-247 s1667 (COORD-20261206-212)')
on conflict do nothing;

do $s1667$
declare d text; o text; n text;
begin
  d := pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure);
  o := $o$'pilot-write-validator-v10 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63; s1649 C70; s1660 quote on page; s1661 corrections; s1663 C82; s1664 superseded)';$o$;
  n := $n$'pilot-write-validator-v11 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63; s1649 C70; s1660 quote on page; s1661 corrections; s1663 C82; s1664 superseded; s1667 receipt classes)';$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1667: version not found once'; end if;
  d := replace(d, o, n);

  -- (a), (b) receipts with no row: not a row write, or a summary without rows
  o := $o$  if tg ? 'reason' then
    v_state := 'cannot_validate'; v_reason := tg->>'reason';$o$;
  n := $n$  if tg ? 'reason' then
    v_state := 'cannot_validate'; v_reason := tg->>'reason';
    -- s1667 (COORD-211, -212): a receipt that is not a row write, or a summary that lists no rows
    if v_reason in ('no_row_named', 'no_route') then
      if e.action in (select jsonb_array_elements_text(coalesce((select s.value from pipeline.platform_toolset_settings s
                                                                   where s.toolset_key = 'pipeline' and s.key = 'validator_lists.non_write_actions'), '[]'::jsonb))) then
        v_reason := 'not_a_row_write';
      elsif v_reason = 'no_row_named' and jsonb_typeof(e.detail->'counts') = 'object'
            and not (e.detail ?| array['results', 'rows', 'rows_in', 'row_ids']) then
        v_reason := case when not exists (select 1 from jsonb_object_keys(e.detail->'counts') k where k not like 'held%') then 'not_a_row_write'
                         else 'summary_without_rows' end;
      end if;
    end if;$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1667: target reason not found once'; end if;
  d := replace(d, o, n);

  -- (c) the row was retired later by a receipted event on the same row
  o := $o$    elsif cardinality(v_missing) > 0 then
      v_state := 'cannot_validate'; v_reason := 'receipt_incomplete';
    end if;
  end if;

  -- value proven: machine check, plausibility, consumers$o$;
  n := $n$    elsif cardinality(v_missing) > 0 then
      v_state := 'cannot_validate'; v_reason := 'receipt_incomplete';
      -- s1667 (COORD-212): a row now retired, with a later receipt naming it, is that receipt's to judge
      if v_row is not null and (v_row->>'status') in (select jsonb_array_elements_text(coalesce((select s.value from pipeline.platform_toolset_settings s
                                                          where s.toolset_key = 'pipeline' and s.key = 'validator_lists.retired_row_statuses'), '[]'::jsonb))) then
        select x.id into v_newer from pipeline.admin_control_events x
         where x.id > p_event and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')
           and (x.detail->>'row_id' = tg->>'row' or x.detail->>'entity_id' = tg->>'row'
                or (jsonb_typeof(x.detail->'superseded_row_ids') = 'array' and x.detail->'superseded_row_ids' ? (tg->>'row')))
         order by x.id desc limit 1;
        if v_newer is not null then v_reason := 'row_retired_later'; v_sup := v_newer; end if;
      end if;
    end if;
  end if;

  -- value proven: machine check, plausibility, consumers$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1667: receipt_incomplete branch not found once'; end if;
  d := replace(d, o, n);
  o := $o$v_reason in ('no_row_named', 'no_route', 'target_not_registered', 'queue_request', 'no_after_value', 'id_column_missing', 'row_id_not_valid') then null$o$;
  n := $n$v_reason in ('no_row_named', 'no_route', 'target_not_registered', 'queue_request', 'no_after_value', 'id_column_missing', 'row_id_not_valid', 'not_a_row_write', 'summary_without_rows') then null$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1667: expected-value reasons not found once'; end if;
  d := replace(d, o, n);
  execute d;

  -- (d) the qualification pack
  d := pg_get_functiondef('security.pilot_write_validator_qualify_v1(bigint)'::regprocedure);
  o := $o$r7 uuid := gen_random_uuid(); rx uuid := gen_random_uuid();$o$;
  n := $n$r7 uuid := gen_random_uuid(); r8 uuid := gen_random_uuid(); rx uuid := gen_random_uuid();$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1667: qualify declarations not found once'; end if;
  d := replace(d, o, n);
  o := $o$(r7, 'G', 700, 'active');$o$;
  n := $n$(r7, 'G', 700, 'active'), (r8, 'H', 800, 'inactive');$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1667: qualify fixtures not found once'; end if;
  d := replace(d, o, n);
  o := $o$    v_cases := v_cases || security.pilot_write_validator_qcase_v1('no_row_named', c_area, 'q_summary',
      jsonb_build_object('contract', 'pilot_write_v1', 'write', 'q_batch_summary', 'counts', jsonb_build_object('n', 3)), 'cannot_validate/no_row_named');$o$;
  n := $n$    v_cases := v_cases || security.pilot_write_validator_qcase_v1('summary_without_rows', c_area, 'q_summary',
      jsonb_build_object('contract', 'pilot_write_v1', 'write', 'q_batch_summary', 'counts', jsonb_build_object('n', 3)), 'cannot_validate/summary_without_rows');
    -- s1667: a write that names its table but no row is still the lane's fault
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('no_row_named_write', c_area, 'q_rowless',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'after', jsonb_build_object('value', 'A')), 'cannot_validate/no_row_named');
    -- s1667: a declared non-write action
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('not_a_row_write', c_area, 'course_lifecycle_proposal',
      jsonb_build_object('contract', 'pilot_write_v1', 'write', 'q_lifecycle_proposal', 'reason', 'own page gone'), 'cannot_validate/not_a_row_write');$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1667: qualify summary case not found once'; end if;
  d := replace(d, o, n);
  o := $o$    -- recovered on re-validation: invalid, the row is repaired, then recovered
$o$;
  n := $n$    -- s1667: an incomplete receipt on a row now retired, with a later receipt naming the row
    insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_retired_old', 's1621-qualification',
      v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r8, 'after', jsonb_build_object('value', 'H'),
                                  'evidence', jsonb_build_object('id', ev.id, 'storage_path', ev.storage_path))) returning id into e_old;
    insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_retired_new', 's1621-qualification',
      v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r8, 'after', jsonb_build_object('status', 'inactive'))) returning id into e_new;
    v := security.pilot_write_validate_v1(e_old, 0, false);
    v_cases := v_cases || jsonb_build_object('case', 'row_retired_later', 'event', e_old, 'expect', 'cannot_validate/row_retired_later',
      'got', (v->>'state') || '/' || (v->>'reason'), 'pass', (v->>'state') || '/' || (v->>'reason') = 'cannot_validate/row_retired_later');

    -- recovered on re-validation: invalid, the row is repaired, then recovered
$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1667: qualify retired case not found once'; end if;
  d := replace(d, o, n);
  o := $o$'pilot-write-validator-v10 (s1620 to s1664) + recovery-v1 (s1621)'$o$;
  n := $n$'pilot-write-validator-v11 (s1620 to s1667) + recovery-v1 (s1621)'$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1667: qualify version not found once'; end if;
  d := replace(d, o, n);
  execute d;
end
$s1667$;

revoke all on function security.pilot_write_validate_v1(bigint, integer, boolean), security.pilot_write_validator_qualify_v1(bigint)
  from public, anon, authenticated, service_role;

do $post$
begin
  if pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure) not like '%pilot-write-validator-v11%' then
    raise exception 'CF247_S1667_POSTCHECK: validate_v1 is not v11';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1667_POSTCHECK: a validator write switch is on';
  end if;
end
$post$;
