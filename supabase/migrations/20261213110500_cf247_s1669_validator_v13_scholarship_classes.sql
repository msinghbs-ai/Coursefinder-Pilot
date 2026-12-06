-- CF-247 s1669 (S2-Dev-C, 6 Dec 2026; COORD-20261206-227 from S4-SCH's SCH-20261206-006 and -007; C58; D62): write validator v13: scholarship
--   receipt classes. A generic engine fault, shipped live in one release (standing mandate).
--   (a) A held value-only scholarship write (a printed value set while a Layer 4 publication hold is in place and the award is not published)
--       is validated for value and evidence, not graded on publishability: checks.machine_check 'held_value_only', the publishability gaps
--       kept in checks.machine_missing. A published award, or one with no open hold, is still graded on publishability as before.
--   (b) A row-named reconciliation that writes nothing (writes_row false, before equal to after) is cannot_validate / not_a_row_write. The
--       s1667 path reached only receipts with no row named or no route.
--   (c) Scholarship consumer read-back by stable key: public.website_v3_scholarship(stable_key) and api.zoho_scholarship_lookup_v1(stable_key),
--       read only (G3 unchanged). A published award must show on both (else consumer_not_showing); an unpublished one must show on neither
--       (else consumer_still_carries). readback_unavailable is kept only for a missing stable key, an error or an answer of unknown shape.
--       The read-back follows the batch's consumer read-back budget, as course receipts do.
--   (d) pipeline.scholarship_publication_holds is registered as a validator target (value; key scholarship_id; consumer scope none).
--   No outcome state is added and no constraint is touched. The validator md5 changes (function and targets), so the standing jobs pause (R5)
--   until the post-deploy qualification passes. validator.recovery_writes and validator.unattended_writes stay 0.
-- Replaces: security.pilot_write_validate_v1 as shipped by s1668 (md5 924e0db326f080b9f3293fc5d41eda61) and the version label of
--           security.pilot_write_validator_qualify_v1 as shipped by s1668 (md5 5a5701761624b5308d423b7bd51f95a4), by exact replacements, each found once.
-- Retires: machine_check_failed for held value-only scholarship writes; readback_unavailable for scholarships with a stable key;
--          target_not_registered for pipeline.scholarship_publication_holds.
-- One target row. No new table, column, setting or job. Nothing dropped or deleted. Consumer APIs untouched (G3).

do $pre$
begin
  if md5(pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure)) <> '924e0db326f080b9f3293fc5d41eda61' then
    raise exception 'CF247_S1669_PRECHECK: security.pilot_write_validate_v1 is not the s1668 definition';
  end if;
  if md5(pg_get_functiondef('security.pilot_write_validator_qualify_v1(bigint)'::regprocedure)) <> '5a5701761624b5308d423b7bd51f95a4' then
    raise exception 'CF247_S1669_PRECHECK: security.pilot_write_validator_qualify_v1 is not the s1668 definition';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1669_PRECHECK: a validator write switch is on';
  end if;
end
$pre$;

insert into pipeline.pilot_write_validator_targets (table_name, kind, id_column, key_columns, consumer_scope, ignore_keys, receipt_requires, own_proof_actions, proof_from_row, note)
values ('pipeline.scholarship_publication_holds', 'value', 'scholarship_id', array['scholarship_id'], 'none', '{}', '{}', '{}', false,
        'CF-247 s1669 (COORD-227 d): scholarship publication holds; a hold row is keyed by its scholarship and carries no consumer of its own')
on conflict (table_name) do nothing;

