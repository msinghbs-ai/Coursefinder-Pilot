-- CF-247 s1663 (S2-Dev-C, 6 Dec 2026; ruling C82, COORD-20261206-197, option A of DEVC-20261206-041; C70 a; C58): write validator v9.
--   C70 (a) proves delivery of a course write with no refresh revision by the stored Website v2 and Zoho items being rebuilt at or after the write.
--   A follow-up receipt writes nothing new: it cites the write that set the row (original_write_event, follow_up_of or corrects_event) and adds
--   its evidence. No rebuild ever follows it, so 160 English follow-ups (eng_receipt_fix, 12:24Z) stayed consumer_not_showing although both
--   consumers show the row exactly as it is (stored 11:48 to 11:49Z; the writes they cite were at or before 11:47:16Z).
--   (a) security.pilot_write_validate_v1: for C70 (a), the stored items must be rebuilt at or after the latest earlier write the receipt cites
--       through original_write_event, follow_up_of or corrects_event; a receipt that cites none is judged against its own time, as before.
--       Recorded in checks.rebuilt_against (the cited event and its time) when a cited write is used. Every other check is unchanged: both
--       consumers must still show the row (the stored item equal to the live builder), v3 must show it where the target has a read-back, a
--       revision requested since the receipt still waits.
--       Measured before release: all 160 pass against the latest write they cite (the strictest of the cited writes).
--   (b) Only the version labels change in the qualification pack (41 cases). The fixtures have no consumer scope, so the rule is proven on live
--       receipts by the rolled-back integration test supabase/tests/s1663_validator_followup_rebuilt.sql.
--   The validator md5 changes, so the current qualification stops counting and the standing jobs pause (R5) until the post-deploy qualification
--   run passes. validator.recovery_writes and validator.unattended_writes stay 0.
-- Replaces: security.pilot_write_validate_v1 as shipped by s1661 (md5 cfc819a9f954f208cafa713aaca9bcf0) and the version label of
--           security.pilot_write_validator_qualify_v1 as shipped by s1661 (md5 f13443b59f163010ae85a3bb8a5630b4), in place by exact replacements,
--           each found once.
-- Retires: judging a follow-up receipt's delivery against its own time.
-- No new table, column, job or setting. Nothing dropped or deleted. Consumer APIs untouched (G3).

do $pre$
begin
  if md5(pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure)) <> 'cfc819a9f954f208cafa713aaca9bcf0' then
    raise exception 'CF247_S1663_PRECHECK: security.pilot_write_validate_v1 is not the s1661 definition';
  end if;
  if md5(pg_get_functiondef('security.pilot_write_validator_qualify_v1(bigint)'::regprocedure)) <> 'f13443b59f163010ae85a3bb8a5630b4' then
    raise exception 'CF247_S1663_PRECHECK: security.pilot_write_validator_qualify_v1 is not the s1661 definition';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1663_PRECHECK: a validator write switch is on';
  end if;
end
$pre$;

do $s1663$
declare d text; o text; n text;
begin
  d := pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure);

  o := $o$'pilot-write-validator-v8 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63; s1649 C70; s1660 quote on page; s1661 corrections)';$o$;
  n := $n$'pilot-write-validator-v9 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63; s1649 C70; s1660 quote on page; s1661 corrections; s1663 C82)';$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1663: version not found once'; end if;
  d := replace(d, o, n);

  o := $o$v_cfx_id bigint; v_cfx jsonb; v_cfx_parts text[] := '{}';$o$;
  n := $n$v_cfx_id bigint; v_cfx jsonb; v_cfx_parts text[] := '{}'; v_wrote_at timestamptz; v_wrote_ev bigint;$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1663: declarations not found once'; end if;
  d := replace(d, o, n);

  o := $o$        v_checks := v_checks || jsonb_build_object('stored_rebuilt',
          (coalesce(v_cons->>'website', '') = 'not_published' or (v_cons->>'website_stored_at')::timestamptz >= e.created_at)
          and (coalesce(v_cons->>'zoho', '') = 'not_in_scope' or (v_cons->>'zoho_stored_at')::timestamptz >= e.created_at));$o$;
  n := $n$        -- s1663 (C82): a follow-up receipt is judged against the latest earlier write it cites, not its own time
        select x.id, x.created_at into v_wrote_ev, v_wrote_at
          from pipeline.admin_control_events x
         where x.id < p_event
           and x.id = any (array_remove(array[
                 case when coalesce(e.detail->>'original_write_event', '') ~ '^[0-9]+$' then (e.detail->>'original_write_event')::bigint end,
                 case when coalesce(e.detail->>'follow_up_of', '') ~ '^[0-9]+$' then (e.detail->>'follow_up_of')::bigint end,
                 case when coalesce(e.detail->>'corrects_event', '') ~ '^[0-9]+$' then (e.detail->>'corrects_event')::bigint end], null))
         order by x.created_at desc, x.id desc limit 1;
        if v_wrote_ev is not null then
          v_checks := v_checks || jsonb_build_object('rebuilt_against', jsonb_build_object('event', v_wrote_ev, 'at', v_wrote_at));
        else
          v_wrote_at := e.created_at;
        end if;
        v_checks := v_checks || jsonb_build_object('stored_rebuilt',
          (coalesce(v_cons->>'website', '') = 'not_published' or (v_cons->>'website_stored_at')::timestamptz >= v_wrote_at)
          and (coalesce(v_cons->>'zoho', '') = 'not_in_scope' or (v_cons->>'zoho_stored_at')::timestamptz >= v_wrote_at));$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1663: stored_rebuilt not found once'; end if;
  d := replace(d, o, n);
  execute d;

  d := pg_get_functiondef('security.pilot_write_validator_qualify_v1(bigint)'::regprocedure);
  o := $o$'pilot-write-validator-v8 (s1620 to s1661) + recovery-v1 (s1621)'$o$;
  n := $n$'pilot-write-validator-v9 (s1620 to s1663) + recovery-v1 (s1621)'$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1663: qualify version not found once'; end if;
  d := replace(d, o, n);
  execute d;
end
$s1663$;

revoke all on function security.pilot_write_validate_v1(bigint, integer, boolean), security.pilot_write_validator_qualify_v1(bigint)
  from public, anon, authenticated, service_role;

do $post$
begin
  if pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure) not like '%pilot-write-validator-v9%' then
    raise exception 'CF247_S1663_POSTCHECK: validate_v1 is not v9';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1663_POSTCHECK: a validator write switch is on';
  end if;
end
$post$;
