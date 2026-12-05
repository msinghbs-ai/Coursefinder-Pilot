-- CF-247 s1668 (S2-Dev-C, 6 Dec 2026; COORD-20261206-219 option (b); C58): write validator v12: a follow-up or correction receipt that names no
--   review item takes it from the earlier receipt it cites on the same row (follow_up_of, corrects_event or original_write_event), the same
--   receipts s1661 applies corrections from. Live on 6 Dec 09:57 AEDT (DEVC-20261206-057): 36 AER follow-ups (AER-053, AER-054; events
--   98922 to 99207) carried evidence but no review_item_id, so the Layer 4 machine check could not run (machine_check_unavailable /
--   no_review_item), although each original receipt names its review item.
--   The receipt's own review item, when it has one, always wins. The earlier receipt used is recorded in checks.review_item_from.
--   The decision itself is still the Layer 4 review item's status, read as before; nothing is admitted or changed by this.
--   No qualification case: the fixture target has no machine check, and giving it one would change the existing cases. The rolled-back
--   integration test proves it on the 36 live follow-ups.
--   The validator md5 changes (the function), so the current qualification stops counting and the standing jobs pause (R5) until the
--   post-deploy qualification run passes. validator.recovery_writes and validator.unattended_writes stay 0.
-- Replaces: security.pilot_write_validate_v1 as shipped by s1667 (md5 abc9f0bebde0f20f4f8382d29d4c90ac) and the version label of
--           security.pilot_write_validator_qualify_v1 as shipped by s1667 (md5 a17dff036557001966d3be79fa80d757), by exact replacements, each found once.
-- Retires: machine_check_unavailable / no_review_item for follow-ups whose cited receipt names the review item.
-- No new table, column, setting or job. Nothing dropped or deleted. Consumer APIs untouched (G3).

do $pre$
begin
  if md5(pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure)) <> 'abc9f0bebde0f20f4f8382d29d4c90ac' then
    raise exception 'CF247_S1668_PRECHECK: security.pilot_write_validate_v1 is not the s1667 definition';
  end if;
  if md5(pg_get_functiondef('security.pilot_write_validator_qualify_v1(bigint)'::regprocedure)) <> 'a17dff036557001966d3be79fa80d757' then
    raise exception 'CF247_S1668_PRECHECK: security.pilot_write_validator_qualify_v1 is not the s1667 definition';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1668_PRECHECK: a validator write switch is on';
  end if;
end
$pre$;

do $s1668$
declare d text; o text; n text;
begin
  d := pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure);
  o := $o$'pilot-write-validator-v11 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63; s1649 C70; s1660 quote on page; s1661 corrections; s1663 C82; s1664 superseded; s1667 receipt classes)';$o$;
  n := $n$'pilot-write-validator-v12 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63; s1649 C70; s1660 quote on page; s1661 corrections; s1663 C82; s1664 superseded; s1667 receipt classes; s1668 follow-up review item)';$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1668: version not found once'; end if;
  d := replace(d, o, n);

  o := $o$v_newer bigint; v_rel text[] := '{}'; v_relby jsonb := '{}'::jsonb;$o$;
  n := $n$v_newer bigint; v_rel text[] := '{}'; v_relby jsonb := '{}'::jsonb; v_ri_from bigint;$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1668: declarations not found once'; end if;
  d := replace(d, o, n);

  o := $o$      v_ri := coalesce(nullif(e.detail->>'review_item_id', ''), case when jsonb_typeof(e.detail->'review_item') = 'string' then e.detail->>'review_item' end);
$o$;
  n := $n$      v_ri := coalesce(nullif(e.detail->>'review_item_id', ''), case when jsonb_typeof(e.detail->'review_item') = 'string' then e.detail->>'review_item' end);
      -- s1668 (COORD-219): a follow-up or correction with no review item takes it from the earlier receipt it cites on the same row
      if v_ri is null then
        select coalesce(nullif(x.detail->>'review_item_id', ''), case when jsonb_typeof(x.detail->'review_item') = 'string' then x.detail->>'review_item' end), x.id
          into v_ri, v_ri_from
          from pipeline.admin_control_events x
         where x.id < p_event
           and x.id = any (array_remove(array[
                 case when coalesce(e.detail->>'follow_up_of', '') ~ '^[0-9]+$' then (e.detail->>'follow_up_of')::bigint end,
                 case when coalesce(e.detail->>'corrects_event', '') ~ '^[0-9]+$' then (e.detail->>'corrects_event')::bigint end,
                 case when coalesce(e.detail->>'original_write_event', '') ~ '^[0-9]+$' then (e.detail->>'original_write_event')::bigint end], null))
           and coalesce(x.detail->>'row_id', x.detail->>'entity_id', '') = coalesce(e.detail->>'row_id', e.detail->>'entity_id', '')
           and coalesce(nullif(x.detail->>'review_item_id', ''), case when jsonb_typeof(x.detail->'review_item') = 'string' then x.detail->>'review_item' end) is not null
         order by x.id desc limit 1;
        if v_ri_from is not null then v_checks := v_checks || jsonb_build_object('review_item_from', v_ri_from); end if;
      end if;
$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1668: review item line not found once'; end if;
  d := replace(d, o, n);
  execute d;

  d := pg_get_functiondef('security.pilot_write_validator_qualify_v1(bigint)'::regprocedure);
  o := $o$'pilot-write-validator-v11 (s1620 to s1667) + recovery-v1 (s1621)'$o$;
  n := $n$'pilot-write-validator-v12 (s1620 to s1668) + recovery-v1 (s1621)'$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1668: qualify version not found once'; end if;
  d := replace(d, o, n);
  execute d;
end
$s1668$;

revoke all on function security.pilot_write_validate_v1(bigint, integer, boolean), security.pilot_write_validator_qualify_v1(bigint)
  from public, anon, authenticated, service_role;

do $post$
begin
  if pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure) not like '%pilot-write-validator-v12%' then
    raise exception 'CF247_S1668_POSTCHECK: validate_v1 is not v12';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1668_POSTCHECK: a validator write switch is on';
  end if;
end
$post$;
