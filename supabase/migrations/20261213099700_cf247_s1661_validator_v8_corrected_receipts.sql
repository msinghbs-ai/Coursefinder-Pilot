-- CF-247 s1661 (S2-Dev-C, 6 Dec 2026; COORD-20261206-186; C58): write validator v8: a corrected receipt is judged with its correction applied.
-- Renumbered from 20261213099500 to 20261213099700 after S2-Build's s1653 took 099500 (COORD-20261206-187/188); (b) approved in COORD-187.
--   Lanes fix a receipt by writing a later receipt that cites it: AER with detail.corrects_event (96638 to 96703 correct 95904 to 95969, whose cited
--   source was an entry_matrix_sources id), English with detail.follow_up_of and detail.original_write_event (eng_receipt_fix: the source_id set on
--   the row later). Receipts are append-only, so the original stays invalid. COORD-186 counts 126 such false invalids; live on 6 Dec 00:50 there
--   are 319 invalid receipts that a later receipt cites this way.
--   (a) security.pilot_write_validate_v1: the newest later pilot write receipt on the same row whose corrects_event, follow_up_of or
--       original_write_event is this receipt is its correction. The receipt is judged with the correction applied: its after takes the
--       correction's after keys, and its source_id, evidence and evidence_id are the correction's where the correction carries them. Every C58
--       check then runs as before. Recorded in checks.correction (event, the parts taken). A correction of another row is ignored.
--   (b) The source a receipt cites is detail.source_id, or else the source_id its own after writes into the row (the English receipts carry the
--       source only there). The source must still exist in pipeline.sources; a receipt with neither is still receipt_incomplete (source).
--       Live on 6 Dec 00:50: 531 receipt_incomplete (source) receipts carry a registered source in their after.
--   (c) The qualification pack gains corrected_receipt (valid/matches) and source_from_after (valid/matches): 41 cases.
--   The validator md5 changes, so qualification 11 stops counting and the standing jobs pause (R5) until the post-deploy qualification run passes.
--   validator.recovery_writes and validator.unattended_writes stay 0.
-- Replaces: security.pilot_write_validate_v1 as shipped by s1660 (md5 5c276d06feaf7c4b4aee8fb5ddeb1a28) and security.pilot_write_validator_qualify_v1
--           as shipped by s1660 (md5 4724f4d5e6cc0492bad2930e6e066aab), in place by exact replacements, each found once.
-- Retires: judging a corrected receipt without its correction; detail.source_id as the only place a receipt cites its source.
-- No new table, column, job or setting. No reader, controller or pilot write path is changed; no other chat's function is touched. Nothing dropped
-- or deleted. Consumer APIs untouched (G3).

do $pre$
begin
  if md5(pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure)) <> '5c276d06feaf7c4b4aee8fb5ddeb1a28' then
    raise exception 'CF247_S1661_PRECHECK: security.pilot_write_validate_v1 is not the s1660 definition';
  end if;
  if md5(pg_get_functiondef('security.pilot_write_validator_qualify_v1(bigint)'::regprocedure)) <> '4724f4d5e6cc0492bad2930e6e066aab' then
    raise exception 'CF247_S1661_PRECHECK: security.pilot_write_validator_qualify_v1 is not the s1660 definition';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1661_PRECHECK: a validator write switch is on';
  end if;
end
$pre$;

do $s1661$
declare d text; o text; n text;
begin
  d := pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure);

  o := $o$'pilot-write-validator-v7 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63; s1649 C70; s1660 quote on page)';$o$;
  n := $n$'pilot-write-validator-v8 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63; s1649 C70; s1660 quote on page; s1661 corrections)';$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1661: version not found once'; end if;
  d := replace(d, o, n);

  o := $o$  v_off boolean; v_rr_any boolean; v_rr_ack boolean;$o$;
  n := $n$  v_off boolean; v_rr_any boolean; v_rr_ack boolean; v_cfx_id bigint; v_cfx jsonb; v_cfx_parts text[] := '{}';$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1661: declarations not found once'; end if;
  d := replace(d, o, n);

  -- (a) the correction, applied to the receipt as read (receipts themselves are append-only and never changed)
  o := $o$  select * into p from pipeline.pilot_write_outcomes x where x.receipt_event_id = p_event order by x.id desc limit 1;
