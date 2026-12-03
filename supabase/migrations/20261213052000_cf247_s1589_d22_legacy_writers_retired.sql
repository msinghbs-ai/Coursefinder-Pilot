-- CF-247 s1589 (S1-Build, 3 Dec 2026). D22 (Platform Admin 22:09 AEDT; SS-Pilot-Coordination log §9): one writer for pilot-owned fields. Every legacy
-- job, lane, rule and adapter admission that writes fees, intakes, calendars, course links, page identity, AER, scholarships or descriptions is retired
-- now, platform-wide, in one audited change, so resuming maintenance pause 2d8fc3ee cannot switch any of them back on.
-- Replaces: pipeline.resume_from_maintenance() (one in-place addition: a snapshot row with restore_blocked is never switched on); the admit_fields of the
--           19 mapped university adapters (D18: fee, intakes and host_pages removed).
-- Retires: the D22 groups A to I (list below): their cron rows stay inactive, their snapshot rows are blocked from restore, their lanes, rules and rollup
--          targets are disabled, and their component register rows are marked retiring with reason D22. The cron.unschedule paste file follows the
--          14-day retention window (hygiene.retire_after_days); nothing is unscheduled, dropped or deleted here.
-- Kept (each checked against its writer): the dispatchers coverage-lane-dispatch a/b/c and admission-rule-runner a/b/c (they run lanes and rules
--   outside D22, such as English policy and exit awards; every D22 lane and rule is disabled in them); fee-plausibility-guard (flags only);
--   provider-identity-check (findings report only); scholarship-flow-guard (integration issues only); scholarship-savings (derived consumer
--   calculations, like provider_fee_ranges); cdesc-queue-refresh (queue snapshot only); every rollup target (all read, report or write pipeline
--   working tables; provider_fee_ranges is derived from current fees).
-- No new cron, job or switch; nothing turned on.

do $pre$
begin
  if md5(pg_get_functiondef('pipeline.resume_from_maintenance()'::regprocedure)) <> '4e07acb59aed8551d283945e5167a611' then
    raise exception 's1589 pre-check: resume_from_maintenance is not the expected definition'; end if;
  if not (select is_paused from pipeline.maintenance_state where id) then raise exception 's1589 pre-check: the maintenance pause is not on'; end if;
end $pre$;

create temporary table d22 (name text primary key, grp text not null, what text not null) on commit drop;
insert into d22 (name, grp, what) values
  ('adapter-overwrite', 'A', 'adapter admission overwrite'),
  ('fee-reader', 'B', 'fee reader'), ('fee-period-settle', 'B', 'fee period settle'), ('fee-wording-rules', 'B', 'fee wording rules'),
  ('l4-rule-fee-year-align', 'B', 'fee year align rule'), ('provider-fee-profiles-apply', 'B', 'provider fee profiles'),
  ('intake-dates-apply', 'C', 'intake dates apply'), ('intake-rule-b-qualify', 'C', 'intake Rule B qualify'), ('provider-calendar-intakes', 'C', 'calendar intakes'),
  ('provider-calendar-defaults', 'C', 'calendar default intakes'), ('calendar-reread', 'C', 'calendar re-read'), ('intake-evidence-probe', 'C', 'intake evidence probe'),
  ('intake-evidence-tick', 'C', 'intake evidence tick'), ('coverage-admit-intakes', 'C', 'coverage intake admission'),
  ('coverage-admit', 'D', 'coverage admission'), ('coverage-bind', 'D', 'page binding'), ('coverage-reidentify', 'D', 'page re-identify'),
  ('coverage-reextract', 'D', 'page re-extract'), ('coverage-read', 'D', 'course page read'), ('coverage-read-2', 'D', 'course page read 2'),
  ('course-relink', 'D', 'course relink'), ('course-link-search', 'D', 'course link search'), ('course-link-search-worker', 'D', 'course link search worker'),
  ('link-refresh', 'D', 'link refresh'), ('layer4-link-accept', 'D', 'Layer 4 link accept'), ('host-pages-apply', 'D', 'host pages apply'),
  ('course-url-fill', 'D', 'course URL fill'),
  ('layer4-auto-admit', 'E', 'Layer 4 auto admit'), ('provider-basis-rule-admit', 'E', 'provider basis rule admit'), ('provider-rule-admit', 'E', 'provider rule admit'),
  ('enrich-plan-run', 'E', 'enrich plan run'), ('enrich-plan-auto', 'E', 'enrich plan auto'), ('field-absence-recovery', 'E', 'field absence recovery'),
  ('source-proof-feed', 'E', 'source proof feed'), ('university-reread-requests', 'E', 'university re-read requests'),
  ('aer-machine-admission', 'F', 'AER machine admission'), ('aer-partial-admit', 'F', 'AER partial admission (writes catalogue AER)'),
  ('aer-det-sweep', 'F', 'AER deterministic sweep'), ('aer-reconcile', 'F', 'AER reconcile'), ('aer-replay', 'F', 'AER replay'),
  ('aer-scheduled-read', 'F', 'AER scheduled read'), ('aer-v2-identity-settle', 'F', 'AER v2 identity settle'), ('aer-v2-shadow', 'F', 'AER v2 shadow'),
  ('entry-matrix-read', 'F', 'entry matrix read'), ('aer-source-discover', 'F', 'AER source discover'), ('aer-source-stored-find', 'F', 'AER stored source find'),
  ('scholarship-ai-backfill', 'G', 'scholarship'), ('scholarship-ai-extract', 'G', 'scholarship'), ('scholarship-audience', 'G', 'scholarship'),
  ('scholarship-auto-publish', 'G', 'scholarship'), ('scholarship-course-attribute', 'G', 'scholarship'), ('scholarship-course-attribute-full', 'G', 'scholarship'),
  ('scholarship-coverage-classify', 'G', 'scholarship'), ('scholarship-coverage-recover', 'G', 'scholarship'), ('scholarship-discover', 'G', 'scholarship'),
  ('scholarship-discover-refill', 'G', 'scholarship'), ('scholarship-discovery-settle', 'G', 'scholarship'), ('scholarship-eligibility', 'G', 'scholarship'),
  ('scholarship-fee-alignment', 'G', 'scholarship'), ('scholarship-listing', 'G', 'scholarship'), ('scholarship-listing-accept', 'G', 'scholarship'),
  ('scholarship-nationality', 'G', 'scholarship'), ('scholarship-publication-review', 'G', 'scholarship'), ('scholarship-read', 'G', 'scholarship'),
  ('scholarship-recheck', 'G', 'scholarship'), ('scholarship-recheck-queue', 'G', 'scholarship'), ('scholarship-reread-cadence', 'G', 'scholarship'),
  ('scholarship-scope-auto', 'G', 'scholarship'), ('scholarship-transient-recover', 'G', 'scholarship'),
  ('course-description-machine', 'H', 'course descriptions'), ('course-description-stale-retire', 'H', 'course descriptions'),
  ('provider-description-read', 'H', 'provider descriptions'), ('provider-description-self-heal', 'H', 'provider descriptions');

