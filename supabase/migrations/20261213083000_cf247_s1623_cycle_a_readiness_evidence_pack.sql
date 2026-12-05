-- CF-247 s1623 (S2-Dev-C, 5 Dec 2026 overnight, Chat C; COORD-20261204-121, PR-F): Cycle A readiness and evidence pack.
--   (1) Intended reader build, confirmed and pinned. Setting pipeline cycle.intended_reader_build holds it; only security.reader_build_confirm_v1 sets it
--       (Platform Admin, with a reason, for a build the container has run: at least one finished reader job carries it). Each confirmation is a row of
--       pipeline.reader_build_confirmations. security.reader_build_intended_v1 returns the pinned build only while the setting equals the latest
--       confirmation; it never infers a build from the latest job (d1e088d9900c, or any build produced tonight, is a candidate until confirmed).
--   (2) Qualification binding. A qualification written from now on for a tested job that recorded its build gains the additive keys reader_build,
--       settings_sha256, bound_at and version_tested (trigger mapping_qualification_bind on insert; the qualify and save functions are unchanged).
--       Existing qualifications are not rewritten: pipeline.mapping_qualification_binding_v1 reports them as "not bound to a build".
--   (3) C23 evidence, read only, one view per criterion: complete job receipts (mdg_cycle_c23_receipts_v1, the s1618 receipt rule), a source outcome
--       per cohort key (mdg_cycle_c23_sources_v1), an acknowledged refresh revision per admitted course (mdg_cycle_c23_refresh_v1) and read-back on
--       Website v3 and Zoho v3 (security.mdg_cycle_c23_readback_v1 over mdg_cycle_admitted_rows_v1). security.mdg_cycle_c23_evidence_v1 sums them.
--       The cycle guard (build pin, mapping versions and binding) is separate: security.mdg_cycle_guard_evidence_v1.
--   (4) Cycle A evidence pack: pipeline.mdg_cycle_proposals holds the proposed mappings (Curtin v2, Sydney v5, ANU v3, Adelaide v4, Murdoch v1; UTS v5
--       recorded as excluded until requalified on the intended build and activated by the Platform Admin). security.mdg_cycle_a_evidence_pack_v1
--       returns readiness, blockers, guard and C23 evidence, and keeps a copy in pipeline.mdg_evidence_packs when asked. Bounded regression is a
--       recommendation in the pack, not a C23 criterion.
--   Nothing here starts, admits or steps a cycle, and no function of PR-A (s1618) or PR-B (s1619) is changed.
-- Replaces: nothing.
-- Retires: nothing.
-- No cron or job. Nothing dropped or deleted. Consumer APIs read only (fee_readback_v2 and intake_readback_v1 call them), never changed.

do $pre$
begin
  -- the functions this change reads from are unchanged since the baselines of 4 Dec 23:46 AEDT
  -- (the qualification shape the binding reads: against_pilot.job and against_pilot.version_tested; save_v1 inserts the qualified version)
  if md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v1(uuid,integer,uuid,text)'::regprocedure)) <> '39c453a5020452180c86e0210f8445b2' then
    raise exception 's1623 pre-check: security.uni_adapter_mapping_qualify_v1'; end if;
  if md5(pg_get_functiondef('security.uni_adapter_mapping_save_v1(uuid,jsonb,text,jsonb,text,text)'::regprocedure)) <> '373bdbf63d8b3fbcb74141c3600f7d0d' then
    raise exception 's1623 pre-check: security.uni_adapter_mapping_save_v1'; end if;
  if to_regprocedure('security.fee_readback_v2(uuid)') is null or to_regprocedure('security.intake_readback_v1(uuid)') is null then
    raise exception 's1623 pre-check: read-back functions'; end if;
  -- s1618 (PR-A, merged): the receipt view and the item receipt column the C23 evidence reads
  if to_regclass('pipeline.reader_job_receipts_v1') is null then raise exception 's1623 pre-check: s1618 (reader_job_receipts_v1) is not applied'; end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'pipeline' and table_name = 'reader_job_items' and column_name = 'receipt') then
    raise exception 's1623 pre-check: s1618 (reader_job_items.receipt) is not applied'; end if;
end $pre$;

-- (1) the intended reader build
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'cycle.intended_reader_build', 'Delta controller: intended reader build',
        'The container build a controller cycle must read with (12 hex characters). Set only by security.reader_build_confirm_v1 (Platform Admin, with a reason); empty means none is confirmed. A change made here without that confirmation is reported and not used.',
        'text', to_jsonb(''::text), null, null, 'build', 3494, 'Delta controller cycles',
        'security.reader_build_intended_v1, security.mdg_cycle_guard_evidence_v1, security.mdg_cycle_a_evidence_pack_v1 (s1623); written by security.reader_build_confirm_v1',
        'CF-247 s1623 (COORD-20261204-121 (1)): the build is confirmed, never inferred from the latest job')
