-- CF-247 s1557 (S1-Build, 3 Dec 2026). AU-FIRST (3) re-capture: values admitted on completion, not on the next sweep.
-- Replaces: public.svc_coverage_read_record(uuid, text, integer, text, text, text, text, jsonb) (in-place edit; live md5 861e03ee676b2209b7ffcec705496a41).
-- Retires: nothing (coverage-admit, coverage-admit-intakes, intake-dates-apply and the fee tick stay as the sweep for anything missed).
--
-- Platform Admin 3 Dec 2026 09:50 (AU-FIRST-20261203 latency, folded into the re-capture build): a value admitted within 30 minutes of its page being
-- captured. Before: a captured page waited for coverage-admit-intakes (windows of 1,500 pages every 10 minutes; a full pass takes hours), then for the
-- hourly intake-dates-apply (:26), and a page that shows an international fee waited for the fee enqueue change gate (30 minutes).
-- After: when a course page read is recorded as read, for a bound page of a university in a focus country (enrich.focus_countries, AU now):
--   1. the course's page admission runs now: the same plan, guards, holds, identity and year checks as coverage-admit and coverage-admit-intakes,
--      for a window of this one course, and only for the extractor those rules admit;
--   2. the course's intake dates are planned and applied now (bounded apply, as Run now), unless the scheduled apply is running (then the sweep takes it);
--   3. a page that shows an international fee for a course with no fee for next year is asked first in line of the fee reader (the per-minute fee tick
--      queues it; the AI fee reader admits its value as it records, as before). Pages without an international fee are not sent to AI (spend unchanged);
--   4. each chain run is kept in pipeline.course_chain_runs, and security.time_to_admit_v1 reports time per stage (median, slowest, longest wait).
-- Settings (Settings › Pipeline settings, section Chain on completion): chain.on_completion (on), chain.focus_countries_only (on),
-- chain.admit_rows_per_course (20). No new cron. Nothing dropped.

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, unit, min_value, max_value, sort, section, used_by, reason)
values
  ('pipeline', 'chain.on_completion', 'Chain on completion: on',
   'When a course page is read, its page admission, intake dates and fee reader request run at once for that course. Off: only the scheduled sweeps (coverage-admit, coverage-admit-intakes, intake-dates-apply, fee tick) take it.',
   'number', to_jsonb(1), 'on/off', 0, 1, 1101, 'Chain on completion', 'security.course_chain_on_read_v1 (s1557)', 'CF-247 s1557: Platform Admin 3 Dec 2026 09:50, admitted within 30 minutes of capture'),
  ('pipeline', 'chain.focus_countries_only', 'Chain on completion: focus countries only',
   'On: the chain runs only for universities in the focus countries (setting enrich.focus_countries). Off: for every country.',
   'number', to_jsonb(1), 'on/off', 0, 1, 1102, 'Chain on completion', 'security.course_chain_on_read_v1 (s1557)', 'CF-247 s1557: AU first'),
  ('pipeline', 'chain.admit_rows_per_course', 'Chain on completion: rows a course may admit at once',
   'The most page values and intake rows one course may admit in its chain run; anything beyond is left to the scheduled sweep.',
   'number', to_jsonb(20), 'rows', 1, 200, 1103, 'Chain on completion', 'security.course_chain_on_read_v1 (s1557)', 'CF-247 s1557')
on conflict do nothing;

create table if not exists pipeline.course_chain_runs (
  id bigserial primary key,
  course_id uuid not null,
  provider_id uuid,
  read_at timestamptz,
  ran_at timestamptz not null default now(),
  ms int,
  admitted int not null default 0,
  intake_dates_filled int not null default 0,
  fee_requested boolean not null default false,
  result jsonb not null default '{}'::jsonb
);
create index if not exists course_chain_runs_course_idx on pipeline.course_chain_runs (course_id, ran_at desc);
create index if not exists course_chain_runs_ran_idx on pipeline.course_chain_runs (ran_at desc);
comment on table pipeline.course_chain_runs is 'CF-247 s1557: one row per course chain run on completion of a page read (page admission, intake dates, fee reader request), for time-to-admit measurement.';
revoke all on table pipeline.course_chain_runs from public, anon, authenticated;

