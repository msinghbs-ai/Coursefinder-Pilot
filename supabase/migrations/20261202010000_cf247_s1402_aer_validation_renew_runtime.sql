-- CF-247 s1402 (30 Nov 2026, S2-Build, PC-20261130-0858-GDAM-PARALLEL item 4; integration S1-Build): the daily AER validation renewal runs in the database,
-- not in GitHub Actions. Two targets of the existing rollup scheduler (security.rollup_tick_v1; no new cron job, queue or engine) call
-- security.aer_validation_renew_v1('course') and ('matrix') daily. Each renews its rule's validation only on the standing rule of 18 Nov 2026 20:53 AEDT
-- (S1-AER s674): the last pass is at least aer.validation_renew_after_days old, the thresholds are unchanged (course reads 0.8 confidence, provider
-- tables 0.9, 8-character quotes), the validator is the definition the rule was given for (md5), the mode is 2 and admission is not suspended. Otherwise
-- nothing is written and the run fails with the reason; a validation that runs and does not pass also fails the run (its result in the error), so
-- Platform health (security.platform_health_consolidated_v1, dispatchers:rollup_targets) and Data Delivery show it as failed, never as a success.
-- Load: a daily no-op check (two indexed max() reads) except every aer.validation_renew_after_days days; no other job runs the validators.
-- Same checks, validators and control event as scripts/aer-validation-renew.mjs; the workflow loses its schedule and stays for status and a manual renewal.
-- Live evidence: the scheduled workflow started up to 9 hours late (29 Nov: due 07:17 UTC, ran 16:17 UTC); course validation ~13 s, provider tables ~52 s.
-- Replaces: the schedule of .github/workflows/aer-validation-renew.yml (manual dispatch kept)
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $g$ begin
  if md5(pg_get_functiondef('security.aer_machine_validate_v1()'::regprocedure)) <> '945077fe5dc291cc0893976f8fe65aef'
     or md5(pg_get_functiondef('security.aer_matrix_machine_validate_v1()'::regprocedure)) <> '162cfa24e35bfcc9100c1bea81c61b6a' then
    raise exception 'CF-247 s1402: an AER validator is not the definition the standing rule of 18 Nov 2026 was given for';
  end if;
  if exists (select 1 from pipeline.rollup_targets where target_code in ('aer-validation-renew-course', 'aer-validation-renew-matrix')) then
    raise exception 'CF-247 s1402: the renewal targets are already registered';
  end if;
end $g$;

create or replace function security.aer_validation_renew_v1(p_rule text)
returns jsonb language plpgsql volatile security definer set search_path to '' as $f$
declare
  -- fixed: what the standing rule of 18 Nov 2026 20:53 names as unchanged and the validators it was given for (a changed validator needs a new decision)
  v_fn text := case p_rule when 'course' then 'security.aer_machine_validate_v1()' when 'matrix' then 'security.aer_matrix_machine_validate_v1()' end;
  v_md5 text := case p_rule when 'course' then '945077fe5dc291cc0893976f8fe65aef' else '162cfa24e35bfcc9100c1bea81c61b6a' end;
  v_mode_key text := case p_rule when 'course' then 'aer.machine_mode' else 'aer.matrix_machine_mode' end;
  v_conf_key text := case p_rule when 'course' then 'aer.machine_min_confidence' else 'aer.matrix_machine_min_confidence' end;
  v_conf numeric := case p_rule when 'course' then 0.8 else 0.9 end;
  v_after numeric := security.pipeline_num_v1('aer.validation_renew_after_days', -1);
  v_last timestamptz; v_age numeric; v_off text[] := '{}'; v jsonb; v_pass boolean;
