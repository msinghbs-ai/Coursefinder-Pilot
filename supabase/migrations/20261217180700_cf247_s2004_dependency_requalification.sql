-- CF-247 s2004 Engine-BindingDependencyRequalification (Platform Admin approval by name, 17 Dec 2026 23:13 AEDT; v7.4.3 MAINT-04 dependency-only retry).
-- Fault (measured live, Melbourne Study Abroad schedule, gap 9812): a fee-schedule step asked the reader at 23:57; the university's fee rule that decides the
--   answer was set at 00:00; the stale answer (00:00) sent the gap to exception at 00:28. Re-evaluation compares the cause change with the time the gap gave
--   up, not with the time its input was requested, so it never requeues; and even requeued, the step reuses the stored answer because the action is unchanged.
-- Change (two guarded edits; no job, schedule, spend or catalogue value):
--   1. security.gap_reevaluate_v2: an exception is requeued when its cause changed after the gap's input was requested (the fee-schedule work's request
--      time where there is one; otherwise when it gave up). The existing requeue marker still allows one requeue per change.
--   2. security.brain_fee_schedule_step_v1: an answered request older than a relevant cause change (gap_cause_changed_at_v1 for the gap's module) is asked
--      again once, from the same pinned stored copy. Never for schedule_apply (s1998: an apply is never repeated); never while a request is pending.
--      The new request gets its own one lost-reply retry (s1995).
-- Replaces: security.gap_reevaluate_v2(integer, uuid) (b13221f97cc33bf55c0788c2383a6788, one guarded edit);
--   security.brain_fee_schedule_step_v1(bigint, text) (c768b1c3fb936c99ca2cce246f4547b7, one guarded edit)
-- Retires: nothing
do $e$
declare d text; a_old text; a_new text;
begin
  if md5(pg_get_functiondef('security.gap_reevaluate_v2(integer,uuid)'::regprocedure)) <> 'b13221f97cc33bf55c0788c2383a6788' then
    raise exception 's2004: security.gap_reevaluate_v2 is not the expected body'; end if;
  d := replace(pg_get_functiondef('security.gap_reevaluate_v2(integer,uuid)'::regprocedure), chr(13), '');
  a_old := $o$    if v_changed is not null and v_changed > greatest(coalesce(g.finished_at, '-infinity'::timestamptz), security.brain_requeued_at_v1(g.id)) then$o$;
  a_new := $n$    -- CF-247 s2004: compared with the time the gap's input was requested (its fee-schedule request, where it has one), not when it gave up
    if v_changed is not null and v_changed > greatest(least(coalesce(g.finished_at, '-infinity'::timestamptz),
                                                            coalesce((select w.updated_at from pipeline.brain_fee_schedule_work w where w.gap_id = g.id), 'infinity'::timestamptz)),
                                                      security.brain_requeued_at_v1(g.id)) then$n$;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's2004: reevaluate anchor not found once'; end if;
  execute replace(d, a_old, a_new);

  if md5(pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure)) <> 'c768b1c3fb936c99ca2cce246f4547b7' then
    raise exception 's2004: security.brain_fee_schedule_step_v1 is not the expected body'; end if;
  d := replace(pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure), chr(13), '');
  a_old := $o$
  if work.request_action is distinct from p_action then
$o$;
  a_new := $n$
  -- CF-247 s2004: an answered request older than a relevant cause change is asked again once from the same pinned copy (never an apply; never while pending)
  if work.request_action is distinct from p_action
     or (p_action <> 'schedule_apply' and work.request_id is not null
         and exists (select from net._http_response n0 where n0.id = work.request_id)
         and work.updated_at < coalesce(security.gap_cause_changed_at_v1(gap.provider_id, coalesce(gap.module, 'fees')), '-infinity'::timestamptz)) then
$n$;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's2004: step anchor not found once'; end if;
  execute replace(d, a_old, a_new);
end $e$;

do $rb$
begin
  if pg_get_functiondef('security.gap_reevaluate_v2(integer,uuid)'::regprocedure) !~ 'CF-247 s2004' then raise exception 's2004 read-back: reevaluate'; end if;
  if pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure) !~ 'CF-247 s2004' then raise exception 's2004 read-back: step'; end if;
end $rb$;