$o$;
  n := $n$  select * into p from pipeline.pilot_write_outcomes x where x.receipt_event_id = p_event order by x.id desc limit 1;
  -- s1661 (COORD-186): the newest later receipt on the same row that cites this one as corrected is applied to it
  select x.id, x.detail into v_cfx_id, v_cfx
    from pipeline.admin_control_events x
   where x.id > p_event and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')
     and (x.detail->>'corrects_event' = p_event::text or x.detail->>'follow_up_of' = p_event::text or x.detail->>'original_write_event' = p_event::text)
     and coalesce(x.detail->>'row_id', x.detail->>'entity_id', '') = coalesce(e.detail->>'row_id', e.detail->>'entity_id', '')
   order by x.id desc limit 1;
  if v_cfx_id is not null then
    if jsonb_typeof(v_cfx->'after') = 'object' and jsonb_typeof(e.detail->'after') = 'object' then
      e.detail := jsonb_set(e.detail, '{after}', (e.detail->'after') || (v_cfx->'after')); v_cfx_parts := v_cfx_parts || 'after'::text;
    end if;
    if coalesce(v_cfx->>'source_id', '') <> '' then e.detail := e.detail || jsonb_build_object('source_id', v_cfx->'source_id'); v_cfx_parts := v_cfx_parts || 'source_id'::text; end if;
    if jsonb_typeof(v_cfx->'evidence') = 'object' then e.detail := e.detail || jsonb_build_object('evidence', v_cfx->'evidence'); v_cfx_parts := v_cfx_parts || 'evidence'::text; end if;
    if coalesce(v_cfx->>'evidence_id', '') <> '' then e.detail := e.detail || jsonb_build_object('evidence_id', v_cfx->'evidence_id'); v_cfx_parts := v_cfx_parts || 'evidence_id'::text; end if;
    v_checks := v_checks || jsonb_build_object('correction', jsonb_build_object('event', v_cfx_id, 'parts', to_jsonb(v_cfx_parts)));
  end if;
$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1661: correction anchor not found once'; end if;
  d := replace(d, o, n);

  -- (b) the source the receipt cites: detail.source_id, or else the source_id its own after writes
  o := $o$  v_src := nullif(e.detail->>'source_id', '');$o$;
  n := $n$  v_src := coalesce(nullif(e.detail->>'source_id', ''), case when jsonb_typeof(e.detail->'after') = 'object' then nullif(e.detail->'after'->>'source_id', '') end);  -- s1661$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1661: source line not found once'; end if;
  d := replace(d, o, n);
  execute d;

  -- (c) the qualification pack
  d := pg_get_functiondef('security.pilot_write_validator_qualify_v1(bigint)'::regprocedure);
  o := $o$r5 uuid := gen_random_uuid(); r6 uuid := gen_random_uuid(); rx uuid := gen_random_uuid();$o$;
  n := $n$r5 uuid := gen_random_uuid(); r6 uuid := gen_random_uuid(); r7 uuid := gen_random_uuid(); rx uuid := gen_random_uuid();$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1661: qualify declarations not found once'; end if;
  d := replace(d, o, n);
  o := $o$(r5, 'E', 500, 'inactive'), (r6, 'F', 600, 'active');$o$;
  n := $n$(r5, 'E', 500, 'inactive'), (r6, 'F', 600, 'active'), (r7, 'G', 700, 'active');$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1661: qualify fixtures not found once'; end if;
  d := replace(d, o, n);
  o := $o$    -- recovered on re-validation: invalid, the row is repaired, then recovered
$o$;
  n := $n$    -- s1661: a receipt citing a source that does not exist, corrected by a later receipt that cites it (corrects_event), is judged corrected
    insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_corr_old', 's1621-qualification',
      v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r7, 'after', jsonb_build_object('value', 'G'), 'source_id', gen_random_uuid())) returning id into e_old;
    insert into pipeline.admin_control_events (area, action, target, detail) values (c_area, 'q_corr_new', 's1621-qualification',
      v_def || jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r7, 'after', jsonb_build_object('value', 'G'), 'corrects_event', e_old)) returning id into e_new;
    v := security.pilot_write_validate_v1(e_old, 0, false);
    v_cases := v_cases || jsonb_build_object('case', 'corrected_receipt', 'event', e_old, 'expect', 'valid/matches',
      'got', (v->>'state') || '/' || (v->>'reason'), 'pass', (v->>'state') || '/' || (v->>'reason') = 'valid/matches' and (v->'checks'->'correction'->>'event')::bigint = e_new);
    -- s1661: the source cited only in the receipt's own after
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('source_from_after', c_area, 'q_src_after',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r7, 'source_id', null, 'after', jsonb_build_object('value', 'G', 'source_id', v_def->>'source_id')), 'valid/matches');

    -- recovered on re-validation: invalid, the row is repaired, then recovered
$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1661: qualify cases not found once'; end if;
  d := replace(d, o, n);
  o := $o$'pilot-write-validator-v7 (s1620 to s1660) + recovery-v1 (s1621)'$o$;
  n := $n$'pilot-write-validator-v8 (s1620 to s1661) + recovery-v1 (s1621)'$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1661: qualify version not found once'; end if;
  d := replace(d, o, n);
  execute d;
end
$s1661$;

revoke all on function security.pilot_write_validate_v1(bigint, integer, boolean), security.pilot_write_validator_qualify_v1(bigint)
  from public, anon, authenticated, service_role;

do $post$
begin
  if pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure) not like '%pilot-write-validator-v8%' then
    raise exception 'CF247_S1661_POSTCHECK: validate_v1 is not v8';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1661_POSTCHECK: a validator write switch is on';
  end if;
end
$post$;