on conflict (toolset_key, key) do nothing;
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'cycle.evidence_readback_max', 'Delta controller: evidence read-backs per cycle',
        'Most admitted values the C23 evidence reads back through Website v3 and Zoho v3 for one cycle (each read-back asks both consumer APIs for the course). Values beyond it are counted as not read back.',
        'number', to_jsonb(2000), 0, 20000, 'values', 3495, 'Delta controller cycles', 'security.mdg_cycle_c23_readback_v1 (s1623)',
        'CF-247 s1623 (COORD-20261204-121 (3)): read-back on both consumers for every admitted value')
on conflict (toolset_key, key) do nothing;
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'cycle.evidence_detail_max', 'Delta controller: evidence rows listed per criterion',
        'How many failing jobs, keys, courses or values the cycle evidence lists under each criterion (all are counted).',
        'number', to_jsonb(25), 0, 500, 'rows', 3496, 'Delta controller cycles', 'security.mdg_cycle_c23_evidence_v1, security.mdg_cycle_a_evidence_pack_v1 (s1623)',
        'CF-247 s1623 (COORD-20261204-121 (3), (4))')
on conflict (toolset_key, key) do nothing;

create table if not exists pipeline.reader_build_confirmations (
  id bigint generated always as identity primary key,
  build text check (build is null or build ~ '^[0-9a-f]{12}$'),
  reason text not null,
  evidence jsonb not null default '{}'::jsonb,
  confirmed_by text not null,
  confirmed_at timestamptz not null default now(),
  superseded_at timestamptz
);
comment on table pipeline.reader_build_confirmations is 'CF-247 s1623: each confirmation of the intended reader build for controller cycles (build null = pin cleared), who confirmed it, why, and the finished jobs that show the container ran it. Written only by security.reader_build_confirm_v1; the latest row not superseded is the pin.';
alter table pipeline.reader_build_confirmations enable row level security;
revoke all on pipeline.reader_build_confirmations from public, anon, authenticated;
grant select on pipeline.reader_build_confirmations to service_role;

create or replace function security.reader_build_confirm_v1(p_build text, p_reason text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare v_ev jsonb; v_id bigint; v_by text;
begin
  if current_user <> 'postgres' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin required: the intended build is a person''s decision' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  if p_build is not null and p_build !~ '^[0-9a-f]{12}$' then raise exception 'INVALID_INPUT: a build is 12 hex characters' using errcode = '22023'; end if;
  if p_build is not null then
    select jsonb_build_object('finished_jobs', count(*), 'routes', coalesce(jsonb_agg(distinct j.route), '[]'::jsonb),
                              'first_seen', min(j.created_at), 'last_seen', max(j.created_at),
                              'settings_sha256', coalesce(jsonb_agg(distinct j.settings_sha256) filter (where j.settings_sha256 is not null), '[]'::jsonb))
      into v_ev from pipeline.reader_jobs j where j.reader_build = p_build and j.state = 'done';
    if (v_ev->>'finished_jobs')::int = 0 then
      raise exception 'INVALID_INPUT: no finished reader job ran build %; run a canary on it first', p_build using errcode = '22023';
    end if;
  else
    v_ev := jsonb_build_object('cleared', true);
  end if;
  v_by := coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user);
  update pipeline.reader_build_confirmations set superseded_at = now() where superseded_at is null;
  insert into pipeline.reader_build_confirmations (build, reason, evidence, confirmed_by) values (p_build, btrim(p_reason), v_ev, v_by) returning id into v_id;
  update pipeline.platform_toolset_settings
     set value = to_jsonb(coalesce(p_build, '')), reason = left('s1623 confirmation ' || v_id || ': ' || btrim(p_reason), 500), updated_at = now(), updated_by = auth.uid()
   where toolset_key = 'pipeline' and key = 'cycle.intended_reader_build';
  return jsonb_build_object('confirmation', v_id, 'build', p_build, 'evidence', v_ev, 'confirmed_by', v_by);
end $function$;
comment on function security.reader_build_confirm_v1(text, text) is 'CF-247 s1623: the Platform Admin confirms (or clears, with null) the intended reader build for controller cycles; refuses a build no finished job ran';

create or replace function security.reader_build_intended_v1()
 returns jsonb
 language sql
 stable
 security definer
 set search_path to ''