-- 1. a snapshot row can be blocked from restore
alter table pipeline.maintenance_job_snapshot add column if not exists restore_blocked text;
comment on column pipeline.maintenance_job_snapshot.restore_blocked is 'CF-247 s1589: why this job must never be switched on by resume_from_maintenance (for example D22). Null: restored as before.';

do $edit$
declare d text := pg_get_functiondef('pipeline.resume_from_maintenance()'::regprocedure);
  o text := $o$    if v_jobid is null then
      v_missing := v_missing || to_jsonb(r.name);$o$;
  n text := $n$    if exists (select 1 from pipeline.maintenance_job_snapshot b where b.id = r.id and b.restore_blocked is not null) then
      v_retired := v_retired || to_jsonb(r.name);  -- s1589: blocked from restore (D22), never switched on
      update pipeline.maintenance_job_snapshot set restore_note = 'blocked: ' || restore_blocked || ': left off' where id = r.id;
    elsif v_jobid is null then
      v_missing := v_missing || to_jsonb(r.name);$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1589: resume fragment does not occur exactly once'; end if;
  execute replace(d, o, n);
end $edit$;

-- 2. the retirement, recorded before and after
insert into pipeline.admin_control_events (area, action, target, detail, actor)
select 'maintenance', 'd22_retire', 'pipeline', jsonb_build_object('change', 's1589', 'decision', 'D22 (Platform Admin 3 Dec 2026 22:09)',
  'before', (select jsonb_agg(jsonb_build_object('name', d.name, 'group', d.grp,
      'cron_active', (select j.active from cron.job j where j.jobname = d.name),
      'lane', (select f.enabled from pipeline.field_execution_registry f where f.lane_code = d.name or f.legacy_job = d.name limit 1),
      'rule', (select a.enabled from pipeline.admission_rules a where a.rule_code = d.name or a.legacy_job = d.name limit 1),
      'rollup', (select r.enabled from pipeline.rollup_targets r where r.target_code = d.name or r.legacy_job = d.name limit 1),
      'register', (select c.status from pipeline.component_register c where c.kind = 'job' and c.name = d.name)) order by d.grp, d.name) from d22 d)),
  security.system_actor_id();

update pipeline.maintenance_job_snapshot m set restore_blocked = 'D22 (3 Dec 2026): legacy writer retired, one writer per pilot field'
 where m.kind = 'job' and m.name in (select name from d22) and m.window_id = (select window_id from pipeline.maintenance_state where id);

do $cron$
declare r record;
begin
  for r in select j.jobid from cron.job j join d22 on d22.name = j.jobname where j.active loop
    perform cron.alter_job(r.jobid, active => false);  -- kept inactive; unscheduled by the paste file after the retention window
  end loop;
end $cron$;

update pipeline.field_execution_registry f set enabled = false, note = left(coalesce(f.note || ' | ', '') || 'D22 retired 3 Dec 2026 (one writer per pilot field)', 1000), updated_at = now()
 where (f.lane_code in (select name from d22) or f.legacy_job in (select name from d22)) and f.enabled;
