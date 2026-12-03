-- CF-247 s1587 (S1-Build, 3 Dec 2026). P0 INCIDENT 20261203-1014: database load controls and the intake-dates-apply registration, in one change.
-- Combines the compatible parts of Pilot #1892 (s1560) and #1893 (s1561), renumbered above the live head 20261213048000 (consolidated handover
-- 3 Dec 21:10, Part A1). #1892's command restore is not taken: main never carried it, and the live rule still holds the s1555 one-statement command
-- with an unregistered md5 (refused every minute since 10:26). This change registers that command's md5, which is what #1893 did after #1892.
-- Replaces: security.university_reread_process_v1() (live md5 cc2dd5b727916db4cef99e3d0146b63c): pages a run, not ten universities a run;
--           public.svc_coverage_read_next(integer) (in-place edit; live md5 2ac1114dd4a5da99d8ddb742f7d0c1be): a red database load holds the read;
--           the intake-dates-apply registration (call_md5 now matches its one-statement command).
-- Retires: marking every page of ten universities at once (the burst that preceded the incident); Pilot #1892 and #1893 (closed into this change).
--
-- The maintenance pause (window 2d8fc3ee) stays on: the re-read, page-read and admission jobs are switched off and this change turns none of them on.
-- Platform Admin 3 Dec 2026 11:05 (record accepted): one change with the proposed controls, prepared and not applied until the maintenance pause
-- (window 2d8fc3ee) ends.
--   1. Cap per run: the re-read processor marks at most reread.pages_per_run pages a run (default 200). A large university is taken across runs.
--   2. Staggered reads: each marked page gets its own read time, reread.reads_per_minute apart (default 30 a minute). The processor stops marking when
--      its queue reaches reread.max_queue_minutes ahead (default 60), so it never schedules hours of reads at once.
--   3. Red load skips: security.load_gate_v1 reads connections (share of max_connections), lock waits and long statements. The re-read processor and the
--      course page read queue skip a run when it is red and record it in pipeline.load_gate_holds; the next run tries again. Settings load_gate.*.
--   4. No rehearsals during bulk work: load_gate_v1('rehearsal') is also red while a re-read request is sending; the dry-run workflow checks it first
--      (scripts/ci/load-gate.sh) and does not run a rehearsal or a pull request dry run on red.
--   5. Re-spread: every course page due now (13,158 at 10:48, 7,976 of them from re-capture request 9b61be0f) gets a staggered read time at
--      reread.reads_per_minute: pages that were already due first, then the re-capture's pages in its highest-gap-first order. The request's queue
--      continues after them.
--   6. intake-dates-apply: the one-statement command (security.intake_dates_apply_run_v1, s1555) is registered with its md5, so the apply's result and
--      per-university report are kept in admission_rule_runs.
-- Rollback (in order):
--   update pipeline.platform_toolset_settings set value = to_jsonb(0) where toolset_key = 'pipeline' and key = 'load_gate.on';   -- gate always green
--   the previous security.university_reread_process_v1 and svc_coverage_read_next bodies are kept in pipeline.function_rollbacks (s1587 rows);
--   update pipeline.admission_rules set call_sql = <the 09:26 command>, call_md5 = md5(<the 09:26 command>) where rule_code = 'intake-dates-apply';
--   page read times set by the re-spread are not reversed (pages become due by their own time).
-- No new cron. Nothing dropped or deleted.

