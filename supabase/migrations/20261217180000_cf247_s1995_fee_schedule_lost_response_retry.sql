-- CF-247 s1995 Engine-FeeScheduleLostResponseRetry (Platform Admin, approved by name under Rule 0, 17 Dec 2026 21:25 AEDT).
-- Fault: security.brain_fee_schedule_step_v1 waits for its container reply by request id in net._http_response. Those rows expire, so a reply that
--   was never read before it expired leaves the step answering RETAINED_SCHEDULE_WORKER_PENDING for ever (Melbourne gaps 5191 and 8437 since 9 and
--   13 Dec 2026). That is V74 T11 ("retry after lost response") on the fee route.
-- Change (scope as approved: re-request ONCE from the same stored copy; no new fetch, no spend, no change to proof rules, identity or limits):
--   1. pipeline.brain_fee_schedule_work.lost_retry_of (new nullable column): the request id whose reply was lost and has been re-requested once for
--      the current action. Cleared when the step moves to a new action.
--   2. In the step, a missing reply is still "pending" while its request is queued (net.http_request_queue), within its lease
--      (pipeline.edge_invocations.lease_until) or younger than the setting
--      pipeline / fee_schedule.lost_reply_after_minutes. Past that:
--        - one re-request of the same action, the same stored copy (the pinned evidence id and hash), the same mode and schedule, through the same
--          pipeline.svc_pilot_submit_nonce('fee-schedule-etl', ...) call, recorded as attempt 2 with retry_of = the lost request in
--          pipeline.edge_invocations; answer wait / RETAINED_SCHEDULE_REREQUESTED;
--        - a second lost reply for the same action holds the gap: RETAINED_SCHEDULE_WORKER_LOST;
--        - when another open gap of the same university and schedule pins a newer stored copy, this gap does not re-request; it holds as
--          RETAINED_SCHEDULE_SUPERSEDED, so one schedule is applied once and never from an older copy after a newer one.
--   Unchanged: every proof, identity, host, registration, preview, apply, validator and read-back check; retained values (nothing is reversed);
--   the dispatcher (d74-fee-schedules) and its limits. No job, no schedule.
-- Replaces: security.brain_fee_schedule_step_v1(bigint, text) (live md5 32bda80defb914c151dbebd057024f76 after s1993; two guarded edits)
-- Retires: nothing
alter table pipeline.brain_fee_schedule_work add column if not exists lost_retry_of bigint;
comment on column pipeline.brain_fee_schedule_work.lost_retry_of is
  'CF-247 s1995: the request id whose container reply was lost (not queued, past fee_schedule.lost_reply_after_minutes) and was re-requested once for the current action; null after a new action.';

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
select 'pipeline', 'fee_schedule.lost_reply_after_minutes', 'Fee schedule: lost reply after',
  'A fee-schedule step whose container reply has not arrived, and whose request is no longer queued, is treated as lost after this many minutes and re-requested once from the same stored copy.',
  'number', to_jsonb(30), 5, 1440, 'minutes', 3997,
  (select s.section from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'brain.item_slow_ms'),
  'security.brain_fee_schedule_step_v1 (s1995)', 'CF-247 s1995 (Platform Admin 17 Dec 2026 21:25): Engine-FeeScheduleLostResponseRetry'
on conflict (toolset_key, key) do nothing;

do $e$
declare d text := replace(pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure), chr(13), '');
        a1_old constant text := $o$      request_action=p_action,request_id=requested,updated_at=now() where gap_id=p_gap;$o$;
        a1_new constant text := $n$      request_action=p_action,request_id=requested,lost_retry_of=null,updated_at=now() where gap_id=p_gap;  -- s1995: a new action has its own one re-request$n$;
        a2_old constant text := $o$  if response.id is null then return jsonb_build_object('status','wait','reason','RETAINED_SCHEDULE_WORKER_PENDING'); end if;$o$;
        a2_new constant text := $n$  if response.id is null then
    -- s1995 Engine-FeeScheduleLostResponseRetry: a reply that is still queued, or younger than the setting, is pending
    if exists(select from net.http_request_queue q where q.id=work.request_id)
       or exists(select from pipeline.edge_invocations i where i.request_id=work.request_id and i.lease_until>now())
       or work.updated_at > now()-make_interval(mins => greatest(5,security.pipeline_num_v1('fee_schedule.lost_reply_after_minutes',30)::integer)) then
      return jsonb_build_object('status','wait','reason','RETAINED_SCHEDULE_WORKER_PENDING');
    end if;
    if work.lost_retry_of is not null then  -- this action's one re-request is spent
      return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'RETAINED_SCHEDULE_WORKER_LOST');
    end if;
    if exists(select from pipeline.brain_fee_schedule_work o
        join pipeline.gap_register og on og.id=o.gap_id and og.state='open'
        join pipeline.evidence_artifacts oe on oe.id=o.evidence_id
        join pipeline.evidence_artifacts me on me.id=work.evidence_id
      where o.gap_id<>p_gap and o.provider_id=work.provider_id and o.schedule_key=work.schedule_key
        and o.reporting_year=work.reporting_year and oe.captured_at>me.captured_at) then
      return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'RETAINED_SCHEDULE_SUPERSEDED');
    end if;
    perform set_config('edge.attempt','2',true), set_config('edge.retry_of',work.request_id::text,true);  -- lineage in pipeline.edge_invocations
    requested:=pipeline.svc_pilot_submit_nonce('fee-schedule-etl',jsonb_build_object('mode',mode,
      'schedule',reg.schedule_key,'provider_id',gap.provider_id,'retained_only',true,
      'storage_path',artifact.storage_path,'expected_sha256',artifact.content_hash));
    perform set_config('edge.attempt','',true), set_config('edge.retry_of','',true);
    update pipeline.brain_fee_schedule_work set lost_retry_of=work.request_id,request_id=requested,updated_at=now() where gap_id=p_gap;
    return jsonb_build_object('status','wait','reason','RETAINED_SCHEDULE_REREQUESTED','request_id',requested,'lost_request_id',work.request_id);
  end if;$n$;
begin
  if md5(pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure)) <> '32bda80defb914c151dbebd057024f76' then
    raise exception 's1995: security.brain_fee_schedule_step_v1 is not the s1993 body';
  end if;
  if (length(d)-length(replace(d,a1_old,'')))/length(a1_old) <> 1 then raise exception 's1995: request anchor not found once'; end if;
  if (length(d)-length(replace(d,a2_old,'')))/length(a2_old) <> 1 then raise exception 's1995: pending anchor not found once'; end if;
  execute replace(replace(d,a1_old,a1_new),a2_old,a2_new);
end $e$;

do $rb$
declare d text := pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure);
begin
  if d !~ 'RETAINED_SCHEDULE_REREQUESTED' or d !~ 'RETAINED_SCHEDULE_WORKER_LOST' or d !~ 'RETAINED_SCHEDULE_SUPERSEDED'
     or d !~ 'lost_retry_of=null' then raise exception 's1995 read-back: step'; end if;
  if not exists(select from pipeline.platform_toolset_settings s where s.toolset_key='pipeline' and s.key='fee_schedule.lost_reply_after_minutes') then
    raise exception 's1995 read-back: setting'; end if;
end $rb$;