as $function$
  with s as (select coalesce(x.value #>> '{}', '') v from pipeline.platform_toolset_settings x where x.toolset_key = 'pipeline' and x.key = 'cycle.intended_reader_build'),
       c as (select * from pipeline.reader_build_confirmations x where x.superseded_at is null order by x.id desc limit 1)
  select case
    when (select build from c) is not null and (select build from c) = (select v from s)
      then jsonb_build_object('build', (select build from c), 'state', 'confirmed', 'confirmation', (select id from c), 'confirmed_by', (select confirmed_by from c),
                              'confirmed_at', (select confirmed_at from c), 'reason', (select reason from c))
    when coalesce((select v from s), '') = '' and (select build from c) is null
      then jsonb_build_object('build', null, 'state', 'none_confirmed')
    else jsonb_build_object('build', null, 'state', 'setting_differs_from_confirmation', 'setting', (select v from s), 'confirmed', (select build from c))
  end
$function$;
comment on function security.reader_build_intended_v1() is 'CF-247 s1623: the confirmed intended reader build, or null with the reason; never inferred from reader jobs';

-- (2) qualification binding: additive keys on new qualifications only
create or replace function security.mapping_qualification_bind_trg_v1()
 returns trigger
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare v_job text; j record;
begin
  if new.state <> 'qualified' or new.qualification is null or new.qualification ? 'reader_build' then return new; end if;
  v_job := new.qualification #>> '{against_pilot,job}';
  if v_job is null or v_job !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then return new; end if;
  select x.reader_build, x.settings_sha256 into j from pipeline.reader_jobs x where x.id = v_job::uuid;
  if j.reader_build is null or j.reader_build !~ '^[0-9a-f]{12}$' then return new; end if;  -- a job with no recorded build binds nothing
  new.qualification := new.qualification || jsonb_build_object('reader_build', j.reader_build, 'settings_sha256', j.settings_sha256, 'bound_at', now(),
                                                               'version_tested', (new.qualification #>> '{against_pilot,version_tested}')::int);
  return new;
end $function$;
comment on function security.mapping_qualification_bind_trg_v1() is 'CF-247 s1623: binds a new qualification to the reader build and settings of the job it was tested on (additive keys)';
create or replace trigger mapping_qualification_bind before insert on pipeline.uni_adapter_mapping_versions
  for each row execute function security.mapping_qualification_bind_trg_v1();

create view pipeline.mapping_qualification_binding_v1 with (security_invoker = true) as
select v.provider_id, v.version, v.state, v.qualified_at,
       v.qualification ? 'reader_build' bound,
       v.qualification->>'reader_build' reader_build,
       v.qualification->>'settings_sha256' settings_sha256,
       (v.qualification->>'bound_at')::timestamptz bound_at,
       coalesce((v.qualification->>'version_tested')::int, (v.qualification #>> '{against_pilot,version_tested}')::int) version_tested,
       t.job tested_job, j.reader_build tested_job_build,
       case when v.qualification ? 'reader_build' then 'bound to ' || (v.qualification->>'reader_build') else 'not bound to a build' end binding
  from pipeline.uni_adapter_mapping_versions v
  left join lateral (select case when (v.qualification #>> '{against_pilot,job}') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                                 then (v.qualification #>> '{against_pilot,job}')::uuid end job) t on true
  left join pipeline.reader_jobs j on j.id = t.job
 where v.state in ('qualified', 'active', 'retired');
comment on view pipeline.mapping_qualification_binding_v1 is 'CF-247 s1623: each qualified, active or retired mapping version and the reader build it is bound to; earlier qualifications show "not bound to a build" (tested_job_build is informational, not a binding)';

-- (3) C23 evidence views
create view pipeline.mdg_cycle_c23_receipts_v1 with (security_invoker = true) as
with cj as (select cy.id cycle_id, case when (x #>> '{}') ~ '^[0-9a-f-]{36}$' then (x #>> '{}')::uuid end job_id
              from pipeline.mdg_cycles cy cross join jsonb_array_elements(cy.jobs) x)
select cj.cycle_id, cj.job_id, r.route, r.state, j.reader_build, r.items_total,
       coalesce(r.results_ok, 0) results_ok, coalesce(r.results_failed, 0) results_failed, coalesce(r.recorded_missing, 0) recorded_missing,
       coalesce(r.unaccounted, 0) unaccounted, coalesce(r.results_unfenced, 0) results_unfenced, r.claim_refused,
       coalesce(r.complete, false) complete
  from cj left join pipeline.reader_job_receipts_v1 r on r.job_id = cj.job_id left join pipeline.reader_jobs j on j.id = cj.job_id;
comment on view pipeline.mdg_cycle_c23_receipts_v1 is 'CF-247 s1623 (C23 a): each cycle job''s receipt, read from pipeline.reader_job_receipts_v1 (s1618: results ok and failed, recorded missing, unaccounted, unfenced results, claim refusals); complete as s1618 and the s1619 controller judge it; a job id with no job row is incomplete';

create view pipeline.mdg_cycle_c23_sources_v1 with (security_invoker = true) as
select cy.id cycle_id, b.key burst_domain, c.entity_type, c.entity_id, c.domain, c.scope_key,
       o.outcome, o.routed, o.reason, o.evidence_id, o.recorded_at, o.id is not null has_outcome
  from pipeline.mdg_cycles cy
  cross join jsonb_each(cy.bursts) b
  join pipeline.mdg_burst_cohort c on c.burst_id = case when (b.value->>'burst_id') ~ '^[0-9a-f-]{36}$' then (b.value->>'burst_id')::uuid end
  left join lateral (select s.id, s.outcome, s.routed, s.reason, s.evidence_id, s.recorded_at from pipeline.source_check_outcomes s
                      where s.entity_type = c.entity_type and s.entity_id = c.entity_id and s.domain = c.domain and s.scope_key is not distinct from c.scope_key
                        and s.recorded_at >= cy.started_at
                      order by s.recorded_at desc, s.id desc limit 1) o on true;
comment on view pipeline.mdg_cycle_c23_sources_v1 is 'CF-247 s1623 (C23 b): each cohort key of a cycle''s bursts and the source outcome recorded for it since the cycle started';

create view pipeline.mdg_cycle_admitted_rows_v1 with (security_invoker = true) as
with ev as (select distinct cy.id cycle_id, cy.started_at, i.evidence_id
              from pipeline.mdg_cycles cy cross join jsonb_array_elements(cy.jobs) x
              join pipeline.reader_job_items i on i.job_id = case when (x #>> '{}') ~ '^[0-9a-f-]{36}$' then (x #>> '{}')::uuid end
             where i.status = 'ok' and i.receipt = 'result')
select distinct ev.cycle_id, 'fees'::text domain, f.id row_id, f.course_id
  from ev join catalogue.course_fees f on f.evidence_id = ev.evidence_id and f.status = 'active' and f.last_verified_at >= ev.started_at
union
select distinct ev.cycle_id, 'intakes'::text, ci.id, ci.course_id
  from ev join catalogue.course_intakes ci on ci.evidence_id = ev.evidence_id and ci.status = 'active';
comment on view pipeline.mdg_cycle_admitted_rows_v1 is 'CF-247 s1623 (C23 c, d): live fee rows written since the cycle started and live intake rows, each backed by a page the cycle''s jobs read (an unchanged fee is not rewritten, so it is not listed)';

create view pipeline.mdg_cycle_c23_refresh_v1 with (security_invoker = true) as
with cr as (
  select a.cycle_id, a.domain, a.course_id from pipeline.mdg_cycle_admitted_rows_v1 a where a.domain = 'fees'
  union
  select cy.id, c.domain, c.entity_id
    from pipeline.mdg_cycles cy cross join jsonb_each(cy.bursts) b
    join pipeline.mdg_burst_cohort c on c.burst_id = case when (b.value->>'burst_id') ~ '^[0-9a-f-]{36}$' then (b.value->>'burst_id')::uuid end
   where exists (select 1 from pipeline.refresh_revisions r where r.course_id = c.entity_id and r.projection_contract = 'courses'
                    and r.scope_key = c.domain and r.requested_at >= cy.started_at))
select cr.cycle_id, cr.domain, cr.course_id, r.input_revision, r.state, r.requested_at, r.acknowledged_at,
       r.acknowledged_at is not null acknowledged
  from cr join pipeline.mdg_cycles cy on cy.id = cr.cycle_id
  left join lateral (select x.input_revision, x.state, x.requested_at, x.acknowledged_at from pipeline.refresh_revisions x
                      where x.course_id = cr.course_id and x.projection_contract = 'courses' and x.scope_key = cr.domain and x.requested_at >= cy.started_at
                      order by x.input_revision desc limit 1) r on true;
comment on view pipeline.mdg_cycle_c23_refresh_v1 is 'CF-247 s1623 (C23 c): each course a cycle admitted to (a fee written, or a revision requested for a cohort course) and its latest refresh revision since the cycle started; acknowledged when the publisher acknowledged it';

do $grants$
declare v text;
begin
  foreach v in array array['pipeline.mapping_qualification_binding_v1', 'pipeline.mdg_cycle_c23_receipts_v1', 'pipeline.mdg_cycle_c23_sources_v1',
                           'pipeline.mdg_cycle_admitted_rows_v1', 'pipeline.mdg_cycle_c23_refresh_v1'] loop
    execute format('revoke all on %s from public, anon, authenticated', v);
    execute format('grant select on %s to service_role', v);
  end loop;
end $grants$;

create or replace function security.mdg_cycle_c23_readback_v1(p_cycle uuid)
 returns table(domain text, row_id uuid, course_id uuid, read_back text, reason text)
 language plpgsql
 volatile
 security definer
 set search_path to ''
as $function$
declare v_max int := greatest(security.pipeline_num_v1('cycle.evidence_readback_max', 2000)::int, 0); r record; b jsonb; n int := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  for r in select a.domain, a.row_id, a.course_id from pipeline.mdg_cycle_admitted_rows_v1 a where a.cycle_id = p_cycle order by a.domain, a.course_id, a.row_id loop
    n := n + 1;
    if n > v_max then
      domain := r.domain; row_id := r.row_id; course_id := r.course_id; read_back := 'not_read'; reason := 'over cycle.evidence_readback_max'; return next; continue;
    end if;
    b := case r.domain when 'fees' then security.fee_readback_v2(r.row_id) else security.intake_readback_v1(r.row_id) end;
    domain := r.domain; row_id := r.row_id; course_id := r.course_id; read_back := coalesce(b->>'class', '?'); reason := b->>'reason';
    return next;
  end loop;
end $function$;
comment on function security.mdg_cycle_c23_readback_v1(uuid) is 'CF-247 s1623 (C23 d): every admitted value of a cycle read back through Website v3 (IN) and Zoho v3; showing means both consumers serve it';

create or replace function security.mdg_cycle_c23_evidence_v1(p_cycle uuid)
 returns jsonb
 language plpgsql
 volatile
 security definer
 set search_path to ''
as $function$
declare cy pipeline.mdg_cycles%rowtype; v_n int := greatest(security.pipeline_num_v1('cycle.evidence_detail_max', 25)::int, 0);
        a jsonb; b jsonb; c jsonb; d jsonb; v_rb jsonb; v_all boolean;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  select * into cy from pipeline.mdg_cycles x where x.id = p_cycle;
  if cy.id is null then raise exception 'INVALID_INPUT: no cycle' using errcode = '22023'; end if;
  -- (a) complete job receipts
  select jsonb_build_object('jobs', count(*), 'complete', count(*) filter (where r.complete),
           'items', coalesce(sum(r.items_total), 0), 'results_ok', coalesce(sum(r.results_ok), 0), 'results_failed', coalesce(sum(r.results_failed), 0),
           'recorded_missing', coalesce(sum(r.recorded_missing), 0), 'unaccounted', coalesce(sum(r.unaccounted), 0), 'results_unfenced', coalesce(sum(r.results_unfenced), 0),
           'pass', count(*) > 0 and bool_and(r.complete),
           'incomplete', coalesce((select jsonb_agg(jsonb_build_object('job', y.job_id, 'state', y.state, 'items', y.items_total, 'unaccounted', y.unaccounted))
                                     from (select * from pipeline.mdg_cycle_c23_receipts_v1 y where y.cycle_id = p_cycle and not y.complete limit v_n) y), '[]'::jsonb))
    into a from pipeline.mdg_cycle_c23_receipts_v1 r where r.cycle_id = p_cycle;
  -- (b) a source outcome per key
  select jsonb_build_object('keys', count(*), 'with_outcome', count(*) filter (where s.has_outcome),
           'by_routed', coalesce((select jsonb_object_agg(z.k, z.n) from (select coalesce(y.domain || ':' || y.routed, y.domain || ':none') k, count(*) n
                                    from pipeline.mdg_cycle_c23_sources_v1 y where y.cycle_id = p_cycle group by 1) z), '{}'::jsonb),
           'pass', count(*) > 0 and bool_and(s.has_outcome),
           'missing', coalesce((select jsonb_agg(jsonb_build_object('entity', y.entity_id, 'domain', y.domain, 'scope_key', y.scope_key))
                                  from (select * from pipeline.mdg_cycle_c23_sources_v1 y where y.cycle_id = p_cycle and not y.has_outcome limit v_n) y), '[]'::jsonb))
    into b from pipeline.mdg_cycle_c23_sources_v1 s where s.cycle_id = p_cycle;
  -- (c) an acknowledged refresh revision per admitted course
  select jsonb_build_object('courses', count(*), 'acknowledged', count(*) filter (where f.acknowledged),
           'pass', case when count(*) = 0 then null else bool_and(f.acknowledged) end,
           'note', case when count(*) = 0 then 'nothing admitted: no revision to prove' end,
           'not_acknowledged', coalesce((select jsonb_agg(jsonb_build_object('course', y.course_id, 'domain', y.domain, 'state', coalesce(y.state, 'no revision')))
                                           from (select * from pipeline.mdg_cycle_c23_refresh_v1 y where y.cycle_id = p_cycle and not y.acknowledged limit v_n) y), '[]'::jsonb))
    into c from pipeline.mdg_cycle_c23_refresh_v1 f where f.cycle_id = p_cycle;
  -- (d) read-back on Website v3 and Zoho v3
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_rb from security.mdg_cycle_c23_readback_v1(p_cycle) x;
  select jsonb_build_object('values', count(*), 'showing', count(*) filter (where e->>'read_back' = 'showing'),
           'by_class', coalesce((select jsonb_object_agg(z.k, z.n) from (select (y->>'domain') || ':' || (y->>'read_back') || coalesce(':' || (y->>'reason'), '') k, count(*) n
                                    from jsonb_array_elements(v_rb) y group by 1) z), '{}'::jsonb),
           'pass', case when count(*) = 0 then null else bool_and(e->>'read_back' = 'showing') end,
           'note', case when count(*) = 0 then 'nothing admitted: no value to read back' end,
           'not_showing', coalesce((select jsonb_agg(y) from (select y from jsonb_array_elements(v_rb) y where y->>'read_back' <> 'showing' limit v_n) q), '[]'::jsonb))
    into d from jsonb_array_elements(v_rb) e;
  v_all := coalesce((a->>'pass')::boolean, false) and coalesce((b->>'pass')::boolean, false)
           and coalesce((c->>'pass')::boolean, false) and coalesce((d->>'pass')::boolean, false) and cy.state in ('admitted', 'ended');
  -- the controller's own verdict (s1619 writes report.c23 at admission, from counts) beside this per-row evidence
  return jsonb_build_object('cycle', p_cycle, 'state', cy.state, 'started_at', cy.started_at, 'admitted_at', cy.admitted_at, 'ended_at', cy.ended_at,
    'c23', jsonb_build_object('receipts', a, 'sources', b, 'refresh', c, 'readback', d),
    'all_pass', v_all,
    'controller', jsonb_build_object('c23', cy.report->'c23', 'stop', cy.report->>'stop'),
    'agrees_with_controller', case when jsonb_typeof(cy.report->'c23') = 'object' then (cy.report->'c23'->>'passed')::boolean is not distinct from v_all end);
end $function$;
comment on function security.mdg_cycle_c23_evidence_v1(uuid) is 'CF-247 s1623: the four C23 criteria for one cycle (complete receipts, a source outcome per key, an acknowledged revision per admitted course, read-back on both consumers), each with its count, pass and failing rows';

-- (4) proposals, the cycle guard and the evidence pack
create table if not exists pipeline.mdg_cycle_proposals (
  label text not null,
  provider_id uuid not null,
  version integer not null,
  included boolean not null default true,
  note text,
  proposed_by text not null,
  reason text not null,
  created_at timestamptz not null default now(),
  primary key (label, provider_id)
);
comment on table pipeline.mdg_cycle_proposals is 'CF-247 s1623: the mapping versions proposed for a named controller cycle (for example cycle-a); included false records a mapping held out and why. Read by security.mdg_cycle_a_evidence_pack_v1 and mdg_cycle_guard_evidence_v1.';
alter table pipeline.mdg_cycle_proposals enable row level security;
revoke all on pipeline.mdg_cycle_proposals from public, anon, authenticated;
grant select on pipeline.mdg_cycle_proposals to service_role;

insert into pipeline.mdg_cycle_proposals (label, provider_id, version, included, note, proposed_by, reason)
select 'cycle-a', x.p, x.v, x.inc, x.note, 'COORD', 'COORD-20261204-121 (4): Cycle A proposed mappings'
  from (values ('982fb12f-41ed-4358-9d1b-d7422b3089dd'::uuid, 2, true, 'Curtin University'),
               ('68022bdf-43e8-44b3-ac14-e9eed9f71e83'::uuid, 5, true, 'The University of Sydney'),
               ('e47a940d-186f-4a17-bb22-2b794b73248c'::uuid, 3, true, 'Australian National University'),
               ('de2201a1-69ee-40ff-b6aa-0e54e535e6c0'::uuid, 4, true, 'Adelaide University'),
               ('fbe38fea-5f2c-4946-9097-1de27ea0940f'::uuid, 1, true, 'Murdoch University'),
               ('9d22a19e-c3f7-4012-b738-17bc0b481e7f'::uuid, 5, false,
                'University of Technology Sydney: excluded unless requalified on the intended build and activated by the Platform Admin')) x(p, v, inc, note)
 where exists (select 1 from pipeline.uni_adapter_mapping_versions m where m.provider_id = x.p and m.version = x.v)
on conflict (label, provider_id) do nothing;

do $post$
begin
  if (select count(*) from pipeline.mdg_cycle_proposals where label = 'cycle-a') <> 6 then
    raise exception 's1623 post-check: cycle-a needs its six proposal rows (a mapping version is missing)'; end if;
end $post$;

create or replace function security.mdg_mapping_readiness_v1(p_label text)
 returns jsonb
 language sql
 stable
 security definer
 set search_path to ''
as $function$
  with ib as (select security.reader_build_intended_v1() i),
  p as (
    select pr.*, coalesce(cp.display_name, cp.canonical_name) nm, v.state mstate, v.qualification ? 'reader_build' bound, v.qualification->>'reader_build' qb,
           v.qualification->>'settings_sha256' qs, v.qualification->>'bound_at' qat,
           (select m.active_version from pipeline.mapping_module_state m where m.provider_id = pr.provider_id and m.module = 'fees') fv,
           (select m.active_version from pipeline.mapping_module_state m where m.provider_id = pr.provider_id and m.module = 'intakes') iv,
           b.tested_job, b.tested_job_build, v.provider_id is not null found
      from pipeline.mdg_cycle_proposals pr
      left join catalogue.providers cp on cp.id = pr.provider_id
      left join pipeline.uni_adapter_mapping_versions v on v.provider_id = pr.provider_id and v.version = pr.version
      left join pipeline.mapping_qualification_binding_v1 b on b.provider_id = pr.provider_id and b.version = pr.version
     where pr.label = p_label),
  q as (
    select p.*, (select i->>'build' from ib) ibuild,
           array_remove(array[
             case when not p.found then 'mapping version not found' end,
             case when p.found and (p.fv is distinct from p.version or p.iv is distinct from p.version)
                  then 'modules not active at v' || p.version || ' (fees ' || coalesce(p.fv::text, 'none') || ', intakes ' || coalesce(p.iv::text, 'none') || ')' end,
             case when p.found and not coalesce(p.bound, false) then 'not bound to a build' end,
             case when coalesce(p.bound, false) and (select i->>'build' from ib) is not null and p.qb <> (select i->>'build' from ib)
                  then 'bound to ' || p.qb || ', not the intended build ' || (select i->>'build' from ib) end,
             case when (select i->>'build' from ib) is null then 'no intended build confirmed' end], null) blockers
      from p)
  select jsonb_build_object('label', p_label, 'intended_build', (select i from ib),
    'mappings', coalesce((select jsonb_agg(jsonb_build_object('provider', q.provider_id, 'name', q.nm, 'version', q.version, 'included', q.included, 'note', q.note,
                                   'state', q.mstate, 'modules', jsonb_build_object('fees', q.fv, 'intakes', q.iv),
                                   'binding', case when q.bound then 'bound to ' || q.qb else 'not bound to a build' end,
                                   'settings_sha256', q.qs, 'bound_at', q.qat, 'tested_job', q.tested_job, 'tested_job_build', q.tested_job_build,
                                   'blockers', to_jsonb(q.blockers), 'eligible', cardinality(q.blockers) = 0) order by q.included desc, q.nm)
                          from q), '[]'::jsonb),
    'ready', coalesce((select bool_and(cardinality(q.blockers) = 0) from q where q.included), false) and exists (select 1 from q where q.included),
    'blockers', coalesce((select jsonb_agg(q.nm || ' v' || q.version || ': ' || b order by q.nm) from q cross join unnest(q.blockers) b where q.included), '[]'::jsonb))
$function$;
comment on function security.mdg_mapping_readiness_v1(text) is 'CF-247 s1623: readiness of a named cycle''s proposed mappings: active fees and intakes modules at the proposed version, bound to the confirmed intended build';

create or replace function security.mdg_cycle_guard_evidence_v1(p_cycle uuid, p_label text default 'cycle-a')
 returns jsonb
 language plpgsql
 stable
 security definer
 set search_path to ''
as $function$
declare cy pipeline.mdg_cycles%rowtype; v_build text; v_ib jsonb; v_jobs jsonb; v_prov jsonb; v_set boolean;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  select * into cy from pipeline.mdg_cycles x where x.id = p_cycle;
  if cy.id is null then raise exception 'INVALID_INPUT: no cycle' using errcode = '22023'; end if;
  v_build := substring(cy.reader_version from '@([0-9a-f]{12})$');
  v_ib := security.reader_build_intended_v1();
  select jsonb_build_object('jobs', count(*), 'builds', coalesce(jsonb_agg(distinct r.reader_build) filter (where r.reader_build is not null), '[]'::jsonb),
                            'without_build', count(*) filter (where r.reader_build is null),
                            'pass', count(*) > 0 and v_build is not null and bool_and(r.reader_build is not distinct from v_build))
    into v_jobs from pipeline.mdg_cycle_c23_receipts_v1 r where r.cycle_id = p_cycle;
  select jsonb_agg(jsonb_build_object('provider', u.p, 'proposed', pr.version, 'included', pr.included,
                     'binding', coalesce(b.binding, 'not bound to a build'), 'bound_build', b.reader_build,
                     'ok', pr.included is true and b.reader_build is not distinct from v_build and v_build is not null))
    into v_prov
    from unnest(cy.provider_ids) u(p)
    left join pipeline.mdg_cycle_proposals pr on pr.label = p_label and pr.provider_id = u.p
    left join pipeline.mapping_qualification_binding_v1 b on b.provider_id = u.p and b.version = pr.version;
  v_set := (select coalesce(array_agg(pr.provider_id order by pr.provider_id), '{}') from pipeline.mdg_cycle_proposals pr where pr.label = p_label and pr.included)
           = (select coalesce(array_agg(distinct u order by u), '{}') from unnest(cy.provider_ids) u);
  return jsonb_build_object('cycle', p_cycle, 'label', p_label, 'reader_version', cy.reader_version, 'cycle_build', v_build,
    'intended_build_now', v_ib, 'pinned_to_intended', v_build is not null and v_build is not distinct from (v_ib->>'build'),
    'jobs', v_jobs, 'providers', coalesce(v_prov, '[]'::jsonb), 'providers_match_proposal', v_set,
    'pass', v_build is not null and v_build is not distinct from (v_ib->>'build') and coalesce((v_jobs->>'pass')::boolean, false) and v_set
            and coalesce((select bool_and((e->>'ok')::boolean) from jsonb_array_elements(v_prov) e), false));
end $function$;
comment on function security.mdg_cycle_guard_evidence_v1(uuid, text) is 'CF-247 s1623: cycle-guard evidence, kept apart from C23: the cycle read with the confirmed build, every job ran it, and its universities are the included proposals bound to that build';

create table if not exists pipeline.mdg_evidence_packs (
  id bigint generated always as identity primary key,
  label text not null,
  cycle_id uuid,
  pack jsonb not null,
  pack_sha256 text not null,
  generated_by text not null,
  generated_at timestamptz not null default now()
);
comment on table pipeline.mdg_evidence_packs is 'CF-247 s1623: kept copies of controller-cycle evidence packs (readiness, guard and C23 evidence) with their sha256, written by security.mdg_cycle_a_evidence_pack_v1 when asked to save';
alter table pipeline.mdg_evidence_packs enable row level security;
revoke all on pipeline.mdg_evidence_packs from public, anon, authenticated;
grant select on pipeline.mdg_evidence_packs to service_role;

create or replace function security.mdg_cycle_a_evidence_pack_v1(p_cycle uuid default null, p_label text default 'cycle-a', p_save boolean default false)
 returns jsonb
 language plpgsql
 volatile
 security definer
 set search_path to ''
as $function$
declare v jsonb; v_sha text; v_id bigint;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if not exists (select 1 from pipeline.mdg_cycle_proposals x where x.label = p_label) then raise exception 'INVALID_INPUT: no proposals for %', p_label using errcode = '22023'; end if;
  if p_cycle is not null and not exists (select 1 from pipeline.mdg_cycles x where x.id = p_cycle) then raise exception 'INVALID_INPUT: no cycle' using errcode = '22023'; end if;
  v := jsonb_build_object('pack', p_label, 'contract', 'cf247-s1623-evidence-pack-v1', 'generated_at', now(),
    'readiness', security.mdg_mapping_readiness_v1(p_label),
    'guard', case when p_cycle is not null then security.mdg_cycle_guard_evidence_v1(p_cycle, p_label) end,
    'c23', case when p_cycle is not null then security.mdg_cycle_c23_evidence_v1(p_cycle) end,
    'recommendation', jsonb_build_object('bounded_regression',
      'Recommended, not a C23 criterion: before Cycle A counts, re-read a bounded sample of each included university''s already-admitted pages on the intended build and compare with the live values (no writes).'),
    'not_in_scope', 'This pack starts, admits and steps nothing; mdg_cycle_start_v1, mdg_cycle_admit_v1 and mdg_cycle_step_v1 are the Platform Admin''s calls.');
  v_sha := encode(extensions.digest(convert_to(v::text, 'UTF8'), 'sha256'), 'hex');
  if p_save then
    insert into pipeline.mdg_evidence_packs (label, cycle_id, pack, pack_sha256, generated_by)
    values (p_label, p_cycle, v, v_sha, coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user)) returning id into v_id;
  end if;
  return v || jsonb_build_object('pack_sha256', v_sha, 'saved_as', v_id);
end $function$;
comment on function security.mdg_cycle_a_evidence_pack_v1(uuid, text, boolean) is 'CF-247 s1623: the Cycle A evidence pack: proposed mappings'' readiness and blockers, and for a cycle its guard and C23 evidence; saved with its sha256 when p_save';

do $grants$
declare f text;
begin
  foreach f in array array['security.reader_build_confirm_v1(text,text)', 'security.reader_build_intended_v1()', 'security.mapping_qualification_bind_trg_v1()',
                           'security.mdg_cycle_c23_readback_v1(uuid)', 'security.mdg_cycle_c23_evidence_v1(uuid)', 'security.mdg_mapping_readiness_v1(text)',
                           'security.mdg_cycle_guard_evidence_v1(uuid,text)', 'security.mdg_cycle_a_evidence_pack_v1(uuid,text,boolean)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $grants$;