-- settings (Settings › Pipeline settings, section Load gate and re-capture)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, unit, min_value, max_value, sort, section, used_by, reason)
values
  ('pipeline', 'reread.pages_per_run', 'Re-capture: pages marked a run',
   'The most course pages a re-read request marks for reading in one run (every minute). A large university is taken across runs.',
   'number', to_jsonb(200), 'pages', 10, 2000, 1121, 'Load gate and re-capture', 'security.university_reread_process_v1 (s1587)', 'CF-247 s1587: P0 INCIDENT 20261203-1014'),
  ('pipeline', 'reread.reads_per_minute', 'Re-capture: page reads a minute',
   'Marked pages are given read times this far apart, so re-capture reads stay at or under this rate. Start low and raise it in steps while the load gate stays green.',
   'number', to_jsonb(30), 'pages a minute', 1, 300, 1122, 'Load gate and re-capture', 'security.university_reread_process_v1 and the s1587 re-spread', 'CF-247 s1587: start at 30 a minute (Platform Admin 11:05)'),
  ('pipeline', 'reread.max_queue_minutes', 'Re-capture: furthest ahead reads are scheduled',
   'A re-read request stops marking pages while its scheduled reads already reach this far ahead.',
   'number', to_jsonb(60), 'minutes', 10, 1440, 1123, 'Load gate and re-capture', 'security.university_reread_process_v1 (s1587)', 'CF-247 s1587'),
  ('pipeline', 'load_gate.on', 'Load gate: on',
   'On: the re-capture, the course page reads and hand-started rehearsals skip a run while the database load is red. Off: the gate is always green.',
   'number', to_jsonb(1), 'on/off', 0, 1, 1124, 'Load gate and re-capture', 'security.load_gate_v1 (s1587)', 'CF-247 s1587: P0 INCIDENT 20261203-1014'),
  ('pipeline', 'load_gate.max_connection_share', 'Load gate: connections in use, at most',
   'Red when open client connections are above this share of the database''s connection limit.',
   'number', to_jsonb(70), 'per cent', 10, 95, 1125, 'Load gate and re-capture', 'security.load_gate_v1 (s1587)', 'CF-247 s1587'),
  ('pipeline', 'load_gate.max_lock_waits', 'Load gate: sessions waiting on a lock, at most',
   'Red when more sessions than this are waiting on a lock.',
   'number', to_jsonb(5), 'sessions', 0, 100, 1126, 'Load gate and re-capture', 'security.load_gate_v1 (s1587)', 'CF-247 s1587'),
  ('pipeline', 'load_gate.long_statement_seconds', 'Load gate: a statement counts as long after',
   'A statement still running after this many seconds counts as long.',
   'number', to_jsonb(30), 'seconds', 5, 600, 1127, 'Load gate and re-capture', 'security.load_gate_v1 (s1587)', 'CF-247 s1587'),
  ('pipeline', 'load_gate.max_long_statements', 'Load gate: long statements, at most',
   'Red when more statements than this have been running longer than the long-statement time.',
   'number', to_jsonb(5), 'statements', 0, 100, 1128, 'Load gate and re-capture', 'security.load_gate_v1 (s1587)', 'CF-247 s1587')
on conflict do nothing;

create table if not exists pipeline.load_gate_holds (
  id bigserial primary key,
  at timestamptz not null default now(),
  job text not null,
  gate jsonb not null
);
create index if not exists load_gate_holds_at_idx on pipeline.load_gate_holds (at desc);
comment on table pipeline.load_gate_holds is 'CF-247 s1587: one row each time a job skipped a run because the database load gate was red (security.load_gate_v1), with the readings.';
revoke all on table pipeline.load_gate_holds from public, anon, authenticated;

create table if not exists pipeline.function_rollbacks (
  id bigserial primary key,
  change text not null,
  fn text not null,
  md5 text not null,
  definition text not null,
  saved_at timestamptz not null default now()
);
comment on table pipeline.function_rollbacks is 'CF-247 s1587: the definition a migration replaced, kept so the change can be rolled back by running it again.';
revoke all on table pipeline.function_rollbacks from public, anon, authenticated;

alter table pipeline.university_reread_requests add column if not exists next_slot_at timestamptz;
comment on column pipeline.university_reread_requests.next_slot_at is 'CF-247 s1587: the read time the request''s next marked page gets (reads stay reread.reads_per_minute apart).';

create or replace function security.load_gate_v1(p_for text default 'job') returns jsonb
language plpgsql volatile security definer set search_path = '' as $fn$
declare v_max int := current_setting('max_connections')::int; v_conn int; v_lock int; v_long int; v_bulk int := 0; v_reasons text[] := '{}';
        v_share numeric := security.pipeline_num_v1('load_gate.max_connection_share', 70);
        v_locks int := security.pipeline_num_v1('load_gate.max_lock_waits', 5)::int;
        v_long_s int := security.pipeline_num_v1('load_gate.long_statement_seconds', 30)::int;
        v_longs int := security.pipeline_num_v1('load_gate.max_long_statements', 5)::int;
