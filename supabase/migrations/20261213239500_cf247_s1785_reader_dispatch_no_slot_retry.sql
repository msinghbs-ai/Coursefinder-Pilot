-- CF-247 s1785 (S2-Build, 7 Dec 2026; COORD-20261207-388 item 1, engine defect 13): a reader job refused for want of a free reader slot is dispatched again.
--   Defect 13 ("container jobs stuck submitted, never dispatched"): the dispatch call to ondemand-reader-callback answers 200 {"ok":false,"refused":"HELD:NO_SLOT"}
--   when all reader slots are busy. The harvester recorded that as 'failed' and nothing ever asked again, so the job stayed 'submitted' (69 such refusals in 7 days;
--   7 Dec 22:16: three entry-table jobs during the requalification load). And a dispatch body over edge.retry_body_max_bytes (16384) was not kept, so even a
--   retry had nothing to send (an entry-table job's settings snapshot is about 16 to 60 KB).
--   1. security.edge_invocations_harvest_v1: a 'failed' call whose answer is the capacity refusal HELD:NO_SLOT, with its body kept and attempts left
--      (edge.retry_no_slot_max, new setting), is scheduled again with the usual backoff; otherwise it is abandoned with the reason. Kills keep their own rule.
--   2. edge.retry_body_max_bytes 16384 -> 131072 (inside its range 1024 to 262144), so dispatch bodies are kept for that retry.
-- Replaces: security.edge_invocations_harvest_v1 (94d33d88…), one exact insertion before the retry loop. Retires: nothing.
-- One setting added, one setting value changed (with its reason). No table, cron or edge function. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.edge_invocations_harvest_v1(integer)'::regprocedure)) not like '94d33d88%' then raise exception 's1785 pre-check: edge_invocations_harvest_v1'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by) values
  ('pipeline', 'edge.retry_no_slot_max', 'Edge calls: attempts for a call refused because no reader slot was free', 'A reader dispatch refused with HELD:NO_SLOT is asked again with the backoff until this many attempts; then it is abandoned with the reason.', 'number', '6', 1, 12, 'attempts', 1005, 'CF-247 s1785 (engine defect 13, COORD-20261207-388)', 'Edge functions', 'security.edge_invocations_harvest_v1')
on conflict (toolset_key, key) do nothing;

update pipeline.platform_toolset_settings set value = '131072'::jsonb, updated_at = now(),
       reason = 'CF-247 s1785 (engine defect 13): reader dispatch bodies (settings snapshots of 16 to 60 KB) are kept so a capacity refusal can be retried'
 where toolset_key = 'pipeline' and key = 'edge.retry_body_max_bytes' and value = '16384'::jsonb;

do $p$
declare d text := pg_get_functiondef('security.edge_invocations_harvest_v1(integer)'::regprocedure); k int;
  o text := $o$  for r in select i.request_id, i.function_name, i.body, i.attempt from pipeline.edge_invocations i where i.state = 'retry_scheduled'$o$;
  n text := $n$  -- s1785 (engine defect 13): a call refused only because no reader slot was free (HELD:NO_SLOT) is asked again with the backoff, whatever the kill rule
  update pipeline.edge_invocations i
     set state = case when i.body is null or i.body ? 'token' or i.attempt >= security.pipeline_num_v1('edge.retry_no_slot_max', 6)::int then 'abandoned' else 'retry_scheduled' end,
         next_retry_at = case when i.body is null or i.body ? 'token' or i.attempt >= security.pipeline_num_v1('edge.retry_no_slot_max', 6)::int then null
                              else now() + make_interval(secs => v_back * power(2, least(i.attempt, 6) - 1)::int) end,  -- fixed: the backoff stops doubling after six tries
         detail = coalesce(i.detail, '') || case when i.body is null then ' (no free reader slot; body not kept: not retried)' when i.body ? 'token' then ' (no free reader slot; one-time token: not retried)'
                                                 when i.attempt >= security.pipeline_num_v1('edge.retry_no_slot_max', 6)::int then ' (no free reader slot; attempts used)' else ' (no free reader slot: retry scheduled)' end
   where i.state = 'failed' and i.next_retry_at is null and coalesce(i.detail, '') like '%HELD:NO_SLOT%' and i.detail not like '%(no free reader slot%'
     and i.harvested_at > now() - interval '1 day';  -- fixed: a refusal older than a day is history, not work
$n$;
begin
  n := n || o;
  k := (length(d) - length(replace(d, o, ''))) / length(o);
  if k <> 1 then raise exception 's1785: retry-loop anchor found % times', k; end if;
  execute replace(d, o, n);
end $p$;