update pipeline.admission_rules a set enabled = false, note = left(coalesce(a.note || ' | ', '') || 'D22 retired 3 Dec 2026 (one writer per pilot field)', 1000), updated_at = now()
 where (a.rule_code in (select name from d22) or a.legacy_job in (select name from d22)) and a.enabled;
update pipeline.rollup_targets r set enabled = false, note = left(coalesce(r.note || ' | ', '') || 'D22 retired 3 Dec 2026 (one writer per pilot field)', 1000), updated_at = now()
 where (r.target_code in (select name from d22) or r.legacy_job in (select name from d22)) and r.enabled;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaced_by, retire_after, note)
select 'job', d.name, 'Operations', 'Admission', d.what, 'retiring', 'D22: OnDemand container and mapping modules (one writer per pilot field)', current_date + 14,
       'D22 retired 3 Dec 2026 (Platform Admin 22:09)'
  from d22 d
on conflict (kind, name) do update set status = 'retiring', replaced_by = excluded.replaced_by, retire_after = coalesce(pipeline.component_register.retire_after, excluded.retire_after),
       note = left(coalesce(pipeline.component_register.note || '; ', '') || 'D22 retired 3 Dec 2026 (Platform Admin 22:09)', 2000), updated_at = now();

-- 3. D18: the 19 mapped university adapters no longer admit fee, intakes or host pages (other fields unchanged)
insert into pipeline.admin_control_events (area, action, target, detail, actor)
select 'uni_adapters', 'd18_admit_fields', 'pipeline.uni_adapters',
       jsonb_build_object('change', 's1589', 'decision', 'D18 (Platform Admin 3 Dec 21:44) within D22', 'before',
         jsonb_agg(jsonb_build_object('provider_id', u.provider_id, 'admit_fields', u.admit_fields, 'admit', u.admit))), security.system_actor_id()
  from pipeline.uni_adapters u where left(u.provider_id::text, 8) in ('de2201a1','030992c3','e47a940d','6f5cb7f7','982fb12f','9cc8ef21','0a42da16','188103a5','543b87b8',
                                                                   'fbe38fea','2c4f515c','349da14b','1822b40a','68022bdf','9d22a19e','62e61a02','bac82321','0f5373c8','1719c3ba');
update pipeline.uni_adapters u
   set admit_fields = array(select f from unnest(u.admit_fields) f where f not in ('fee', 'intakes', 'host_pages')),
       admit_reason = 'D18 one writer per field, 3 Dec 2026', admit_changed_at = now(), updated_at = now()
 where left(u.provider_id::text, 8) in ('de2201a1','030992c3','e47a940d','6f5cb7f7','982fb12f','9cc8ef21','0a42da16','188103a5','543b87b8',
                                        'fbe38fea','2c4f515c','349da14b','1822b40a','68022bdf','9d22a19e','62e61a02','bac82321','0f5373c8','1719c3ba')
   and u.admit_fields && array['fee', 'intakes', 'host_pages'];

do $post$
declare v_cron int; v_lane int; v_rule int; v_roll int; v_snap int; v_reg int; v_ad int; v_n int;
begin
  select count(*) into v_n from d22;
  select count(*) into v_cron from cron.job j join d22 on d22.name = j.jobname where j.active;
  select count(*) into v_lane from pipeline.field_execution_registry f where (f.lane_code in (select name from d22) or f.legacy_job in (select name from d22)) and f.enabled;
  select count(*) into v_rule from pipeline.admission_rules a where (a.rule_code in (select name from d22) or a.legacy_job in (select name from d22)) and a.enabled;
  select count(*) into v_roll from pipeline.rollup_targets r where (r.target_code in (select name from d22) or r.legacy_job in (select name from d22)) and r.enabled;
  select count(*) into v_snap from pipeline.maintenance_job_snapshot m where m.kind = 'job' and m.window_id = (select window_id from pipeline.maintenance_state where id)
     and m.name in (select name from d22) and m.switched_off and m.restore_blocked is null;
  select count(*) into v_reg from d22 where not exists (select 1 from pipeline.component_register c where c.kind = 'job' and c.name = d22.name and c.status = 'retiring');
  select count(*) into v_ad from pipeline.uni_adapters u where left(u.provider_id::text, 8) in ('de2201a1','030992c3','e47a940d','6f5cb7f7','982fb12f','9cc8ef21','0a42da16','188103a5',
     '543b87b8','fbe38fea','2c4f515c','349da14b','1822b40a','68022bdf','9d22a19e','62e61a02','bac82321','0f5373c8','1719c3ba') and u.admit_fields && array['fee', 'intakes', 'host_pages'];
  if v_cron + v_lane + v_rule + v_roll + v_snap + v_reg + v_ad > 0 then
    raise exception 's1589 post-check: cron % lanes % rules % rollups % restorable % unregistered % adapters %', v_cron, v_lane, v_rule, v_roll, v_snap, v_reg, v_ad;
  end if;
  if position('s1589: blocked from restore' in pg_get_functiondef('pipeline.resume_from_maintenance()'::regprocedure)) = 0 then raise exception 's1589 post-check: resume guard missing'; end if;
  raise notice 's1589 post-check: % items retired; restore set now excludes them; 19 adapters clean', v_n;
end $post$;