begin
  if security.pipeline_num_v1('load_gate.on', 1) < 1 then return jsonb_build_object('green', true, 'off', true, 'for', p_for); end if;
  select count(*), count(*) filter (where a.wait_event_type = 'Lock'),
         count(*) filter (where a.state = 'active' and a.query_start < now() - make_interval(secs => v_long_s))
    into v_conn, v_lock, v_long
    from pg_stat_activity a where a.backend_type = 'client backend' and a.pid <> pg_backend_pid();
  if v_conn * 100.0 / greatest(v_max, 1) > v_share then v_reasons := v_reasons || format('connections %s of %s', v_conn, v_max); end if;
  if v_lock > v_locks then v_reasons := v_reasons || format('%s sessions waiting on a lock', v_lock); end if;
  if v_long > v_longs then v_reasons := v_reasons || format('%s statements running over %s s', v_long, v_long_s); end if;
  if p_for = 'rehearsal' then
    -- s1587: a request is bulk work only while its job runs (paused by the maintenance window, it reads nothing)
    select count(*) into v_bulk from pipeline.university_reread_requests q where q.status in ('waiting', 'sending')
       and exists (select 1 from cron.job c where c.jobname = 'university-reread-requests' and c.active);
    if v_bulk > 0 then v_reasons := v_reasons || format('%s bulk re-capture request(s) running', v_bulk); end if;
  end if;
  return jsonb_build_object('green', cardinality(v_reasons) = 0, 'reasons', to_jsonb(v_reasons), 'for', p_for, 'connections', v_conn, 'max_connections', v_max,
                            'lock_waits', v_lock, 'long_statements', v_long, 'bulk_requests', v_bulk, 'at', now());
end $fn$;
revoke all on function security.load_gate_v1(text) from public, anon, authenticated;
comment on function security.load_gate_v1(text) is 'CF-247 s1587: database load gate (connections, lock waits, long statements; for rehearsals also a running bulk re-capture). Green or red with reasons; settings load_gate.*.';

-- keep what is replaced, then replace the re-read processor (guarded)
do $pre$
declare d text := pg_get_functiondef('security.university_reread_process_v1()'::regprocedure);
        e text := pg_get_functiondef('public.svc_coverage_read_next(integer)'::regprocedure);
begin
  if position('s1587' in d) = 0 then
    if md5(d) <> 'cc2dd5b727916db4cef99e3d0146b63c' then raise exception 's1587 pre-check: university_reread_process_v1 is not the expected definition (md5 %)', md5(d); end if;
    insert into pipeline.function_rollbacks(change, fn, md5, definition) values ('s1587', 'security.university_reread_process_v1()', md5(d), d);
  end if;
  if position('s1587' in e) = 0 then
    if md5(e) <> '2ac1114dd4a5da99d8ddb742f7d0c1be' then raise exception 's1587 pre-check: svc_coverage_read_next is not the expected definition (md5 %)', md5(e); end if;
    insert into pipeline.function_rollbacks(change, fn, md5, definition) values ('s1587', 'public.svc_coverage_read_next(integer)', md5(e), e);
  end if;
end $pre$;

create or replace function security.university_reread_process_v1() returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare r record; v_gate jsonb; v_u uuid; v_n int; v_req int; v_pages int := 0; v_cent int := 0; v_k int; v_done uuid[] := '{}';
        v_cap int := greatest(1, security.pipeline_num_v1('reread.pages_per_run', 200)::int);
        v_rate numeric := greatest(1, security.pipeline_num_v1('reread.reads_per_minute', 30));
        v_ahead int := greatest(1, security.pipeline_num_v1('reread.max_queue_minutes', 60)::int);
        v_left int; v_slot timestamptz; v_tag text;
