-- CF-247 s1998 Engine-FeeScheduleLostResponseRetry correction (SS-Programme-Control PC-MEL-RUN-20261217, admin #3480: "Lost response does not
--   establish failed execution ... Never duplicate an apply operation"; within the Platform Admin's approval by name, 17 Dec 2026 21:25 AEDT).
-- s1995 re-requests a lost reply once for any step. A lost reply of the apply step may follow an apply that ran and wrote, so it is never
--   re-requested: the gap holds as RETAINED_SCHEDULE_APPLY_REPLY_LOST for a person, with the lost request id. The read-only steps (year context,
--   preview, source registration) keep their one re-request. This only narrows s1995.
-- Replaces: security.brain_fee_schedule_step_v1(bigint, text) (live md5 47fb6d2110dce74fa70b043655427839 after s1995; one guarded edit)
-- Retires: nothing
do $e$
declare d text := replace(pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure), chr(13), '');
        a_old constant text := $o$    if work.lost_retry_of is not null then  -- this action's one re-request is spent
      return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'RETAINED_SCHEDULE_WORKER_LOST');
    end if;$o$;
        a_new constant text := $n$    if work.lost_retry_of is not null then  -- this action's one re-request is spent
      return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'RETAINED_SCHEDULE_WORKER_LOST');
    end if;
    if p_action='schedule_apply' then  -- s1998: an apply whose reply is lost may have written; never applied twice
      return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'RETAINED_SCHEDULE_APPLY_REPLY_LOST');
    end if;$n$;
begin
  if md5(pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure)) <> '47fb6d2110dce74fa70b043655427839' then
    raise exception 's1998: security.brain_fee_schedule_step_v1 is not the s1995 body';
  end if;
  if (length(d)-length(replace(d,a_old,'')))/length(a_old) <> 1 then raise exception 's1998: anchor not found once'; end if;
  execute replace(d,a_old,a_new);
end $e$;

do $rb$
begin
  if pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure) !~ 'RETAINED_SCHEDULE_APPLY_REPLY_LOST' then raise exception 's1998 read-back'; end if;
end $rb$;
