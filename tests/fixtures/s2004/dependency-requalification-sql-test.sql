-- Guards: CF-247 s2004 Engine-BindingDependencyRequalification (Platform Admin approval by name, 17 Dec 2026 23:13; v7.4.3 MAINT-04): an exception whose
-- cause changed after its input was requested is requeued once; one whose cause changed before its input is left alone; the step asks again only for an
-- answered non-apply request older than the change. One rolled-back transaction after the migration. Prints PASS/FAIL lines.
begin;
-- local stand-in only: the live register holds this rule row
insert into pipeline.recovery_rules (rule_key, symptom, action_kind, reason) select 'gap_reevaluate', 'fixture', 're_step', 'fixture stand-in'
  where not exists (select from pipeline.recovery_rules where rule_key = 'gap_reevaluate');
do $t$
declare p uuid := (select id from catalogue.providers order by id limit 1); g1 bigint; g2 bigint; r jsonb; fl bigint; s text;
begin
  select id into fl from pipeline.enrichment_flags order by id limit 1;
  insert into pipeline.gap_register (gap_kind, scope_kind, scope_key, provider_id, module, evidence, opened_by, source_key, state)
  values ('unresolved_hold', 'university', 's2004-a', p, 'fees', '{}'::jsonb, 's2004 fixture', 's2004-a', 'open') returning id into g1;
  insert into pipeline.gap_register (gap_kind, scope_kind, scope_key, provider_id, module, evidence, opened_by, source_key, state)
  values ('unresolved_hold', 'university', 's2004-b', p, 'fees', '{}'::jsonb, 's2004 fixture', 's2004-b', 'open') returning id into g2;
  insert into pipeline.brain_gap_progress (gap_id, flag_id, class_key, version, state, opened_at, finished_at)
  values (g1, fl, 'fee_schedule_source_missing', 2, 'exception', now() - interval '60 minutes', now() - interval '5 minutes'),
         (g2, fl, 'fee_schedule_source_missing', 2, 'exception', now() - interval '60 minutes', now() - interval '5 minutes');
  -- gap 1 asked at -30 min; gap 2 asked at -10 min
  insert into pipeline.brain_fee_schedule_work (gap_id, provider_id, reporting_year, request_action, updated_at)
  values (g1, p, 2027, 'year_context_read', now() - interval '30 minutes'), (g2, p, 2027, 'year_context_read', now() - interval '10 minutes');
  -- the university's fee rule changed at -20 min: after gap 1's request, before gap 2's; both gave up after it
  insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason, created_at)
  values ('provider', p, 'fees', 'companion_first_year_patterns', '["s2004 fixture wording"]'::jsonb, 'active', 's2004 fixture', now() - interval '20 minutes');
  r := security.gap_reevaluate_v2(50, p);
  select string_agg(gap_id || ':' || state, ',' order by gap_id) into s from pipeline.brain_gap_progress where gap_id in (g1, g2);
  if s = g1 || ':queued,' || g2 || ':exception' then raise notice 'PASS 1 a cause change after the input was requested requeues; one before it does not'; else raise notice 'FAIL 1 % %', s, r; end if;
  -- once only: a second pass with no further change leaves it
  update pipeline.brain_gap_progress set state = 'exception', finished_at = now() where gap_id = g1;
  r := security.gap_reevaluate_v2(50, p);
  if (select state from pipeline.brain_gap_progress where gap_id = g1) = 'exception' then raise notice 'PASS 2 one requeue per cause change'; else raise notice 'FAIL 2 %', r; end if;
  -- 3. the step asks again only for an answered, non-apply request older than the change (read from the deployed body)
  s := pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure);
  if s ~ $re$p_action <> 'schedule_apply' and work\.request_id is not null$re$ and s ~ 'exists \(select from net\._http_response n0 where n0\.id = work\.request_id\)'
     and s ~ 'work\.updated_at < coalesce\(security\.gap_cause_changed_at_v1\(gap\.provider_id'
    then raise notice 'PASS 3 the step asks again only for an answered non-apply request older than the change'; else raise notice 'FAIL 3'; end if;
end $t$;
rollback;
