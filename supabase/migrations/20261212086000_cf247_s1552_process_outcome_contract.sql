-- CF-247 s1552 (S1-Build, 3 Dec 2026; job productivity, Platform Admin 06:36: "every process must prove it produces", P1, P2 and P4).
-- Replaces: security.platform_health_check_v1 (in-place edit, live md5 cf60c78436770320fc738490c11921de: one added section).
-- Retires: nothing (the dispatchers keep recording the request id; the worker's own answer is now read back beside it).
--
-- Found (rolled-back probe, 3 Dec 2026 07:20 AEDT; SS-Pilot job-productivity-check-2026-12-03.md): about 24 lanes and rules record only the HTTP
-- request id of the worker call, so whether they produced anything is not recorded; about 24 producers recorded no output in 24 hours.
-- Fix:
--   P1 One result contract for every lane and admission rule run, in pipeline.process_run_outcomes: examined, produced, produced_kind,
--      held_by_reason {code: n}, refused, failed, credits_used, usd_used. For a run whose result is a request id, the worker's own answer is read
--      from the HTTP response (net._http_response, kept about 6 hours, so the last 6 hours are backfilled); otherwise the run's own result.
--      security.process_outcome_normalise_v1 maps each result to the contract (key names, including the worker's tally and by_reason).
--   P2 pipeline.process_classes: every lane and rule is a producer, a guard or a measurement (guards and measurements may produce 0).
--   P4 Zero-output alert: a producer whose last process.zero_output_cycles (2) runs each examined work and produced nothing raises a hard flag
--      (entity process, reason dr19_zero_output, DR-19) naming the process, its top held reason and its owner; a later run that produces
--      releases it. platform_health_check_v1 lists each raised one as a Health issue (process:zero_output:<code>), so the Health badge shows it.
--   Reader: security.process_productivity_v1 and public.admin_process_productivity_v1 (Viewer and above): runs, examined, produced, top held
--      reason, last productive run, 1 h / 24 h / 7 d produced, and a chip: Producing / Idle (no due work) / Running, no output / Guard /
--      Awaiting outcome. The screens (P3) read it in the next release.
--   Lane process-outcomes (every 5 minutes, dispatcher; no cron job) collects and checks.
-- No canonical change. Locks, G3 75/48 and the cron row count are checked; nothing is dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function edit

create temp table s1552_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then
    raise exception 's1552 pre-check: consumer API baseline is not 75/48 without drift: %', v;
  end if;
  if md5(pg_get_functiondef('security.platform_health_check_v1(boolean)'::regprocedure)) <> 'cf60c78436770320fc738490c11921de' then
    raise exception 's1552 pre-check: platform_health_check_v1 is not the expected live definition';
  end if;
end $pre$;

-- settings (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'process.outcomes_batch', 'Process outcomes: runs read a pass', 'Lane and rule runs whose outcome is read into the result contract in one pass.',
   'number', to_jsonb(3000), 100, 20000, 'runs', 3460, 'Job sizes', 'security.process_outcomes_collect_v1 (s1552)', 'CF-247 s1552 (job productivity P1)'),
  ('pipeline', 'process.outcomes_lookback_hours', 'Process outcomes: hours looked back', 'Runs started this many hours ago or less are read into the result contract (worker answers are kept about 6 hours).',
   'number', to_jsonb(24), 1, 168, 'hours', 3461, 'Job sizes', 'security.process_outcomes_collect_v1 (s1552)', 'CF-247 s1552 (job productivity P1)'),
  ('pipeline', 'process.zero_output_cycles', 'Zero-output alert: runs in a row', 'A producer that examined work and produced nothing in this many runs in a row raises the DR-19 zero-output alert.',
   'number', to_jsonb(2), 1, 24, 'runs', 3462, 'Job sizes', 'security.process_outcomes_collect_v1 (s1552)', 'CF-247 s1552 (job productivity P4)')
on conflict do nothing;

-- P2 classes
create table if not exists pipeline.process_classes (
  code text primary key,
  kind text not null check (kind in ('lane', 'rule', 'cron', 'task')),
  class text not null check (class in ('producer', 'guard', 'measurement')),
  owner text,
  note text,
  updated_at timestamptz not null default now()
);
comment on table pipeline.process_classes is 'CF-247 s1552 (job productivity P2): each lane, admission rule, cron job or task is a producer, a guard or a measurement; guards and measurements may produce 0 without an alert.';
revoke all on table pipeline.process_classes from public, anon, authenticated;

insert into pipeline.process_classes (code, kind, class, owner, note)
select r.lane_code, 'lane',
       case when r.lane_code in ('mdg-reaper', 'fold-guard', 'process-outcomes') then 'guard'
            when r.lane_code in ('ops-diagnose', 'aer-gridlock-report', 'aer-identity-revalidation', 'intake-evidence-tick', 'ops-pulse-refresh', 'cdesc-queue-refresh') then 'measurement'
            else 'producer' end, r.owner, 'seeded by s1552'
  from pipeline.field_execution_registry r
union all
select a.rule_code, 'rule', 'producer', null, 'seeded by s1552' from pipeline.admission_rules a
on conflict (code) do nothing;

-- P1 contract
create table if not exists pipeline.process_run_outcomes (
  run_kind text not null check (run_kind in ('lane', 'rule')),
  run_id bigint not null,
  code text not null,
  started_at timestamptz,
  request_id bigint,
  http_status int,
  source text not null check (source in ('result', 'worker_response', 'missing')),
  examined numeric,
  produced numeric not null default 0,
  produced_kind text,
  held_by_reason jsonb not null default '{}'::jsonb,
  refused numeric not null default 0,
  failed numeric not null default 0,
  credits_used numeric,
  usd_used numeric,
  raw jsonb,
  collected_at timestamptz not null default now(),
  primary key (run_kind, run_id)
);
comment on table pipeline.process_run_outcomes is 'CF-247 s1552 (job productivity P1): the result contract of every lane and admission rule run (examined, produced, held by reason, refused, failed, credits, USD), read from the run''s own result or the worker''s HTTP answer.';
create index if not exists process_run_outcomes_code_started_idx on pipeline.process_run_outcomes (code, started_at desc);
revoke all on table pipeline.process_run_outcomes from public, anon, authenticated;

create or replace function security.try_jsonb_v1(p text) returns jsonb
language plpgsql immutable set search_path = '' as $$
begin
  if p is null or btrim(p) = '' then return null; end if;
  return p::jsonb;
exception when others then return null;
end $$;
comment on function security.try_jsonb_v1(text) is 'CF-247 s1552: text to jsonb, null when it is not JSON.';

create or replace function security.process_outcome_normalise_v1(p jsonb) returns jsonb
language plpgsql immutable set search_path = '' as $$
declare
  v_prod_re constant text := '^(written|admitted|filled|settled|approved|sent|replaced|linked|inserted|applied|created|dated|qualified|listed|recorded|promoted|attached|captured|proposed|proposals|stamped|raised|routed|sources_found|fixed|updated|upserted|saved|stored|merged|released|switched_off|withdrawn|superseded)$';
  v_exam_re constant text := '^(examined|claimed|picked|read|searched|checked|tried|looked|documents|pages|items|considered|scanned|processed|due|candidates|asked|evaluated|window_pages|done)$';
  v_held_re constant text := '(held|refus|not_matched|skipped|missing|blocked|nothing|no_|failed|error|waiting|deferred|over_|_cap|budget|unproven|review|none)';
  e record; v_flat jsonb := '{}'::jsonb; v_prod numeric := 0; v_kind text; v_kmax numeric := -1; v_exam numeric; v_held jsonb := '{}'::jsonb;
  v_ref numeric := 0; v_fail numeric := 0; v_cred numeric; v_usd numeric;
begin
  if p is null or jsonb_typeof(p) <> 'object' then
    return jsonb_build_object('examined', null, 'produced', 0, 'produced_kind', null, 'held_by_reason', '{}'::jsonb, 'refused', 0, 'failed', 0);
  end if;
  -- numbers at the top level, and one level down in tally, by_reason, held, skipped and outcomes objects
  for e in select k, v from jsonb_each(p) x(k, v) loop
    if jsonb_typeof(e.v) = 'number' then v_flat := v_flat || jsonb_build_object(e.k, e.v);
    elsif jsonb_typeof(e.v) = 'object' and e.k in ('tally', 'by_reason', 'held', 'skipped', 'outcomes', 'counts', 'result') then
      v_flat := v_flat || coalesce((select jsonb_object_agg(case when e.k in ('held', 'skipped') then e.k || ':' || y.k else y.k end, y.v)
                                     from jsonb_each(e.v) y(k, v) where jsonb_typeof(y.v) = 'number'), '{}'::jsonb);
    end if;
  end loop;
  for e in select k, (v #>> '{}')::numeric n from jsonb_each(v_flat) x(k, v) loop
    if e.k ~ v_prod_re then
      v_prod := v_prod + e.n;
      if e.n > v_kmax then v_kmax := e.n; v_kind := e.k; end if;
    elsif e.k ~ v_exam_re then
      v_exam := greatest(coalesce(v_exam, 0), e.n);
    elsif e.k ~ '^(fc_credits|credits|credits_used|credits_counted_used|paid_reads)$' then
      v_cred := coalesce(v_cred, 0) + e.n;
    elsif e.k ~ '^(usd|cost_usd|spend_usd|usd_used)$' then
      v_usd := coalesce(v_usd, 0) + e.n;
    elsif e.k ~ v_held_re and e.n > 0 then
      v_held := v_held || jsonb_build_object(e.k, e.n);
      if e.k ~ 'refus' then v_ref := v_ref + e.n; end if;
      if e.k ~ '(failed|error)' then v_fail := v_fail + e.n; end if;
    end if;
  end loop;
  if p ? 'ok' and (p->>'ok') = 'false' then v_fail := greatest(v_fail, 1); end if;
  return jsonb_build_object('examined', v_exam, 'produced', v_prod, 'produced_kind', case when v_prod > 0 then v_kind end, 'held_by_reason', v_held,
                            'refused', v_ref, 'failed', v_fail, 'credits_used', v_cred, 'usd_used', v_usd);
end $$;
comment on function security.process_outcome_normalise_v1(jsonb) is 'CF-247 s1552 (job productivity P1): map a run result or worker answer to the result contract (examined, produced, produced_kind, held_by_reason, refused, failed, credits_used, usd_used).';

create or replace function security.process_outcomes_collect_v1() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_batch int := security.pipeline_num_v1('process.outcomes_batch', 3000)::int;
  v_hours int := security.pipeline_num_v1('process.outcomes_lookback_hours', 24)::int;
  v_cycles int := security.pipeline_num_v1('process.zero_output_cycles', 2)::int;
  v_n int := 0; v_raised int := 0; v_released int := 0; r record; f record;
begin
  if not pg_try_advisory_xact_lock(hashtext('cf247 process outcomes')) then return jsonb_build_object('skipped', 'another run is in progress'); end if;  -- fixed: one pass at a time
  with runs as (
    select * from (
      select 'lane'::text k, x.id, coalesce(x.lane_code, x.lane) code, x.started_at, x.finished_at, x.result
        from pipeline.coverage_lane_runs x where x.started_at > now() - make_interval(hours => v_hours) and x.finished_at is not null and x.status <> 'shadow_due'
      union all
      select 'rule', x.id, x.rule_code, x.started_at, x.finished_at, x.result
        from pipeline.admission_rule_runs x where x.started_at > now() - make_interval(hours => v_hours) and x.finished_at is not null and x.status <> 'shadow_due') u
     where not exists (select 1 from pipeline.process_run_outcomes o where o.run_kind = u.k and o.run_id = u.id)
     order by u.started_at desc limit v_batch),  -- newest first, while the worker answers are still held
  rid as (select rr.*, case when btrim(coalesce(rr.result, '')) ~ '^[0-9]+$' then btrim(rr.result)::bigint end req from runs rr),
  resp as (select d.*, h.status_code, security.try_jsonb_v1(h.content::text) body, (h.id is not null) got
             from rid d left join net._http_response h on h.id = d.req),
  pick as (
    select p.*, case when p.req is null then 'result' when p.got then 'worker_response' else 'missing' end src,
           case when p.req is null then security.try_jsonb_v1(p.result) else p.body end payload
      from resp p
     -- a request whose answer is not back yet waits, unless it is older than an answer is kept
     where p.req is null or p.got or p.finished_at < now() - interval '30 minutes')  -- fixed: a worker call answers within its 150 s limit; 30 minutes means the answer is gone
  insert into pipeline.process_run_outcomes (run_kind, run_id, code, started_at, request_id, http_status, source, examined, produced, produced_kind, held_by_reason, refused, failed, credits_used, usd_used, raw)
  select k.k, k.id, k.code, k.started_at, k.req, k.status_code, k.src, (n->>'examined')::numeric, coalesce((n->>'produced')::numeric, 0), n->>'produced_kind',
         coalesce(n->'held_by_reason', '{}'::jsonb), coalesce((n->>'refused')::numeric, 0),
         coalesce((n->>'failed')::numeric, 0) + case when k.src = 'worker_response' and coalesce(k.status_code, 0) >= 400 then 1 else 0 end,  -- fixed: an HTTP error answer is one failure
         (n->>'credits_used')::numeric, (n->>'usd_used')::numeric, k.payload
    from pick k, lateral (select security.process_outcome_normalise_v1(k.payload) n) z
  on conflict do nothing;
  get diagnostics v_n = row_count;

  -- P4: a producer whose last v_cycles runs each examined work and produced nothing raises DR-19; one that produced releases it
  for r in
    with last as (
      select o.code, o.run_id, o.started_at, o.examined, o.produced, o.held_by_reason,
             row_number() over (partition by o.code order by o.started_at desc) rn
        from pipeline.process_run_outcomes o join pipeline.process_classes c on c.code = o.code and c.class = 'producer'
       where o.source <> 'missing' and o.started_at > now() - interval '7 days')  -- fixed: the alert looks at a producer's recent runs only
    select l.code, max(c.owner) owner, count(*) n,
           bool_and(coalesce(l.examined, 0) > 0 and l.produced = 0) zero, bool_or(l.produced > 0) prod,
           jsonb_agg(jsonb_build_object('run_id', l.run_id, 'started_at', l.started_at, 'examined', l.examined, 'produced', l.produced) order by l.started_at desc) runs,
           (select h.key from last l2, jsonb_each(l2.held_by_reason) h where l2.code = l.code and l2.rn <= v_cycles
             group by h.key order by sum((h.value #>> '{}')::numeric) desc limit 1) top_reason,
           (select sum((h.value #>> '{}')::numeric) from last l2, jsonb_each(l2.held_by_reason) h where l2.code = l.code and l2.rn <= v_cycles
             group by h.key order by 1 desc limit 1) top_n
      from last l join pipeline.process_classes c on c.code = l.code
     where l.rn <= v_cycles group by l.code
  loop
    if r.n < v_cycles then continue; end if;
    if r.zero then
      perform security.flag_raise_v1('process', r.code, null, 'pipeline', 'dr19_zero_output',
        left(format('%s examined work and produced nothing in its last %s runs; top held reason: %s; owner: %s', r.code, v_cycles,
                    coalesce(r.top_reason || ' (' || r.top_n || ')', 'none recorded'), coalesce(r.owner, 'not named')), 500),
        'hard', 'process-outcomes', 'auto',
        jsonb_build_object('code', r.code, 'owner', r.owner, 'top_held_reason', r.top_reason, 'top_held_n', r.top_n, 'cycles', v_cycles, 'runs', r.runs),
        null, null);
      v_raised := v_raised + 1;
    elsif r.prod then
      for f in select x.id from pipeline.enrichment_flags x where x.entity = 'process' and x.entity_key = r.code and x.reason_code = 'dr19_zero_output' and x.state = 'raised' loop
        perform security.flag_release_v1(f.id, 'process-outcomes', 'auto', 'the process produced again', jsonb_build_object('code', r.code), false);
        v_released := v_released + 1;
      end loop;
    end if;
  end loop;
  return jsonb_build_object('recorded', v_n, 'raised', v_raised, 'released', v_released);
end $$;
revoke all on function security.process_outcomes_collect_v1() from public, anon, authenticated;
comment on function security.process_outcomes_collect_v1() is 'CF-247 s1552 (job productivity P1, P4): read lane and rule run outcomes into the result contract, and raise or release the DR-19 zero-output alert; lane process-outcomes.';

create or replace function security.process_productivity_v1(p_hours int default 24)
returns table (code text, kind text, class text, owner text, runs bigint, outcome_runs bigint, examined numeric, produced numeric, produced_kind text,
               top_held_reason text, top_held_n numeric, refused numeric, failed numeric, credits_used numeric, usd_used numeric,
               last_productive_at timestamptz, produced_1h numeric, produced_24h numeric, produced_7d numeric, chip text, zero_output_alert boolean)
language sql stable security definer set search_path = '' as $$
  with w as (select greatest(1, least(coalesce(p_hours, 24), 168)) h),  -- fixed: one hour to seven days
  runs as (
    select coalesce(x.lane_code, x.lane) code, count(*) n from pipeline.coverage_lane_runs x, w where x.started_at > now() - make_interval(hours => w.h) and x.status <> 'shadow_due' group by 1
    union all
    select x.rule_code, count(*) from pipeline.admission_rule_runs x, w where x.started_at > now() - make_interval(hours => w.h) and x.status <> 'shadow_due' group by 1),
  o as (
    select o.code, count(*) filter (where o.source <> 'missing') n, sum(o.examined) ex, sum(o.produced) pr, sum(o.refused) rf, sum(o.failed) fl,
           sum(o.credits_used) cr, sum(o.usd_used) usd
      from pipeline.process_run_outcomes o, w where o.started_at > now() - make_interval(hours => w.h) group by 1),
  pk as (select distinct on (o.code) o.code, o.produced_kind from pipeline.process_run_outcomes o, w
          where o.started_at > now() - make_interval(hours => w.h) and o.produced > 0 order by o.code, o.produced desc),
  hd as (select distinct on (z.code) z.code, z.k, z.n from (
           select o.code, h.key k, sum((h.value #>> '{}')::numeric) n from pipeline.process_run_outcomes o, w, jsonb_each(o.held_by_reason) h
            where o.started_at > now() - make_interval(hours => w.h) group by 1, 2) z order by z.code, z.n desc),
  tr as (select o.code, sum(o.produced) filter (where o.started_at > now() - interval '1 hour') p1,  -- fixed: the 1 h / 24 h / 7 d trend columns
                sum(o.produced) filter (where o.started_at > now() - interval '24 hours') p24,
                sum(o.produced) p7, max(o.started_at) filter (where o.produced > 0) lastp
           from pipeline.process_run_outcomes o where o.started_at > now() - interval '7 days' group by 1)
  select c.code, c.kind, c.class, c.owner, coalesce(r.n, 0), coalesce(o.n, 0), o.ex, coalesce(o.pr, 0), pk.produced_kind, hd.k, hd.n, coalesce(o.rf, 0), coalesce(o.fl, 0), o.cr, o.usd,
         tr.lastp, coalesce(tr.p1, 0), coalesce(tr.p24, 0), coalesce(tr.p7, 0),
         case when c.class <> 'producer' then 'Guard'
              when coalesce(o.pr, 0) > 0 then 'Producing'
              when coalesce(r.n, 0) > 0 and coalesce(o.n, 0) = 0 then 'Awaiting outcome'
              when coalesce(o.ex, 0) > 0 then 'Running, no output'
              else 'Idle (no due work)' end,
         exists (select 1 from pipeline.enrichment_flags f where f.entity = 'process' and f.entity_key = c.code and f.reason_code = 'dr19_zero_output' and f.state = 'raised')
    from pipeline.process_classes c
    left join (select runs.code, sum(runs.n) n from runs group by 1) r on r.code = c.code
    left join o on o.code = c.code left join pk on pk.code = c.code left join hd on hd.code = c.code left join tr on tr.code = c.code
$$;
revoke all on function security.process_productivity_v1(int) from public, anon, authenticated;
comment on function security.process_productivity_v1(int) is 'CF-247 s1552 (job productivity P1 to P3): per lane and rule, runs, examined, produced, top held reason, last productive run, 1 h / 24 h / 7 d produced and the productivity chip.';

create or replace function public.admin_process_productivity_v1(p_hours int default 24) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 1 then raise exception 'sign in required' using errcode = '42501'; end if;
  return jsonb_build_object('hours', p_hours, 'at', now(),
    'rows', coalesce((select jsonb_agg(to_jsonb(x) order by (x.chip = 'Running, no output') desc, x.produced desc, x.code) from security.process_productivity_v1(p_hours) x), '[]'::jsonb));
end $$;
revoke all on function public.admin_process_productivity_v1(int) from public, anon;
grant execute on function public.admin_process_productivity_v1(int) to authenticated;
comment on function public.admin_process_productivity_v1(int) is 'CF-247 s1552 (job productivity P3): Scheduled jobs, Lane funnels and Data Delivery read of security.process_productivity_v1; Viewer and above.';

-- lane process-outcomes (dispatcher; no cron job)
insert into pipeline.field_execution_registry (lane_code, kind, legacy_job, call_sql, call_md5, schedule, priority, enabled, mode, budget_ms, expected_ms, uses_ai, owner, note)
values ('process-outcomes', 'worker_lane', 'process-outcomes', 'select security.process_outcomes_collect_v1()', md5('select security.process_outcomes_collect_v1()'), '*/5 * * * *', 20, true, 'live', 20000, 2000, false, 'S1-Build',
        'CF-247 s1552 (job productivity P1, P4): reads every lane and rule run into the result contract and raises or releases the DR-19 zero-output alert; no pg_cron job')
on conflict (lane_code) do nothing;
insert into pipeline.process_classes (code, kind, class, owner, note) values ('process-outcomes', 'lane', 'guard', 'S1-Build', 'seeded by s1552')
on conflict (code) do nothing;

-- P4: the Health badge lists each raised zero-output alert
create function pg_temp.s1552_edit(p_def text, p_old text[], p_new text[]) returns text language plpgsql as $f$
declare i int; v text := p_def;
begin
  for i in 1 .. cardinality(p_old) loop
    if (length(v) - length(replace(v, p_old[i], ''))) / length(p_old[i]) <> 1 then
      raise exception 's1552: fragment % does not occur exactly once', i;
    end if;
    v := replace(v, p_old[i], p_new[i]);
  end loop;
  return v;
end $f$;

do $ed$
begin
  execute pg_temp.s1552_edit(pg_get_functiondef('security.platform_health_check_v1(boolean)'::regprocedure), array[
$o1$  if security.platform_health_due_v1('alerts',p_force) then$o1$],
  array[
$n1$  -- s1552 (job productivity P4, DR-19): a producer that examined work and produced nothing in its last runs
  begin
    for r in select x.entity_key code, x.reason, x.evidence from pipeline.enrichment_flags x
              where x.entity = 'process' and x.reason_code = 'dr19_zero_output' and x.state = 'raised' loop
      v_found:=v_found||security.platform_health_issue_v1('process:zero_output:'||r.code,'warning','scheduled jobs',left(r.reason,200),r.evidence);
    end loop;
  exception when others then
    v_found:=v_found||security.platform_health_issue_v1('process:check_error','warning','scheduled jobs','The zero-output check could not run: '||left(sqlerrm,200));
  end;
  if security.platform_health_due_v1('alerts',p_force) then$n1$]);
end $ed$;

-- first pass (backfills what the worker answers still hold) and post-check
do $post$
declare b record; v jsonb := security.consumer_api_check_v1(); v_r jsonb; v_n int; v_w int;
begin
  select * into b from s1552_before;
  v_r := security.process_outcomes_collect_v1();
  select count(*), count(*) filter (where source = 'worker_response') into v_n, v_w from pipeline.process_run_outcomes;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 's1552 post-check: consumer API changed'; end if;
  if (select count(*) from pipeline.manual_locks) < b.locks then raise exception 's1552 post-check: a manual lock was lost'; end if;
  if (select count(*) from cron.job) <> b.cron_rows then raise exception 's1552 post-check: a cron job row was added or removed'; end if;
  if v_n < 1 or v_w < 1 then raise exception 's1552 post-check: no outcome read (% rows, % worker answers): %', v_n, v_w, v_r; end if;
  if position('process:zero_output:' in pg_get_functiondef('security.platform_health_check_v1(boolean)'::regprocedure)) = 0 then raise exception 's1552 post-check: the health check was not edited'; end if;
  if (select count(*) from pipeline.field_execution_registry where lane_code = 'process-outcomes' and enabled and mode = 'live') <> 1 then raise exception 's1552 post-check: lane process-outcomes is not live'; end if;
  raise notice 's1552: first pass %, outcome rows %, worker answers %', v_r, v_n, v_w;
end $post$;