begin
  -- s1587 (P0 INCIDENT 20261203-1014): a red database load holds the run (recorded); the next run tries again
  v_gate := security.load_gate_v1('reread');
  if not coalesce((v_gate->>'green')::boolean, false) then
    insert into pipeline.load_gate_holds(job, gate) values ('university-reread-requests', v_gate);
    return jsonb_build_object('held', 'load_gate', 'gate', v_gate);
  end if;
  select * into r from pipeline.university_reread_requests q where q.status in ('waiting', 'sending') order by q.requested_at limit 1 for update skip locked;
  if r.id is null then return jsonb_build_object('requests', 0); end if;
  v_slot := greatest(now(), coalesce(r.next_slot_at, now()));
  if v_slot > now() + make_interval(mins => v_ahead) then
    return jsonb_build_object('request_id', r.id, 'held', 'queue_full', 'next_slot_at', v_slot);
  end if;
  v_left := v_cap; v_tag := ' [req ' || r.id::text || ']';
  begin
    for v_u in select t.x from unnest(r.provider_ids) with ordinality t(x, o) where t.x <> all (r.done_ids) order by t.o loop
      v_req := v_left;
      -- s1587: at most the run's remaining pages of this university, each with its own read time reread.reads_per_minute apart
      with pg as (
        select p.provider_id, p.course_id, p.url from security.university_reread_pages_v1(array[v_u], r.which) p
         where not exists (select 1 from pipeline.page_link_repairs l where l.course_id = p.course_id and l.at >= r.requested_at and l.reason like '%' || v_tag)
         order by p.course_id limit v_req),
      num as (select pg.*, row_number() over (order by pg.course_id) rn from pg),
      rep as (insert into pipeline.page_link_repairs(course_id, provider_id, old_url, new_url, reason)
              select n.course_id, n.provider_id, n.url, n.url, 'read again by a Platform Admin (' || left(r.reason, 300) || ')' || v_tag from num n returning 1),
      upd as (update pipeline.coverage_course_pages g set status = 'bound', read_attempts = 0, leased_until = null,
                     next_read_at = v_slot + make_interval(secs => ((n.rn - 1) * 60.0 / v_rate)::double precision)
                from num n where g.course_id = n.course_id returning 1)
      select (select count(*) from upd) into v_n;
      v_pages := v_pages + v_n; v_left := v_left - v_n;
      v_slot := v_slot + make_interval(secs => (v_n * 60.0 / v_rate)::double precision);
      if v_n < v_req then  -- every page of this university is marked
        v_done := v_done || v_u;
        if r.central then
          update pipeline.provider_fact_sources fs set status = 'found', attempts = 0, updated_at = now() where fs.provider_id = v_u and fs.kind in ('english_policy', 'intake_calendar');
          get diagnostics v_k = row_count; v_cent := v_cent + v_k;
        end if;
      end if;
      exit when v_left <= 0;
    end loop;
    update pipeline.university_reread_requests
       set done_ids = done_ids || v_done, pages = pages + v_pages, central_pages = central_pages + v_cent, next_slot_at = v_slot,
           status = case when cardinality(done_ids || v_done) >= cardinality(provider_ids) then 'sent' else 'sending' end,
           finished_at = case when cardinality(done_ids || v_done) >= cardinality(provider_ids) then now() end
     where id = r.id;
  exception when others then
    update pipeline.university_reread_requests set status = 'failed', last_error = left(sqlerrm, 300), finished_at = now() where id = r.id;
    return jsonb_build_object('request_id', r.id, 'error', left(sqlerrm, 200));
  end;
  return jsonb_build_object('request_id', r.id, 'pages', v_pages, 'universities_done', cardinality(v_done), 'next_slot_at', v_slot, 'gate', v_gate);
end $fn$;
comment on function security.university_reread_process_v1() is 'CF-247 s1587: re-read requests, at most reread.pages_per_run pages a run, read times reread.reads_per_minute apart, held while the load gate is red or the queue is reread.max_queue_minutes ahead.';