create or replace function security.uuid_pred_v1(p uuid) returns uuid
language plpgsql immutable set search_path = '' as $fn$
declare b bytea := decode(replace(p::text, '-', ''), 'hex'); i int := 15;
begin
  -- the uuid just below p, so a window (pred, p] holds exactly p
  while i >= 0 loop
    if get_byte(b, i) > 0 then b := set_byte(b, i, get_byte(b, i) - 1); exit; end if;
    b := set_byte(b, i, 255); i := i - 1;
  end loop;
  return encode(b, 'hex')::uuid;
end $fn$;
revoke all on function security.uuid_pred_v1(uuid) from public, anon, authenticated;
comment on function security.uuid_pred_v1(uuid) is 'CF-247 s1557: the uuid immediately below the given one (a one-course admission window).';

create or replace function security.course_chain_on_read_v1(p_course uuid) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare g record; v jsonb := '{}'::jsonb; v_r jsonb; t0 timestamptz := clock_timestamp(); v_rows int := security.pipeline_num_v1('chain.admit_rows_per_course', 20)::int;
        v_adm int := 0; v_dates int := 0; v_fee boolean := false; v_ext text;
        v_next_year int := extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1;  -- fixed: the year roll-over in Australia
begin
  if security.pipeline_num_v1('chain.on_completion', 1) < 1 then return jsonb_build_object('off', true); end if;
  select cp.course_id, cp.provider_id, cp.read_status, cp.status, cp.read_at, cp.candidates into g from pipeline.coverage_course_pages cp where cp.course_id = p_course;
  if g.course_id is null or g.read_status <> 'read' or g.status <> 'bound' then return jsonb_build_object('skipped', 'page not read and bound'); end if;
  if security.pipeline_num_v1('chain.focus_countries_only', 1) >= 1 and not security.provider_in_focus_country_v1(g.provider_id) then
    return jsonb_build_object('skipped', 'not a focus country');
  end if;
  -- 1. page admission for this one course, only for the extractor the scheduled admission rules admit (same plan, guards, holds and checks)
  v_ext := g.candidates->>'extractor';
  if v_ext is not null and exists (select 1 from pipeline.admission_rules r where r.rule_code in ('coverage-admit', 'coverage-admit-intakes') and r.enabled
                                      and position(quote_literal(v_ext) in r.call_sql) > 0) then
    begin
      perform set_config('cf247.adm_lo', security.uuid_pred_v1(p_course)::text, true);
      perform set_config('cf247.adm_hi', p_course::text, true);
      v_r := security.coverage_admission_apply_v1(v_rows, v_ext,
               array(select distinct a from pipeline.admission_rules r, regexp_matches(r.call_sql, 'array\[([^\]]*)\]') m, regexp_matches(m[1], '''([a-z_]+)''', 'g') x(a0), lateral (select x.a0[1] a) z
                      where r.rule_code in ('coverage-admit', 'coverage-admit-intakes') and r.enabled));
      v_adm := coalesce((v_r->>'written')::int, 0);
      v := v || jsonb_build_object('admission', v_r);
    exception when others then v := v || jsonb_build_object('admission_error', left(sqlerrm, 200));
    end;
    perform set_config('cf247.adm_lo', '', true);
    perform set_config('cf247.adm_hi', '', true);
  else
    v := v || jsonb_build_object('admission', 'extractor not admitted by the scheduled rules; left to the sweep');
  end if;
  -- 2. intake dates for this course now, unless the scheduled apply holds its lock (the sweep then takes it)
  begin
    if pg_try_advisory_xact_lock(hashtext('cf247 intake dates apply')) then  -- fixed: the apply's own one-run lock
      v_r := security.intake_dates_apply_v1(v_rows, array[p_course]);
      v_dates := coalesce((v_r->>'filled')::int, 0);
      v := v || jsonb_build_object('intake_dates', v_r - 'by_next_action');
    else
      v := v || jsonb_build_object('intake_dates', 'scheduled apply running; the sweep takes it');
    end if;
  exception when others then v := v || jsonb_build_object('intake_dates_error', left(sqlerrm, 200));
  end;
  -- 3. a page that shows an international fee, for a course with no fee for next year, is asked first in line of the fee reader
  if g.candidates->'fee'->'candidates' @> '[{"international": true}]'::jsonb and security.coverage_tuition_target_v1(g.candidates->'fee') is not null
     and not exists (select 1 from catalogue.course_fees f where f.course_id = p_course and f.fee_type = 'provider_current_tuition' and f.status = 'active'
                        and (f.fee_year is null or f.fee_year >= v_next_year)) then
    insert into pipeline.fee_course_requests(course_id, requested_at, reason) values (p_course, now(), 'chain on completion (s1557)')
    on conflict (course_id) do update set requested_at = now(), reason = 'chain on completion (s1557)', queued_at = null, outcome = null
      where pipeline.fee_course_requests.queued_at is not null;
    v_fee := true;
  end if;
  insert into pipeline.course_chain_runs(course_id, provider_id, read_at, ms, admitted, intake_dates_filled, fee_requested, result)
  values (p_course, g.provider_id, g.read_at, (extract(epoch from clock_timestamp() - t0) * 1000)::int, v_adm, v_dates, v_fee, v);  -- fixed: milliseconds in a second
  return v || jsonb_build_object('admitted', v_adm, 'intake_dates_filled', v_dates, 'fee_requested', v_fee);