begin
  if v_fn is null then raise exception 'INVALID_INPUT: rule is course or matrix' using errcode = '22023'; end if;
  if p_rule = 'course' then select max(validated_at) into v_last from pipeline.aer_machine_validations where passed;
  else select max(validated_at) into v_last from pipeline.aer_matrix_machine_validations where passed; end if;
  v_age := round((extract(epoch from now() - coalesce(v_last, '-infinity'::timestamptz)) / 86400)::numeric, 2);
  if not (v_after >= 1) then raise exception 'AER validation (%) not renewed: aer.validation_renew_after_days is not set', p_rule; end if;
  if v_last is not null and v_age < v_after then
    return jsonb_build_object('rule', p_rule, 'renewed', false, 'reason', 'not due', 'age_days', v_age, 'renew_after_days', v_after);
  end if;
  if security.pipeline_num_v1(v_conf_key, -1) <> v_conf then v_off := v_off || (v_conf_key || ' is ' || security.pipeline_num_v1(v_conf_key, -1) || ', the rule names ' || v_conf); end if;
  if security.pipeline_num_v1('aer.machine_min_quote_chars', -1) <> 8 then v_off := v_off || ('aer.machine_min_quote_chars is ' || security.pipeline_num_v1('aer.machine_min_quote_chars', -1) || ', the rule names 8'); end if;
  if md5(pg_get_functiondef(v_fn::regprocedure)) <> v_md5 then v_off := v_off || (v_fn || ' is not the definition the rule was given for'); end if;
  if security.pipeline_num_v1(v_mode_key, -1) <> 2 then v_off := v_off || (v_mode_key || ' is ' || security.pipeline_num_v1(v_mode_key, -1) || ', not 2'); end if;
  if p_rule = 'course' and security.pipeline_num_v1('aer.machine_suspended', 0) >= 1 then v_off := v_off || 'aer.machine_suspended is on'::text; end if;
  if cardinality(v_off) > 0 then
    raise exception 'AER validation (%) NOT renewed, the standing rule does not cover it: %. A person decides.', p_rule, array_to_string(v_off, '; ');
  end if;
  execute 'select ' || v_fn into v;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('aer', case p_rule when 'course' then 'machine_validate' else 'matrix_machine_validate' end, v_mode_key,
          (v - 'history_disagreements' - 'history') || jsonb_build_object('authority',
            'Platform Admin standing rule 18 Nov 2026 20:53 AEDT (S1-AER s674): automatic 7-day renewal on unchanged thresholds', 'by', 'rollup target aer-validation-renew-' || p_rule));
  v_pass := coalesce((v->>'passed')::boolean, false) and coalesce((v->>'regressions_on_recheck')::numeric, 1) = 0;
  -- a validation that does not pass is a failed run of its rollup target (shown on Platform health and Data Delivery), never a success; the failing
  -- result is in the error, and the earlier pass stays the latest, so admission falls back to shadow when it lapses and the renewal is tried again next day
  if not v_pass then
    raise exception 'AER validation (%) did not pass: passed %, regressions on recheck %, would-admit re-checked %. Admission falls back to shadow when the last pass lapses; a person decides.',
      p_rule, coalesce(v->>'passed', 'null'), coalesce(v->>'regressions_on_recheck', 'null'), coalesce(v->>'shadow_would_admit', 'null');
  end if;
  return jsonb_build_object('rule', p_rule, 'renewed', true, 'passed', v->>'passed', 'regressions', v->>'regressions_on_recheck',
                            'would_admit_rechecked', v->>'shadow_would_admit', 'age_days_before', v_age);
end $f$;
revoke all on function security.aer_validation_renew_v1(text) from public, anon, authenticated;
comment on function security.aer_validation_renew_v1(text) is 'CF-247 s1402: renews the AER automatic admission validation of rule course (aer-machine-v1) or matrix (aer-matrix-machine-v1) only on the standing rule of 18 Nov 2026 20:53 AEDT (S1-AER s674); not due is a no-op; an uncovered change fails with its reason and writes nothing. Run daily by the rollup scheduler.';

-- G1: two targets of the existing rollup scheduler, live (a renewal is idempotent: not due is a no-op), at the workflow's time 07:17 UTC (18:17 AEDT)
insert into pipeline.rollup_targets (target_code, legacy_job, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, note)
values ('aer-validation-renew-course', null, $c$select security.aer_validation_renew_v1('course')$c$, md5($c$select security.aer_validation_renew_v1('course')$c$),
        '17 7 * * *', 'A', 60, true, 'live', 30000,
        's1402 (30 Nov 2026): daily AER course-read validation renewal, moved from GitHub Actions (aer-validation-renew.yml); measured about 13 s'),
       ('aer-validation-renew-matrix', null, $c$select security.aer_validation_renew_v1('matrix')$c$, md5($c$select security.aer_validation_renew_v1('matrix')$c$),
        '19 7 * * *', 'A', 60, true, 'live', 75000,
        's1402 (30 Nov 2026): daily AER provider-table validation renewal, moved from GitHub Actions (aer-validation-renew.yml); measured about 52 s');
