-- Guards: CF-247 D74-ConfirmSubmitsRequalifyReads (COORD-S1 release 255 §3, 493 §1). Run after its migration in one transaction, then rolled back.
--   (A) confirming the build that is confirmed now (again, in this transaction only) returns `requalify` from security.mapping_requalify_reads_v1, not a failure, at least
--   one call, complete true and no `stopped`, and logs build_confirm_requalify_submitted for that confirmation; the intended build is the confirmed one; (B) nothing is captured (no new stored copy) and no scheduled job is switched on;
--   (C) clearing the build (null) submits nothing and logs nothing.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare v_build text; r jsonb; r2 jsonb; n_ev0 bigint; n_cron0 bigint; n_ac0 bigint; v_act text;
begin
  select x.build into v_build from pipeline.reader_build_confirmations x where x.superseded_at is null and x.build is not null order by x.confirmed_at desc limit 1;
  if v_build is null then raise exception 'D74 confirm test: no confirmed build'; end if;
  select count(*) into n_ev0 from pipeline.evidence_artifacts;
  select count(*) into n_cron0 from cron.job where active;
  -- (A)
  r := security.reader_build_confirm_v1(v_build, 'rolled-back proof of D74-ConfirmSubmitsRequalifyReads');
  if not (r ? 'requalify') or r->'requalify' is null or r->'requalify' ? 'stopped' or (r->'requalify'->>'complete')::boolean is not true
     or (r->'requalify'->>'calls')::integer < 1 then raise exception 'D74 confirm test (A): the confirm answered %', r; end if;
  select a.action into v_act from pipeline.admin_control_events a where a.area = 'reader' and a.target = r->>'confirmation' order by a.id desc limit 1;
  if v_act is distinct from 'build_confirm_requalify_submitted' then raise exception 'D74 confirm test (A): logged %', v_act; end if;
  if (select s.value #>> '{}' from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.intended_reader_build') is distinct from v_build then
    raise exception 'D74 confirm test (A): the intended build is not %', v_build; end if;
  -- (B)
  if (select count(*) from pipeline.evidence_artifacts) <> n_ev0 then raise exception 'D74 confirm test (B): a stored copy was added'; end if;
  if (select count(*) from cron.job where active) <> n_cron0 then raise exception 'D74 confirm test (B): the active scheduled jobs changed'; end if;
  -- (C)
  select count(*) into n_ac0 from pipeline.admin_control_events a where a.area = 'reader' and a.action like 'build_confirm_requalify_%';
  r2 := security.reader_build_confirm_v1(null, 'rolled-back proof of D74-ConfirmSubmitsRequalifyReads: clear');
  if r2->'requalify' is not null and r2->'requalify' <> 'null'::jsonb then raise exception 'D74 confirm test (C): clearing submitted %', r2->'requalify'; end if;
  if (select count(*) from pipeline.admin_control_events a where a.area = 'reader' and a.action like 'build_confirm_requalify_%') <> n_ac0 then
    raise exception 'D74 confirm test (C): clearing logged a submission'; end if;
  raise exception 'CF-DBTEST-PASSED D74-ConfirmSubmitsRequalifyReads: build % confirmed again submitted %; nothing captured, no job switched on; clearing submitted nothing', v_build, r->'requalify';
end $t$;
