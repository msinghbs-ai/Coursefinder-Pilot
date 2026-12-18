-- CF-247 s2030 Second-pass recovery of incomplete queue_read decisions (Engine-ReaderGateMaintenance; PC-V743-AU53-21 #3651 item 1)
-- A queue_read decided before read contracts (s1939) records executed = {"queued": <evidence>} and names no contract receipt. The gap
-- controller skipped any pair whose decision fingerprint was unchanged, so such a pair was never read on the intended build (ANU 070007B,
-- 18 Dec: 864 open 2027 states, 162 deadlines). Such a marker is not proof of completion: in the normal bounded selection the pair now goes
-- through the existing s2015 contract path (equivalent receipt seed first, otherwise one stored-only read within the existing read budget,
-- daily caps and retry limits). Once it carries a contract receipt the usual unchanged skip applies again (idempotent). No new selection,
-- cap, schedule, capture or spend; nothing is submitted outside the controller's own tick.
-- Replaces: nothing
-- Retires: nothing
do $g$
declare d text; md text;
  a_old constant text := $o$         and prev.executed->>'receipt_state' = 'skipped_filled'
         and d->>'action' = 'queue_read' and nullif(d->>'page_evidence_id','') is not null
    ) then$o$;
  a_new constant text := $o$         and prev.executed->>'receipt_state' = 'skipped_filled'
         and d->>'action' = 'queue_read' and nullif(d->>'page_evidence_id','') is not null
    ) and not exists (  -- CF-247 s2030: a queue_read marker from before read contracts names no receipt; it is not a completed read
      select 1 from pipeline.gap_controller_state prev
       where (prev.course_id, prev.attribute, prev.reporting_year) = (p.course_id, p.attribute, v_year)
         and prev.action = 'queue_read' and prev.executed ? 'queued' and not (prev.executed ? 'receipt')
         and d->>'action' = 'queue_read' and nullif(d->>'page_evidence_id','') is not null
    ) then$o$;
begin
  d := pg_get_functiondef('security.gap_controller_tick_v2(integer,numeric,integer)'::regprocedure);
  md := md5(d);
  if position('CF-247 s2030' in d) = 0 then
    if md <> '02419f75cc49ab5cd72a8651d918f23f' then raise exception 's2030: gap controller is not the expected version (%)', md; end if;
    if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's2030: anchor'; end if;
    execute replace(d, a_old, a_new);
  end if;
end $g$;

do $rb$
begin
  if position('CF-247 s2030' in pg_get_functiondef('security.gap_controller_tick_v2(integer,numeric,integer)'::regprocedure)) = 0 then raise exception 's2030 read-back'; end if;
end $rb$;
