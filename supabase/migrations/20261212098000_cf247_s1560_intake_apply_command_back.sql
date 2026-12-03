-- CF-247 s1560 (S1-Build, 3 Dec 2026). P0 INCIDENT 20261203-1014 follow-up: the intake-dates-apply rule gets its registered command back.
-- Replaces: the intake-dates-apply admission rule command set by s1555 (20261212090000).
-- Retires: nothing (security.intake_dates_apply_run_v1 stays; the restart change registers it properly).
--
-- s1555 changed pipeline.admission_rules.call_sql for intake-dates-apply but not its registered md5 (call_md5), so the admission runner has refused
-- the rule every minute since 10:26 AEDT ("call_sql changed since registration (md5)") and the apply has not run since 09:26.
-- Platform Admin 3 Dec 2026 11:05: put the old command back, repository first, smallest change. The registered md5 (964e69324c0b23eda84a35323c8b766d)
-- is the md5 of exactly this command, so the rule runs again as it did at 09:26. The apply's per-university report (s1555) is still returned by
-- security.intake_dates_apply_v1; it is not kept as telemetry until the restart change registers the one-statement command.
-- Rollback: update pipeline.admission_rules set call_sql = $c$select security.intake_dates_apply_run_v1(security.pipeline_num_v1('batch.intake_dates_apply', 200)::int)$c$ where rule_code = 'intake-dates-apply';
--           (this brings back the refusal; use only with the matching call_md5 change).
-- No new cron, no setting, nothing dropped.

update pipeline.admission_rules
   set call_sql = $c$select security.intake_dates_apply_v1(security.pipeline_num_v1('batch.intake_dates_apply', 200)::int); select security.intake_publication_check_v1()$c$,
       last_error = null, updated_at = now()
 where rule_code = 'intake-dates-apply'
   and call_sql = $c$select security.intake_dates_apply_run_v1(security.pipeline_num_v1('batch.intake_dates_apply', 200)::int)$c$;

do $post$
begin
  if not exists (select 1 from pipeline.admission_rules where rule_code = 'intake-dates-apply' and call_md5 = md5(call_sql)
                    and call_sql = $c$select security.intake_dates_apply_v1(security.pipeline_num_v1('batch.intake_dates_apply', 200)::int); select security.intake_publication_check_v1()$c$) then
    raise exception 's1560 post-check: intake-dates-apply does not hold its registered command';
  end if;
end $post$;