do $s1669$
declare d text; o text; n text;
begin
  d := pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure);
  o := $o$'pilot-write-validator-v12 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63; s1649 C70; s1660 quote on page; s1661 corrections; s1663 C82; s1664 superseded; s1667 receipt classes; s1668 follow-up review item)';$o$;
  n := $n$'pilot-write-validator-v13 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63; s1649 C70; s1660 quote on page; s1661 corrections; s1663 C82; s1664 superseded; s1667 receipt classes; s1668 follow-up review item; s1669 scholarship classes)';$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1669: version not found once'; end if;
  d := replace(d, o, n);

  -- (b) a row-named reconciliation that writes nothing
  o := $o$  if tg ? 'reason' then
    v_state := 'cannot_validate'; v_reason := tg->>'reason';$o$;
  n := $n$  -- s1669 (COORD-227 b): a row-named reconciliation that writes nothing is not a row write
  if not (tg ? 'reason') and e.detail->>'writes_row' = 'false' and jsonb_typeof(e.detail->'before') = 'object' and e.detail->'before' = e.detail->'after' then
    tg := tg || jsonb_build_object('reason', 'not_a_row_write');
  end if;
  if tg ? 'reason' then
    v_state := 'cannot_validate'; v_reason := tg->>'reason';$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1669: target reason not found once'; end if;
  d := replace(d, o, n);

  -- (a) a held value-only write is not graded on publishability
  o := $o$      if not coalesce(w.publishable, false) then v_state := 'invalid'; v_reason := 'machine_check_failed'; end if;$o$;
  n := $n$      if not coalesce(w.publishable, false) and coalesce(v_row->>'publication_status', '') <> 'published'
         and exists (select 1 from pipeline.scholarship_publication_holds h where h.scholarship_id = (tg->>'row')::uuid and h.released_at is null) then
        -- s1669 (COORD-227 a): a printed value set under a retained Layer 4 hold: value and evidence proven above; not a publication
        v_checks := v_checks || jsonb_build_object('machine_check', 'held_value_only');
      elsif not coalesce(w.publishable, false) then v_state := 'invalid'; v_reason := 'machine_check_failed'; end if;$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1669: publishability line not found once'; end if;
  d := replace(d, o, n);

  -- (c) scholarship consumer read-back by stable key
  o := $o$  if v_state is null and t.consumer_scope = 'scholarship' then
    v_missing := v_missing || 'consumer_readback'::text; v_state := 'cannot_validate'; v_reason := 'readback_unavailable';
  end if;$o$;
  n := $n$  if v_state is null and t.consumer_scope = 'scholarship' then
    -- s1669 (COORD-227 c): read both consumers by the award's stable key (read only)
    if not p_consumer then
      return jsonb_build_object('ok', true, 'deferred', true, 'event', p_event, 'reason', 'consumer_readback_budget');
    end if;
    v_cons := null;
    if coalesce(v_row->>'stable_key', '') <> '' then
      begin
        v_x := jsonb_build_object('website', public.website_v3_scholarship(v_row->>'stable_key'), 'zoho', api.zoho_scholarship_lookup_v1(v_row->>'stable_key'));
        v_cons := jsonb_build_object('stable_key', v_row->>'stable_key',
          'website', case when jsonb_typeof(v_x->'website'->'item') = 'object' then 'showing' when v_x->'website'->'error'->>'code' = 'NOT_FOUND' then 'not_found' else 'unknown' end,
          'zoho', case when jsonb_typeof(v_x->'zoho'->'item') = 'object' then 'showing' when v_x->'zoho'->'error'->>'code' = 'NOT_FOUND' then 'not_found' else 'unknown' end);
      exception when others then
        v_cons := jsonb_build_object('stable_key', v_row->>'stable_key', 'class', 'readback_error', 'sqlstate', sqlstate);
      end;
    end if;
    if v_cons is null or v_cons ? 'class' or v_cons->>'website' = 'unknown' or v_cons->>'zoho' = 'unknown' then
      v_missing := v_missing || 'consumer_readback'::text; v_state := 'cannot_validate'; v_reason := 'readback_unavailable';
    elsif v_row->>'publication_status' = 'published' then
      if not (v_cons->>'website' = 'showing' and v_cons->>'zoho' = 'showing') then
        v_missing := v_missing || 'consumer_showing'::text; v_state := 'cannot_validate'; v_reason := 'consumer_not_showing';
      end if;
    elsif v_cons->>'website' = 'showing' or v_cons->>'zoho' = 'showing' then
      v_missing := v_missing || 'consumer_withdrawn'::text; v_state := 'cannot_validate'; v_reason := 'consumer_still_carries';
    end if;
  end if;$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1669: scholarship consumer block not found once'; end if;
  d := replace(d, o, n);
  execute d;

  d := pg_get_functiondef('security.pilot_write_validator_qualify_v1(bigint)'::regprocedure);
  o := $o$'pilot-write-validator-v12 (s1620 to s1668) + recovery-v1 (s1621)'$o$;
  n := $n$'pilot-write-validator-v13 (s1620 to s1669) + recovery-v1 (s1621)'$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1669: qualify version not found once'; end if;
  d := replace(d, o, n);
  execute d;
end
$s1669$;

revoke all on function security.pilot_write_validate_v1(bigint, integer, boolean), security.pilot_write_validator_qualify_v1(bigint)
  from public, anon, authenticated, service_role;

do $post$
begin
  if pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure) not like '%pilot-write-validator-v13%' then
    raise exception 'CF247_S1669_POSTCHECK: validate_v1 is not v13';
  end if;
  if not exists (select 1 from pipeline.pilot_write_validator_targets where table_name = 'pipeline.scholarship_publication_holds') then
    raise exception 'CF247_S1669_POSTCHECK: the holds target is not registered';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1669_POSTCHECK: a validator write switch is on';
  end if;
end
$post$;
