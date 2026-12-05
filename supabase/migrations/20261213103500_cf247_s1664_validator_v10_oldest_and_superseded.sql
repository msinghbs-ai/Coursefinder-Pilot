-- CF-247 s1664 (S2-Dev-C, 6 Dec 2026; COORD-20261206-201, option (c) of DEVC-20261206-043; C58): write validator v10.
--   (a) Nothing starves. security.pilot_write_validate_batch_v1 took the newest unjudged receipts only, and read back at most
--       validator.consumer_readbacks_per_run of them a run. New pilot receipts arrive about as fast as the read-backs (5 Dec: 12,969), so older
--       receipts could wait indefinitely (the 160 English follow-ups of C82 were never reached after s1663). The batch now takes the oldest
--       unjudged receipts within validator.lookback_days for a share of each run (new setting validator.batch_oldest_share, default 0.5) and the
--       newest for the rest, and works through them in turn (oldest, newest, oldest, ...), so the read-back budget is shared.
--   (b) A write a newer receipt overwrote is not invalid. A value write whose row now differs from it, where the newest later pilot write receipt
--       on the same row carries every differing field with the row's current value and is not itself invalid, is cannot_validate with reason
--       superseded_by_newer_write: the newer receipt is named (superseded_by), and missing names newer_receipt_valid. Once that newer receipt is
--       valid, the existing rule makes the older one superseded_by_newer_valid. With no such newer receipt, or one that is invalid, the write stays
--       invalid. (Outcome states are a check constraint; a new state would need a dropped constraint, which an applied migration may not do, so
--       the existing cannot_validate state carries it.) Live on 6 Dec 05:15: 105 value_differs invalids (FI course_url_set 54 and
--       course_link_update 36 from 4 Dec; S2 scholarship value sets 15), each with a newer receipt on the same field, all cannot_validate.
--   The validator md5 changes (validate_v1, validate_batch_v1 and a new validator.* setting), so the current qualification stops counting and the
--   standing jobs pause (R5) until the post-deploy qualification run passes. validator.recovery_writes and validator.unattended_writes stay 0.
-- Replaces: security.pilot_write_validate_v1 as shipped by s1663 (md5 56dac0a8427560f64bbd6c807884a98a), security.pilot_write_validate_batch_v1
--           as shipped by s1620 (md5 c9715b9f8d0f4b7f6734ace153e701b2) and the version label of security.pilot_write_validator_qualify_v1 as shipped
--           by s1663 (md5 150a82a3e3d2cfb7e76d59ef6f2c0679), in place by exact replacements, each found once.
-- Retires: newest-only batch selection; invalid for a write a later receipted write overwrote.
-- One new setting. No new table, column or job. Nothing dropped or deleted. Consumer APIs untouched (G3).

do $pre$
begin
  if md5(pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure)) <> '56dac0a8427560f64bbd6c807884a98a' then
    raise exception 'CF247_S1664_PRECHECK: security.pilot_write_validate_v1 is not the s1663 definition';
  end if;
  if md5(pg_get_functiondef('security.pilot_write_validate_batch_v1(integer)'::regprocedure)) <> 'c9715b9f8d0f4b7f6734ace153e701b2' then
    raise exception 'CF247_S1664_PRECHECK: security.pilot_write_validate_batch_v1 is not the s1620 definition';
  end if;
  if md5(pg_get_functiondef('security.pilot_write_validator_qualify_v1(bigint)'::regprocedure)) <> '150a82a3e3d2cfb7e76d59ef6f2c0679' then
    raise exception 'CF247_S1664_PRECHECK: security.pilot_write_validator_qualify_v1 is not the s1663 definition';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1664_PRECHECK: a validator write switch is on';
  end if;
end
$pre$;

-- (a) the share of each batch taken from the oldest unjudged receipts (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'validator.batch_oldest_share', 'Write validator: share of each batch taken from the oldest receipts',
        'Each batch run takes this share of its receipts from the oldest not yet judged within the lookback, and the rest from the newest, and works through them in turn, so older receipts are never starved by new ones.',
        'number', to_jsonb(0.5), 0, 1, 'share', 1115, 'Job sizes', 'security.pilot_write_validate_batch_v1 (s1664)', 'CF-247 s1664 (COORD-20261206-201)')
on conflict do nothing;