end $fn$;
revoke all on function security.course_chain_on_read_v1(uuid) from public, anon, authenticated;
comment on function security.course_chain_on_read_v1(uuid) is 'CF-247 s1557: on completion of a course page read, the course''s page admission, intake dates and fee reader request run at once (focus countries; sweeps remain).';

-- the read record runs the chain (a failure never fails the read; the sweeps take the course)
do $ed$
declare d text := pg_get_functiondef('public.svc_coverage_read_record(uuid, text, integer, text, text, text, text, jsonb)'::regprocedure);
        o text := $o$  return jsonb_build_object('evidence_id',v_ev);
end$o$;
        n text := $n$  -- s1557 (Platform Admin 3 Dec 2026 09:50): on completion, the course's admission, intake dates and fee reader request run now; sweeps remain
  if p_read_status = 'read' then
    begin
      perform security.course_chain_on_read_v1(p_course_id);
    exception when others then
      insert into pipeline.course_chain_runs(course_id, result) values (p_course_id, jsonb_build_object('error', left(sqlerrm, 200)));
    end;
  end if;
  return jsonb_build_object('evidence_id',v_ev);
end$n$;
begin
  if position('s1557' in d) > 0 then return; end if;
  if md5(d) <> '861e03ee676b2209b7ffcec705496a41' then raise exception 's1557 pre-check: svc_coverage_read_record is not the expected definition (md5 %)', md5(d); end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1557: the return fragment does not occur exactly once'; end if;
  execute replace(d, o, n);
end $ed$;

