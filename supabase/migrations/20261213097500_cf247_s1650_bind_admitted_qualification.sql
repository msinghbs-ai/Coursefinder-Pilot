-- CF-247 s1650 (S2-Dev-C, 5 Dec 2026; COORD-20261205-180; binding from s1623): a qualification against admitted values binds to its build too.
--   s1645 saves a passing qualify_v2 'admitted' result under qualification.against_admitted; the s1623 binding trigger and view read only
--   against_pilot. So Sydney v8 (qualified 5 Dec by job 5995265d, pinned fields-v1@8a2ea87ea80b, fees 253/264, intakes 259/262) shows "not bound
--   to a build", and the service activation path (s1648) refuses it.
--   (a) security.mapping_qualification_bind_trg_v1: the tested job and version are against_pilot's, or else against_admitted's. Same additive
--       keys (reader_build, settings_sha256, bound_at, version_tested) from the job's recorded build; a job with no build binds nothing.
--   (b) pipeline.mapping_qualification_binding_v1: tested_job and version_tested read the same way (same columns, same order).
--   (c) Qualified or active versions saved since s1645 with an against_admitted job that recorded a build and no binding yet get the same
--       additive keys once, plus bound_via 's1650'. Live on 5 Dec 23:20: one version (Sydney v8). Nothing else in the row changes.
--   Nothing is activated: activation stays a separate step (D56 service path or the Platform Admin).
-- Replaces: security.mapping_qualification_bind_trg_v1 as shipped by s1623 (md5 9694fcaac087264792dcc8ca265a19fd) and
--           pipeline.mapping_qualification_binding_v1 as shipped by s1623, in place (same signature, columns, owner and grants).
-- Retires: the pilot-only binding (an admitted-baseline qualification left unbound).
-- No new table, job or setting. Nothing dropped or deleted. Consumer APIs untouched (G3).

do $pre$
begin
  if md5(pg_get_functiondef('security.mapping_qualification_bind_trg_v1()'::regprocedure)) <> '9694fcaac087264792dcc8ca265a19fd' then
    raise exception 'CF247_S1650_PRECHECK: security.mapping_qualification_bind_trg_v1 is not the s1623 definition';
  end if;
  if pg_get_viewdef('pipeline.mapping_qualification_binding_v1'::regclass) not like '%{against_pilot,job}%' then
    raise exception 'CF247_S1650_PRECHECK: pipeline.mapping_qualification_binding_v1 is not the s1623 definition';
  end if;
  if to_regprocedure('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)') is null then
    raise exception 'CF247_S1650_PRECHECK: s1645 (qualify_v2) is not applied';
  end if;
end
$pre$;

create or replace function security.mapping_qualification_bind_trg_v1()
 returns trigger
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare v_job text; v_base text; j record;
begin
  if new.state <> 'qualified' or new.qualification is null or new.qualification ? 'reader_build' then return new; end if;
  -- s1650: the pilot baseline, or else the admitted baseline (s1645)
  v_base := case when new.qualification ? 'against_pilot' then 'against_pilot' when new.qualification ? 'against_admitted' then 'against_admitted' end;
  v_job := new.qualification #>> array[v_base, 'job'];
  if v_job is null or v_job !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then return new; end if;
  select x.reader_build, x.settings_sha256 into j from pipeline.reader_jobs x where x.id = v_job::uuid;
  if j.reader_build is null or j.reader_build !~ '^[0-9a-f]{12}$' then return new; end if;  -- a job with no recorded build binds nothing
  new.qualification := new.qualification || jsonb_build_object('reader_build', j.reader_build, 'settings_sha256', j.settings_sha256, 'bound_at', now(),
                                                               'version_tested', (new.qualification #>> array[v_base, 'version_tested'])::int);
  return new;
end $function$;
comment on function security.mapping_qualification_bind_trg_v1() is 'CF-247 s1623, s1650: binds a new qualification (pilot or admitted baseline) to the reader build and settings of the job it was tested on (additive keys)';

create or replace view pipeline.mapping_qualification_binding_v1 with (security_invoker = true) as
select v.provider_id, v.version, v.state, v.qualified_at,
       v.qualification ? 'reader_build' bound,
       v.qualification->>'reader_build' reader_build,
       v.qualification->>'settings_sha256' settings_sha256,
       (v.qualification->>'bound_at')::timestamptz bound_at,
       coalesce((v.qualification->>'version_tested')::int, (v.qualification #>> '{against_pilot,version_tested}')::int,
                (v.qualification #>> '{against_admitted,version_tested}')::int) version_tested,
       t.job tested_job, j.reader_build tested_job_build,
       case when v.qualification ? 'reader_build' then 'bound to ' || (v.qualification->>'reader_build') else 'not bound to a build' end binding
  from pipeline.uni_adapter_mapping_versions v
  left join lateral (select case when coalesce(v.qualification #>> '{against_pilot,job}', v.qualification #>> '{against_admitted,job}')
                                      ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                                 then coalesce(v.qualification #>> '{against_pilot,job}', v.qualification #>> '{against_admitted,job}')::uuid end job) t on true
  left join pipeline.reader_jobs j on j.id = t.job
 where v.state in ('qualified', 'active', 'retired');
comment on view pipeline.mapping_qualification_binding_v1 is 'CF-247 s1623, s1650: each qualified, active or retired mapping version and the reader build it is bound to (pilot or admitted baseline); earlier qualifications show "not bound to a build" (tested_job_build is informational, not a binding)';
revoke all on pipeline.mapping_qualification_binding_v1 from public, anon, authenticated;
grant select on pipeline.mapping_qualification_binding_v1 to service_role;

-- (c) admitted-baseline qualifications saved before this release, bound once (additive keys only)
update pipeline.uni_adapter_mapping_versions v
   set qualification = v.qualification || jsonb_build_object('reader_build', j.reader_build, 'settings_sha256', j.settings_sha256, 'bound_at', now(),
                                                             'version_tested', (v.qualification #>> '{against_admitted,version_tested}')::int, 'bound_via', 's1650')
  from pipeline.reader_jobs j
 where v.state in ('qualified', 'active') and not (v.qualification ? 'reader_build') and not (v.qualification ? 'against_pilot')
   and (v.qualification #>> '{against_admitted,job}') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   and j.id = (v.qualification #>> '{against_admitted,job}')::uuid and j.reader_build ~ '^[0-9a-f]{12}$';

do $post$
begin
  if exists (select 1 from pipeline.uni_adapter_mapping_versions v join pipeline.reader_jobs j on j.id::text = v.qualification #>> '{against_admitted,job}'
              where v.state in ('qualified', 'active') and j.reader_build ~ '^[0-9a-f]{12}$' and not (v.qualification ? 'reader_build')) then
    raise exception 'CF247_S1650_POSTCHECK: an admitted-baseline qualification with a built job is still unbound';
  end if;
end
$post$;
