-- CF-247 v7.2 PR-A item A9 (9 Dec 2026, PR-A fees build for COORD; first built by S2-Build on s2-build-pr-a-fees, COORD-20261209-022;
-- PR-A approved by name by the Platform Admin 9 Dec 2026 17:45 AEDT).
-- Fee lists are applied for every university with an active registration. security.brain_fee_schedule_cohort_v1 opened governed fee-list
-- work only for four providers whose ids were written into engine code (Rule 0 items 5 and 7). The cohort is now the configuration itself:
-- every active provider whose own CRICOS code has an active, applying (not capture-only) fee schedule registration for the reporting year,
-- and which has an active course without an active international tuition fee for that year. One gap is opened per (provider, schedule), with
-- the schedule key in its evidence, so a provider that registers two schedules (undergraduate and postgraduate lists) is never held
-- FEE_SCHEDULE_REGISTRATION_AMBIGUOUS by security.brain_fee_schedule_step_v1. A provider with no registration opens nothing: its gap is a
-- registration to add (configuration), not engine work.
-- Guards: the live body is md5-checked first. G1: no new job (the cohort is already called by the dispatcher step). G2: no operational value
-- (the reporting year comes from the existing setting d74.intake_reporting_year_ahead). G3: no consumer object. No spend.
-- No catalogue value: no provider id, name, address or code is written here. Nothing is dropped or deleted.
-- The rest of the chain (checked 9 Dec): the step (security.brain_fee_schedule_step_v1) already reads one registration by the provider's own CRICOS
-- code and the gap's schedule_key, its stored copy by the registration's own address and SHA-256, and calls fee-schedule-etl with retained_only
-- (stored copy route only; the worker's written-in host list is not used on that route). The worker reads the registration through
-- public.svc_fee_schedule_registrations_v2. The fee source a list is applied under was chosen by the provider's CRICOS alone, so a provider with
-- two lists (undergraduate and postgraduate) could not be applied; 20261214011200 (A5) chooses it by the provider and the registration's own address.
-- live md5 before: security.brain_fee_schedule_cohort_v1() prosrc fbb7a3ac5b3e5d22f63536d5eedb00f8 (read 9 Dec 2026 18:30 AEDT).
-- Replaces: security.brain_fee_schedule_cohort_v1() (prosrc md5 fbb7a3ac5b3e5d22f63536d5eedb00f8): the four written-in provider ids give way to
--   the active registrations; one gap per (provider, schedule)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $do$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.brain_fee_schedule_cohort_v1()'::regprocedure) <> 'fbb7a3ac5b3e5d22f63536d5eedb00f8' then
    raise exception 'A9: security.brain_fee_schedule_cohort_v1 is not the expected live body';
  end if;
end
$do$;

create or replace function security.brain_fee_schedule_cohort_v1() returns integer
language plpgsql security definer set search_path to ''
as $function$
-- PR-A A9: the cohort is every active provider with an active, applying fee schedule registration for the reporting year (matched by the
-- provider's own active CRICOS code) and at least one active course without an active international tuition fee for that year.
-- One gap per (provider, schedule); a changed registration or a new stored copy of the schedule opens a new gap (its marker changes).
declare
  item record;
  evidence jsonb;
  flag jsonb;
  gap bigint;
  schedule_scope_key text;
  opened integer:=0;
  reporting_year integer:=extract(year from (now() at time zone 'Australia/Melbourne'))::integer
    +security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)::integer;
begin
  if not pg_try_advisory_xact_lock(hashtext('d74 fee schedule cohort')) then return 0; end if;
  for item in
    select p.id,reg.schedule_key,t.lacking,t.older,
      reg.schedule_key||':'||reg.updated_at::text||':'||coalesce(last_hash.content_hash,'') source_marker
    from pipeline.fee_schedule_registrations reg
    join catalogue.provider_registrations pr on pr.status='active' and lower(pr.registration_scheme)='cricos'
      and upper(btrim(pr.registration_code))=reg.provider_cricos
    join catalogue.providers p on p.id=pr.provider_id and p.lifecycle_status='active'
    cross join lateral (
      select count(*) lacking,
        count(*) filter(where exists(select from catalogue.course_fees older where older.course_id=c.id and older.status='active'
          and older.audience='international' and older.fee_type='provider_current_tuition' and older.fee_year<reporting_year)) older
      from catalogue.courses c
      where c.provider_id=p.id and c.lifecycle_status='active'
        and not exists(select from catalogue.course_fees newer where newer.course_id=c.id and newer.status='active'
          and newer.audience='international' and newer.fee_type='provider_current_tuition' and newer.fee_year>=reporting_year)
    ) t
    left join lateral (
      select e.content_hash from pipeline.evidence_artifacts e where e.source_url=reg.url and e.storage_path is not null
        and (e.entity_id=p.id or e.metadata->>'provider_id'=p.id::text)
      order by e.captured_at desc,e.id limit 1
    ) last_hash on true
    where reg.fee_year=reporting_year and reg.state='active' and not reg.capture_only and t.lacking>0
    order by p.id,reg.schedule_key
  loop
    schedule_scope_key:=item.id::text||'/'||reporting_year||'/'||item.schedule_key||'/'||md5(item.source_marker);
    if exists(select from pipeline.gap_register g where g.opened_by='d74-fee-schedule-cohort'
      and g.source_key=schedule_scope_key) then
      continue;
    end if;
    evidence:=jsonb_build_object('class_key','fee_schedule_source_missing','provider_id',item.id,'schedule_key',item.schedule_key,
      'fee_year',reporting_year,'lacking_fees',item.lacking,'older_fees',item.older,'registration_marker',item.source_marker);
    flag:=security.flag_raise_v1('provider',item.id::text,item.id,'fees','fee_schedule_source_missing',
      'Courses without a '||reporting_year||' international fee: apply the registered schedule '||item.schedule_key||'.',
      'hard','d74-fee-schedule','auto',evidence,schedule_scope_key,null);
    gap:=security.engine_gap_open_v1('unresolved_hold','university',item.id::text,item.id,'fees',
      evidence||jsonb_build_object('flag_id',flag->'id'),'d74-fee-schedule-cohort',schedule_scope_key);
    insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version)
    select gap,(flag->>'id')::bigint,b.class_key,b.version
    from pipeline.brain_playbooks b where b.class_key='fee_schedule_source_missing' and b.active
    on conflict(gap_id) do nothing;
    opened:=opened+1;
  end loop;
  return opened;
end $function$;

revoke all on function security.brain_fee_schedule_cohort_v1() from public,anon,authenticated,service_role;
comment on function security.brain_fee_schedule_cohort_v1() is
  'CF-247 PR-A A9: opens governed fee-list work (gap per provider and schedule) for every active provider with an active, applying fee schedule registration for the reporting year and active courses without that year''s international fee. No provider is written into code.';