do $s1664$
declare d text; o text; n text;
begin
  -- (b) the validator
  d := pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure);
  o := $o$'pilot-write-validator-v9 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63; s1649 C70; s1660 quote on page; s1661 corrections; s1663 C82)';$o$;
  n := $n$'pilot-write-validator-v10 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63; s1649 C70; s1660 quote on page; s1661 corrections; s1663 C82; s1664 superseded)';$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1664: version not found once'; end if;
  d := replace(d, o, n);
  o := $o$v_wrote_at timestamptz; v_wrote_ev bigint;$o$;
  n := $n$v_wrote_at timestamptz; v_wrote_ev bigint; v_newer bigint;$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1664: declarations not found once'; end if;
  d := replace(d, o, n);
  o := $o$          v_state := 'invalid'; v_reason := case when v_row is null then 'row_missing' else 'value_differs' end;$o$;
  n := $n$          -- s1664 (COORD-201): a newer receipted write on the same row that carries every differing field with the row's value, and is not invalid
          if v_row is not null and cardinality(v_bad) > 0 then
            select x.id into v_newer from pipeline.admin_control_events x
             where x.id > p_event and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')
               and (x.detail->>'row_id' = tg->>'row' or x.detail->>'entity_id' = tg->>'row')
               and jsonb_typeof(x.detail->'after') = 'object'
               and not exists (select 1 from unnest(v_bad) k where not ((x.detail->'after') ? k and (x.detail->'after'->k) = (v_row->k)))
               and coalesce((select l.state from pipeline.pilot_write_outcomes l where l.receipt_event_id = x.id order by l.id desc limit 1), '') <> 'invalid'
             order by x.id desc limit 1;
          end if;
          if v_newer is not null then
            v_state := 'cannot_validate'; v_reason := 'superseded_by_newer_write'; v_missing := v_missing || 'newer_receipt_valid'::text; v_sup := v_newer;
          else
            v_state := 'invalid'; v_reason := case when v_row is null then 'row_missing' else 'value_differs' end;
          end if;$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1664: invalid branch not found once'; end if;
  d := replace(d, o, n);
  execute d;

  -- (a) the batch
  d := pg_get_functiondef('security.pilot_write_validate_batch_v1(integer)'::regprocedure);
  o := $o$  r record; v jsonb; v_counts jsonb := '{}'::jsonb; v_done int := 0; v_err int := 0; v_def int := 0; v_t0 timestamptz := clock_timestamp();$o$;
  n := $n$  r record; v jsonb; v_counts jsonb := '{}'::jsonb; v_done int := 0; v_err int := 0; v_def int := 0; v_t0 timestamptz := clock_timestamp();
  v_old int;  -- s1664: receipts taken from the oldest end$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1664: batch declarations not found once'; end if;
  d := replace(d, o, n);
  o := $o$  for r in
    select x.id from pipeline.admin_control_events x
     where x.created_at >= now() - make_interval(days => v_days)
       and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')
       and not exists (select 1 from pipeline.pilot_write_outcomes o where o.receipt_event_id = x.id and o.validated_at > now() - make_interval(hours => v_hours))
     order by x.id desc
     limit v_limit
  loop$o$;
  n := $n$  v_old := floor(v_limit * least(greatest(security.pipeline_num_v1('validator.batch_oldest_share', 0.5), 0), 1))::int;
  -- s1664: the oldest share and the newest rest, worked through in turn so the read-back budget reaches both
  for r in
    with due as (
      select x.id from pipeline.admin_control_events x
       where x.created_at >= now() - make_interval(days => v_days)
         and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')
         and not exists (select 1 from pipeline.pilot_write_outcomes o where o.receipt_event_id = x.id and o.validated_at > now() - make_interval(hours => v_hours))),
    oldest as (select d1.id, row_number() over (order by d1.id asc) rn, 0 side from (select id from due order by id asc limit v_old) d1),
    newest as (select d2.id, row_number() over (order by d2.id desc) rn, 1 side from (select id from due where id not in (select id from oldest) order by id desc limit v_limit - v_old) d2)
    select u.id from (select * from oldest union all select * from newest) u
     order by u.rn, u.side
  loop$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1664: batch selection not found once'; end if;
  d := replace(d, o, n);
  execute d;

  d := pg_get_functiondef('security.pilot_write_validator_qualify_v1(bigint)'::regprocedure);
  o := $o$'pilot-write-validator-v9 (s1620 to s1663) + recovery-v1 (s1621)'$o$;
  n := $n$'pilot-write-validator-v10 (s1620 to s1664) + recovery-v1 (s1621)'$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1664: qualify version not found once'; end if;
  d := replace(d, o, n);
  execute d;
end
$s1664$;

revoke all on function security.pilot_write_validate_v1(bigint, integer, boolean), security.pilot_write_validator_qualify_v1(bigint)
  from public, anon, authenticated, service_role;

do $post$
begin
  if pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure) not like '%pilot-write-validator-v10%' then
    raise exception 'CF247_S1664_POSTCHECK: validate_v1 is not v10';
  end if;
  if pg_get_functiondef('security.pilot_write_validate_batch_v1(integer)'::regprocedure) not like '%validator.batch_oldest_share%' then
    raise exception 'CF247_S1664_POSTCHECK: the batch does not take the oldest share';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1664_POSTCHECK: a validator write switch is on';
  end if;
end
$post$;