-- time to admit per stage, for the first courses re-read since a time (focus countries)
create or replace function security.time_to_admit_v1(p_since timestamptz, p_limit int default 50) returns jsonb
language sql stable security definer set search_path = '' as $fn$
  with asked as (
    select distinct on (l.course_id) l.course_id, l.provider_id, l.at asked_at from pipeline.page_link_repairs l
     where l.at >= p_since and security.provider_in_focus_country_v1(l.provider_id) order by l.course_id, l.at),
  st as (
    select a.course_id, a.asked_at, g.read_at captured_at,
           (select min(q.created_at) from pipeline.fee_reader_queue q where q.course_id = a.course_id and q.created_at >= g.read_at) fee_queued_at,
           (select min(q.finished_at) from pipeline.fee_reader_queue q where q.course_id = a.course_id and q.created_at >= g.read_at) fee_read_at,
           (select min(greatest(f.created_at, f.updated_at)) from catalogue.course_fees f where f.course_id = a.course_id and f.status = 'active' and greatest(f.created_at, f.updated_at) >= g.read_at) fee_admitted_at,
           (select min(e.run_at) from pipeline.course_intake_date_events e where e.course_id = a.course_id and e.outcome = 'filled' and e.run_at >= g.read_at) intake_admitted_at,
           (select min(c.ran_at) from pipeline.course_chain_runs c where c.course_id = a.course_id and c.ran_at >= g.read_at and c.admitted > 0) page_values_admitted_at,
           (select min(d.updated_at) from search.course_documents d where d.course_id = a.course_id and d.updated_at >= g.read_at) visible_at
      from asked a join pipeline.coverage_course_pages g on g.course_id = a.course_id and g.read_at >= a.asked_at and g.read_status = 'read'
     order by g.read_at limit greatest(1, p_limit)),
  d as (
    select s.course_id, x.stage, extract(epoch from x.t - x.prev) / 60.0 mins
      from st s cross join lateral (values
        ('captured', s.captured_at, s.asked_at), ('fee_queued', s.fee_queued_at, s.captured_at), ('fee_read', s.fee_read_at, s.fee_queued_at),
        ('fee_admitted', s.fee_admitted_at, coalesce(s.fee_read_at, s.captured_at)), ('page_values_admitted', s.page_values_admitted_at, s.captured_at),
        ('intake_dates_admitted', s.intake_admitted_at, s.captured_at), ('visible_on_website', s.visible_at, s.captured_at),
        ('end_to_end', coalesce(s.visible_at, greatest(s.fee_admitted_at, s.intake_admitted_at, s.page_values_admitted_at)), s.asked_at)) x(stage, t, prev)
     where x.t is not null and x.prev is not null)
  select jsonb_build_object('since', p_since, 'courses', (select count(*) from st),
    'stages', coalesce((select jsonb_object_agg(z.stage, jsonb_build_object('n', z.n, 'median_min', z.med, 'slowest_min', z.mx)) from (
        select d.stage, count(*) n, round(percentile_cont(0.5) within group (order by d.mins)::numeric, 1) med, round(max(d.mins)::numeric, 1) mx from d group by 1) z), '{}'::jsonb),
    'longest_wait_stage', (select d.stage from d where d.stage <> 'end_to_end' group by 1 order by percentile_cont(0.5) within group (order by d.mins) desc limit 1))
$fn$;
revoke all on function security.time_to_admit_v1(timestamptz, int) from public, anon, authenticated;
comment on function security.time_to_admit_v1(timestamptz, int) is 'CF-247 s1557: time per stage (asked, captured, fee queued, fee read, fee admitted, page values admitted, intake dates admitted, visible) for the first courses re-read since a time, focus countries: median, slowest and the longest wait.';

do $post$
declare v jsonb;
begin
  if position('course_chain_on_read_v1' in pg_get_functiondef('public.svc_coverage_read_record(uuid, text, integer, text, text, text, text, jsonb)'::regprocedure)) = 0 then
    raise exception 's1557 post-check: the read record does not run the chain';
  end if;
  if security.uuid_pred_v1('00000000-0000-0000-0000-000000000100') <> '00000000-0000-0000-0000-0000000000ff' then raise exception 's1557 post-check: uuid_pred_v1'; end if;
  -- the chain runs for one recently read focus-country course (rolled back in the dry run)
  v := security.course_chain_on_read_v1((select g.course_id from pipeline.coverage_course_pages g where g.read_status = 'read' and g.status = 'bound'
                                          and security.provider_in_focus_country_v1(g.provider_id) order by g.read_at desc nulls last limit 1));
  raise notice 's1557 post-check: chain %; time to admit %; read record md5 %', v, security.time_to_admit_v1(now() - interval '1 hour', 5),
    md5(pg_get_functiondef('public.svc_coverage_read_record(uuid, text, integer, text, text, text, text, jsonb)'::regprocedure));
end $post$;