-- the course page read queue holds a run while the load is red
do $ed$
declare d text := pg_get_functiondef('public.svc_coverage_read_next(integer)'::regprocedure);
        o text := $o$  if current_user<>'postgres' and coalesce(auth.role(),'')<>'service_role' then raise exception 'service_role required'; end if;
  with due as ($o$;
        n text := $n$  if current_user<>'postgres' and coalesce(auth.role(),'')<>'service_role' then raise exception 'service_role required'; end if;
  -- s1587 (P0 INCIDENT 20261203-1014): a red database load holds the read (recorded); the next run tries again
  v := security.load_gate_v1('read');
  if not coalesce((v->>'green')::boolean, false) then
    insert into pipeline.load_gate_holds(job, gate) values ('course-page-read', v);
    return '[]'::jsonb;
  end if;
  with due as ($n$;
begin
  if position('s1587' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1587: the read queue fragment does not occur exactly once'; end if;
  execute replace(d, o, n);
end $ed$;

-- re-spread every page due now: pages already due first, then re-capture request 9b61be0f's pages in its highest-gap-first order
with req as (select q.id, q.provider_ids, q.requested_at from pipeline.university_reread_requests q where q.id = '9b61be0f-3ac4-490c-8230-69343c48208a'),
due as (
  select g.course_id,
         exists (select 1 from pipeline.page_link_repairs l, req where l.course_id = g.course_id and l.at >= req.requested_at
                    and l.reason like 'read again by a Platform Admin (Platform Admin 3 Dec 2026 09:39%') recap,
         array_position((select req.provider_ids from req), g.provider_id) upos
    from pipeline.coverage_course_pages g
   where g.status in ('bound', 'ambiguous') and coalesce(g.next_read_at, now()) <= now() and g.read_attempts < 3
     and coalesce(g.leased_until, '-infinity') < now()),
num as (select d.course_id, row_number() over (order by d.recap, d.upos nulls first, d.course_id) rn from due d),
upd as (update pipeline.coverage_course_pages g
           set next_read_at = now() + make_interval(secs => ((n.rn - 1) * 60.0 / greatest(1, security.pipeline_num_v1('reread.reads_per_minute', 30)))::double precision)
          from num n where g.course_id = n.course_id returning 1)
update pipeline.university_reread_requests q
   set next_slot_at = now() + make_interval(secs => ((select count(*) from upd) * 60.0 / greatest(1, security.pipeline_num_v1('reread.reads_per_minute', 30)))::double precision)
 where q.id = '9b61be0f-3ac4-490c-8230-69343c48208a';

-- intake-dates-apply: the live one-statement command (s1555) is registered with its md5
update pipeline.admission_rules
   set call_md5 = md5($c$select security.intake_dates_apply_run_v1(security.pipeline_num_v1('batch.intake_dates_apply', 200)::int)$c$),
       last_error = null, updated_at = now()
 where rule_code = 'intake-dates-apply'
   and call_sql = $c$select security.intake_dates_apply_run_v1(security.pipeline_num_v1('batch.intake_dates_apply', 200)::int)$c$;

do $post$
begin
  if position('s1587' in pg_get_functiondef('security.university_reread_process_v1()'::regprocedure)) = 0
     or position('s1587' in pg_get_functiondef('public.svc_coverage_read_next(integer)'::regprocedure)) = 0 then
    raise exception 's1587 post-check: a function change is missing';
  end if;
  if (select count(*) from pipeline.function_rollbacks where change = 's1587') < 2 then raise exception 's1587 post-check: the rollback definitions are not kept'; end if;
  if not exists (select 1 from pipeline.admission_rules where rule_code = 'intake-dates-apply' and call_md5 = md5(call_sql)
                    and call_sql like 'select security.intake_dates_apply_run_v1(%') then
    raise exception 's1587 post-check: intake-dates-apply is not registered with the one-statement command';
  end if;
  if (select count(*) from pipeline.coverage_course_pages g where g.status in ('bound', 'ambiguous') and coalesce(g.next_read_at, now()) <= now()
        and g.read_attempts < 3 and coalesce(g.leased_until, '-infinity') < now()) > 1 then
    raise exception 's1587 post-check: pages are still due at once after the re-spread';
  end if;
  raise notice 's1587 post-check: gate %; re-capture next slot %', security.load_gate_v1('job'),
    (select next_slot_at from pipeline.university_reread_requests where id = '9b61be0f-3ac4-490c-8230-69343c48208a');
end $post$;
