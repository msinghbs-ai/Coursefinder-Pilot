-- CF-247 PR H "Golden page specimen refresh or retire" (E-2), with re-check now.
-- Approval (RULE 0.1): APPROVED BY NAME, in writing, by the Platform Admin, 10 Dec 2026 15:28 AEDT (COORD-20261210-1530-APPROVED-E2). Design note: admin
--   docs/platform/2026-12-10-devb-pr-h-golden-specimen-recheck.md (#1894); scope option (A) of DEVB-20261210-019 with the approved refresh and retire.
-- Problem: a held golden specimen (pipeline.module_golden_pages) blocks every fee or intake write of its university (security.mdg_write_fence_trg_v1) and
--   is re-read only after canary.cadence_days; nothing replaces its stored copy or retires it; force-release is ruled out. USyd and UQ wait up to a week
--   after their mapping fixes.
-- Three logged routes (pipeline.admin_control_events, area module_canary, with reason and actor); no route sets held false: a hold clears only when the
--   canary re-read passes (security.module_canary_stage_v1).
--   1. security.golden_specimen_recheck_v1(specimen, reason, actor): one canary run for the specimen now, ignoring the cadence.
--   2. security.golden_specimen_refresh_v1(specimen, evidence, reason, actor): a newer stored copy of the same course page (same university, own host,
--      security.d74_same_course_page_v1, captured later, not already enrolled), then re-checked now.
--   3. security.golden_specimen_retire_v1(specimen, reason, actor): only when the latest completed check failed as not_international_view; the row is
--      kept (retired_at, retired_reason, retired_by), no longer holds writes and is not re-read. Re-enrolling the copy clears the retirement (held kept).
-- Replaces: security.mdg_write_fence_trg_v1 (pg_get_functiondef md5 80c8901b4c49808ee433b749b7287580), security.module_canary_start_v1
--   (84b4383e3f059e1e97b8e3147dd4636c), security.module_canary_stage_v1 (1301f5955ac91b7e423546a30e88d7a1), public.svc_module_golden_page_v1
--   (208ba555ca0356007c03834056462e70): exact edits, each found the stated number of times.
-- Retires: nothing.
-- Guards: md5 pre-checks. G1: no job. G2: no new number (the cadence stays the setting canary.cadence_days). G3: no consumer object. Manual locks untouched.
--   No catalogue value. Nothing dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $pre$
declare x record;
begin
  for x in select * from (values
    ('security.mdg_write_fence_trg_v1()', '80c8901b4c49808ee433b749b7287580'),
    ('security.module_canary_start_v1()', '84b4383e3f059e1e97b8e3147dd4636c'),
    ('security.module_canary_stage_v1(uuid,text)', '1301f5955ac91b7e423546a30e88d7a1'),
    ('public.svc_module_golden_page_v1(uuid,text,uuid,integer,jsonb,text)', '208ba555ca0356007c03834056462e70')) v(sig, m)
  loop
    if md5(pg_get_functiondef(x.sig::regprocedure)) <> x.m then raise exception 'PR H pre-check: % is not the expected live body', x.sig; end if;
  end loop;
end $pre$;

alter table pipeline.module_golden_pages add column if not exists retired_at timestamptz;
alter table pipeline.module_golden_pages add column if not exists retired_reason text;
alter table pipeline.module_golden_pages add column if not exists retired_by text;
comment on column pipeline.module_golden_pages.retired_at is 'CF-247 PR H: when the specimen was retired (security.golden_specimen_retire_v1, only after a not_international_view check). A retired specimen is kept, holds no writes and is not re-read; re-enrolling it clears this.';
comment on column pipeline.module_golden_pages.retired_reason is 'CF-247 PR H: the reason given when the specimen was retired.';
comment on column pipeline.module_golden_pages.retired_by is 'CF-247 PR H: who retired the specimen.';

-- the four guarded edits
do $edit$
declare v_def text; x record; n int;
begin
  for x in select * from (values
    ('security.mdg_write_fence_trg_v1()',
     'where c.id=any(array[old.course_id,new.course_id]) and p.module=',
     'where p.retired_at is null and c.id=any(array[old.course_id,new.course_id]) and p.module=', 1),
    ('security.module_canary_start_v1()',
     E'from pipeline.module_golden_pages p\n    where not exists(',
     E'from pipeline.module_golden_pages p\n    where p.retired_at is null and not exists(', 1),
    ('public.svc_module_golden_page_v1(uuid,text,uuid,integer,jsonb,text)',
     'do update set expected=excluded.expected,reason=excluded.reason',
     'do update set expected=excluded.expected,reason=excluded.reason,retired_at=null,retired_reason=null,retired_by=null', 1)) v(sig, o, nw, cnt)
  loop
    v_def := pg_get_functiondef(x.sig::regprocedure);
    n := (length(v_def) - length(replace(v_def, x.o, ''))) / length(x.o);
    if n <> x.cnt then raise exception 'PR H: the edit point of % is found % times, not %', x.sig, n, x.cnt; end if;
    execute replace(v_def, x.o, x.nw);
  end loop;
  -- the stage: a retired specimen ends its run as SPECIMEN_RETIRED (held and flags unchanged), like a revised one
  v_def := pg_get_functiondef('security.module_canary_stage_v1(uuid,text)'::regprocedure);
  if (length(v_def) - length(replace(v_def, '  if g.expected is distinct from c.expected then', ''))) / length('  if g.expected is distinct from c.expected then') <> 1
     or (length(v_def) - length(replace(v_def, $q$'SPECIMEN_REVISED','CONFIGURATION_SUPERSEDED'$q$, ''))) / length($q$'SPECIMEN_REVISED','CONFIGURATION_SUPERSEDED'$q$) <> 3 then
    raise exception 'PR H: the stage edit points are not found as expected';
  end if;
  v_def := replace(v_def, '  if g.expected is distinct from c.expected then',
    E'  if g.retired_at is not null then\n    verdict:=''SPECIMEN_RETIRED'';  -- PR H: a retired specimen is not re-read and changes no hold\n  elsif g.expected is distinct from c.expected then');
  v_def := replace(v_def, $q$'SPECIMEN_REVISED','CONFIGURATION_SUPERSEDED'$q$, $q$'SPECIMEN_REVISED','CONFIGURATION_SUPERSEDED','SPECIMEN_RETIRED'$q$);
  execute v_def;
end $edit$;

-- 1. re-check now
create or replace function security.golden_specimen_recheck_v1(p_specimen uuid, p_reason text, p_actor text default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- PR H: one canary run for the specimen now (the run module_canary_start_v1 opens, without its cadence); the stage decides; a hold clears only on PASS
declare tpl pipeline.workflow_templates; g pipeline.module_golden_pages; run uuid; ev bigint;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select * into g from pipeline.module_golden_pages where id = p_specimen for update;
  if g.id is null then raise exception 'INVALID_INPUT: no such golden specimen' using errcode = '22023'; end if;
  if g.retired_at is not null then return jsonb_build_object('opened', false, 'why', 'retired'); end if;
  if exists (select from pipeline.module_canary_checks c join pipeline.university_runs u on u.id = c.run_id
              where c.specimen = g.id and u.state not in ('done', 'failed', 'refused')) then
    return jsonb_build_object('opened', false, 'why', 'run_in_flight');
  end if;
  select * into tpl from pipeline.workflow_templates where template_key = 'module.canary' and state = 'active' order by version desc limit 1;
  if not found then return jsonb_build_object('opened', false, 'why', 'no_canary_template'); end if;
  insert into pipeline.university_runs(provider_id, trigger, reason, requested_by, build, template_key, template_version, scope_kind, scope_id, stage_seq, next_at, sandbox)
  values (g.provider_id, 'on_demand', 'Golden page reread now: ' || left(p_reason, 200), coalesce(nullif(btrim(p_actor), ''), 'golden-recheck'),  -- fixed: the stored reason's length
          (select value #>> '{}' from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'cycle.intended_reader_build'),
          tpl.template_key, tpl.version, 'university', g.provider_id, 1, now(), true)
  returning id into run;
  insert into pipeline.module_canary_checks(run_id, specimen, expected) values (run, g.id, g.expected);
  insert into pipeline.admin_control_events(area, action, target, detail)
  values ('module_canary', 'golden_recheck_now', g.id::text, jsonb_build_object('run', run, 'provider_id', g.provider_id, 'module', g.module, 'evidence_id', g.evidence_id,
          'held', g.held, 'reason', p_reason, 'actor', p_actor, 'by', 'PR H'))
  returning id into ev;
  return jsonb_build_object('opened', true, 'run', run, 'event', ev, 'held', g.held);
end $function$;
revoke all on function security.golden_specimen_recheck_v1(uuid, text, text) from public, anon, authenticated;
comment on function security.golden_specimen_recheck_v1(uuid, text, text) is
  'CF-247 PR H (Platform Admin approval by name 10 Dec 2026 15:28): one canary re-read of a golden specimen now, ignoring canary.cadence_days, logged with its reason; the canary stage decides and a hold clears only on PASS.';

-- 2. refresh
create or replace function security.golden_specimen_refresh_v1(p_specimen uuid, p_evidence uuid, p_reason text, p_actor text default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- PR H: the specimen's copy replaced by a newer stored copy of the same course page, then re-checked now; expected values and held are not changed
declare g pipeline.module_golden_pages; old pipeline.evidence_artifacts; e pipeline.evidence_artifacts; ev bigint; r jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select * into g from pipeline.module_golden_pages where id = p_specimen for update;
  if g.id is null then raise exception 'INVALID_INPUT: no such golden specimen' using errcode = '22023'; end if;
  if g.retired_at is not null then return jsonb_build_object('refreshed', false, 'why', 'retired'); end if;
  select * into old from pipeline.evidence_artifacts where id = g.evidence_id;
  select * into e from pipeline.evidence_artifacts where id = p_evidence;
  if e.id is null or e.storage_path is null or e.content_hash is null then return jsonb_build_object('refreshed', false, 'why', 'copy_not_stored'); end if;
  if pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) is distinct from g.provider_id then return jsonb_build_object('refreshed', false, 'why', 'other_university'); end if;
  if security.provider_page_host_v1(g.provider_id, e.source_url) is distinct from 'own' then return jsonb_build_object('refreshed', false, 'why', 'not_own_host'); end if;
  if old.id is null or not coalesce(security.d74_same_course_page_v1(g.provider_id, old.source_url, e.source_url), false) then
    return jsonb_build_object('refreshed', false, 'why', 'not_the_same_course_page');
  end if;
  if coalesce(e.captured_at, e.created_at) <= coalesce(old.captured_at, old.created_at) then return jsonb_build_object('refreshed', false, 'why', 'copy_not_newer'); end if;
  if exists (select from pipeline.module_golden_pages p where (p.provider_id, p.module, p.evidence_id, p.fee_year) = (g.provider_id, g.module, e.id, g.fee_year)) then
    return jsonb_build_object('refreshed', false, 'why', 'copy_already_enrolled');
  end if;
  if exists (select from pipeline.module_canary_checks c join pipeline.university_runs u on u.id = c.run_id
              where c.specimen = g.id and u.state not in ('done', 'failed', 'refused')) then
    return jsonb_build_object('refreshed', false, 'why', 'run_in_flight');
  end if;
  update pipeline.module_golden_pages set evidence_id = e.id, evidence_sha256 = e.content_hash where id = g.id;
  insert into pipeline.admin_control_events(area, action, target, detail)
  values ('module_canary', 'golden_refresh', g.id::text, jsonb_build_object('provider_id', g.provider_id, 'module', g.module, 'held', g.held,
          'before', jsonb_build_object('evidence_id', old.id, 'sha256', g.evidence_sha256, 'url', old.source_url, 'captured_at', old.captured_at),
          'after', jsonb_build_object('evidence_id', e.id, 'sha256', e.content_hash, 'url', e.source_url, 'captured_at', e.captured_at),
          'reason', p_reason, 'actor', p_actor, 'by', 'PR H'))
  returning id into ev;
  r := security.golden_specimen_recheck_v1(g.id, 'after refresh: ' || p_reason, p_actor);
  return jsonb_build_object('refreshed', true, 'event', ev, 'recheck', r);
end $function$;
revoke all on function security.golden_specimen_refresh_v1(uuid, uuid, text, text) from public, anon, authenticated;
comment on function security.golden_specimen_refresh_v1(uuid, uuid, text, text) is
  'CF-247 PR H: replaces a golden specimen''s stored copy with a newer stored copy of the same course page (same university, own host, same course page, later capture, not already enrolled), logged, then re-checks it now; expected values and held are unchanged.';

-- 3. retire
create or replace function security.golden_specimen_retire_v1(p_specimen uuid, p_reason text, p_actor text default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- PR H: only a specimen whose latest completed check failed because its copy is not the international view; kept, holds no writes, not re-read
declare g pipeline.module_golden_pages; last pipeline.module_canary_checks; ev bigint;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select * into g from pipeline.module_golden_pages where id = p_specimen for update;
  if g.id is null then raise exception 'INVALID_INPUT: no such golden specimen' using errcode = '22023'; end if;
  if g.retired_at is not null then return jsonb_build_object('retired', false, 'why', 'already_retired', 'at', g.retired_at); end if;
  select * into last from pipeline.module_canary_checks c where c.specimen = g.id and c.checked_at is not null order by c.checked_at desc limit 1;
  if last.run_id is null or last.actual->>'status' is distinct from 'not_international_view' then
    return jsonb_build_object('retired', false, 'why', 'latest_check_not_a_view_failure', 'latest', case when last.run_id is not null then
             jsonb_build_object('outcome', last.outcome, 'status', last.actual->>'status', 'at', last.checked_at) end);
  end if;
  update pipeline.module_golden_pages set retired_at = now(), retired_reason = left(p_reason, 500), retired_by = coalesce(nullif(btrim(p_actor), ''), current_user)  -- fixed: the stored reason's length
   where id = g.id;
  insert into pipeline.admin_control_events(area, action, target, detail)
  values ('module_canary', 'golden_retire', g.id::text, jsonb_build_object('provider_id', g.provider_id, 'module', g.module, 'evidence_id', g.evidence_id, 'held', g.held,
          'last_check', jsonb_build_object('run', last.run_id, 'outcome', last.outcome, 'actual', last.actual, 'at', last.checked_at),
          'reason', p_reason, 'actor', p_actor, 'by', 'PR H'))
  returning id into ev;
  return jsonb_build_object('retired', true, 'event', ev);
end $function$;
revoke all on function security.golden_specimen_retire_v1(uuid, text, text) from public, anon, authenticated;
comment on function security.golden_specimen_retire_v1(uuid, text, text) is
  'CF-247 PR H: retires a golden specimen only when its latest completed check failed as not_international_view; the row is kept, logged, holds no writes and is not re-read; re-enrolling it clears the retirement.';

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.golden_specimen_recheck_v1', 'L4 admit', 'Admission', 'Golden specimen re-read now (logged)', 'active', '{}'::text[], 'PR H', 'E-2'),
  ('function', 'security.golden_specimen_refresh_v1', 'L4 admit', 'Admission', 'Golden specimen copy refreshed, then re-read (logged)', 'active', '{}'::text[], 'PR H', 'E-2'),
  ('function', 'security.golden_specimen_retire_v1', 'L4 admit', 'Admission', 'Golden specimen retired after a not-international-view check (logged)', 'active', '{}'::text[], 'PR H', 'E-2')
on conflict do nothing;

-- read-back
do $rb$
begin
  if position('p.retired_at is null' in pg_get_functiondef('security.mdg_write_fence_trg_v1()'::regprocedure)) = 0
     or position('p.retired_at is null' in pg_get_functiondef('security.module_canary_start_v1()'::regprocedure)) = 0
     or position('SPECIMEN_RETIRED' in pg_get_functiondef('security.module_canary_stage_v1(uuid,text)'::regprocedure)) = 0
     or position('retired_at=null' in pg_get_functiondef('public.svc_module_golden_page_v1(uuid,text,uuid,integer,jsonb,text)'::regprocedure)) = 0
     or position('held:=false' in replace(lower(pg_get_functiondef('security.golden_specimen_recheck_v1(uuid,text,text)'::regprocedure)), ' ', '')) > 0 then
    raise exception 'PR H read-back failed';
  end if;
end $rb$;
