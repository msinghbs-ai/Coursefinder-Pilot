-- CF-247 s1941: Engine-C23-Recovery (C2 dispatcher protection; bounded, checkpointed and resumable C23 read-back checks).
-- Approval (RULE 0.1): Platform Admin, 13 Dec 2026, APPROVAL 2 by name "Engine-C23-Recovery", relayed by SS-Programme-Control and pasted in the
--   S1-Build chat at 13:47 AEDT (items 1 to 14). Design and measurements: claude/mailbox/s1-build-admission.md 13 Dec 13:50.
-- Root cause (measured live 13 Dec, read-only): security.d74_c23_record_v1 checked up to d74.c23_batches_per_run (1,000) batches in ONE call with no
--   time check, so a statement timeout rolled back every batch of the run: 0 of 745 batches ever committed. A batch's cost is its consumer read-backs:
--   for each admitted fee or intake row, security.fee_readback_v2 / security.intake_readback_v1 read public.website_v3_course (about 1.4 s) and
--   public.zoho_v3_course (about 1.2 s; it reads website_v3 again), both through public.website_v2_course's identifier lookup; the same course is
--   read again for every row of that course. One batch costs 0.06 s (English) to over a minute (48 fee rows: 60.7 s). 10 of the 11 lane A failures
--   after the 12:12 pause were this stack. The same shape (expensive items looped in one scheduler call with no clock) was the brain's (s1940).
-- What changes (generic engine; no university, course, URL, code, word list or amount in this file):
--   1. C2: security.run_remaining_seconds_v1() is what the statement limit leaves of the current call (statement_timeout minus the time since
--      statement_timestamp(); a COMMIT inside the scheduler procedure does not restart the limit, which is why lane A runs fail at 120 s in all).
--      Both scheduler procedures also defer a target whose estimate does not fit that remaining time less rollup.timeout_margin_seconds.
--   2. security.c23_record_v2() replaces security.d74_c23_record_v1 as rollup target d74-c23-receipts. It stops at its own budget
--      (d74.c23_budget_seconds, never past the remaining time less the margin), at d74.c23_rows_per_run rows and d74.c23_batches_per_run batches.
--      Each admitted row's read-back is checkpointed in pipeline.c23_row_checks as it is made (committed with the run, at the scheduler's own commit
--      after the target); a batch's C23 receipt (pipeline.d74_c23_receipts, unchanged shape) is written only when every row has a current check,
--      so an incomplete batch cannot pass. Big batches progress across runs and rotate behind batches not yet visited (pipeline.c23_batch_progress).
--      A course is read once per run for all its rows (same code, same run). A re-evaluation re-checks only rows not showing.
--   3. Each row runs in its own subtransaction: a row cut off by the statement limit (query_canceled) rolls back alone and the run takes nothing more;
--      rows before it commit with the run. Overlapping runners: the same transaction lock as v1 ('d74-c23-record'); the second returns busy.
--   4. pipeline.c23_runs records every run (rows checked, batches recorded, passed, failed, deferred, stop reason, ms); security.c23_progress_v1()
--      gives remaining batches and rows, committed, passed, failed, rows and batches in the last hour, oldest backlog age and estimated clearance;
--      public.admin_d74_c23_v1 adds it as 'progress' (additive). security.mdg_cycle_c23_readback_v1 reads each course once (same rows, same classes).
--   No function named security.d74_% is created or changed: the D74 build key does not move. security.d74_c23_record_v1 and d74_batch_c23_v1 are
--   kept (retiring). No consumer API object is changed. No cron job is added (the target exists). Nothing is dropped or deleted.
-- Replaces: security.rollup_tick_v1 (prosrc md5 fa1fbdb68dc5b823adfdf131382848eb), security.rollup_tick_group_v1(text) (3bc794a3fb8a4ac3cb4080fc8dec98c4),
--   public.admin_d74_c23_v1(uuid) (4873bfcf1a7eb44daae3f70634a28716), security.mdg_cycle_c23_readback_v1(uuid) (1f42255bd794a69c5e7cc2d4af83985f);
--   rollup target d74-c23-receipts calls security.c23_record_v2() instead of security.d74_c23_record_v1(), every 2 minutes in lane B (was every
--   10 minutes in lane A), so the drain does not add to lane A's 60-second acceptance window.
-- Retires: security.d74_c23_record_v1() (066af260c7193ab619e8448d53f46df6) and security.d74_batch_c23_v1(uuid) (b240ba6d157257b535ebd448ac9ffa78),
--   no longer called by the schedule; kept unchanged (renaming or dropping them would move the D74 build key); dropped later by a paste file.

do $guard$
declare v text;
begin
  select md5(prosrc) into v from pg_proc where oid = 'security.rollup_tick_v1()'::regprocedure;
  if v is distinct from 'fa1fbdb68dc5b823adfdf131382848eb' then raise exception 's1941: security.rollup_tick_v1 is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.rollup_tick_group_v1(text)'::regprocedure;
  if v is distinct from '3bc794a3fb8a4ac3cb4080fc8dec98c4' then raise exception 's1941: security.rollup_tick_group_v1 is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'public.admin_d74_c23_v1(uuid)'::regprocedure;
  if v is distinct from '4873bfcf1a7eb44daae3f70634a28716' then raise exception 's1941: public.admin_d74_c23_v1 is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.mdg_cycle_c23_readback_v1(uuid)'::regprocedure;
  if v is distinct from '1f42255bd794a69c5e7cc2d4af83985f' then raise exception 's1941: security.mdg_cycle_c23_readback_v1 is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.d74_batch_c23_v1(uuid)'::regprocedure;
  if v is distinct from 'b240ba6d157257b535ebd448ac9ffa78' then raise exception 's1941: security.d74_batch_c23_v1 is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.fee_readback_v2(uuid)'::regprocedure;
  if v is distinct from '43b51bbbbc774483b0e305416ffc98ad' then raise exception 's1941: security.fee_readback_v2 is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.intake_readback_v1(uuid)'::regprocedure;
  if v is distinct from '09044fb7a009118ff70cd126b5848771' then raise exception 's1941: security.intake_readback_v1 is not the reviewed body (%)', v; end if;
end $guard$;

-- 1. settings (G2)
insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values
 ('pipeline', 'rollup.timeout_margin_seconds', 'Scheduler: margin before the statement limit',
  'A scheduler tick does not start a further target whose expected time does not fit what the statement limit leaves of the tick, less this margin; budget-aware targets stop this many seconds before the limit.',
  'number', to_jsonb(10), 2, 60, 'seconds', 'Scheduler', 'security.rollup_tick_v1; security.rollup_tick_group_v1; security.c23_record_v2', 4001, 'CF-247 s1941 Engine-C23-Recovery (Platform Admin APPROVAL 2, 13 Dec 2026)'),
 ('pipeline', 'd74.c23_budget_seconds', 'C23 checks: time budget a run',
  'security.c23_record_v2 takes no further row once its run has used this many seconds (never past what the statement limit leaves, less the margin). Rows not reached wait for the next run, with every finished row kept.',
  'number', to_jsonb(20), 2, 90, 'seconds', 'D74 checks', 'rollup target d74-c23-receipts; security.c23_record_v2', 4002, 'CF-247 s1941 Engine-C23-Recovery (Platform Admin APPROVAL 2, 13 Dec 2026)'),
 ('pipeline', 'd74.c23_rows_per_run', 'C23 checks: rows a run',
  'The most admitted rows whose consumer read-back security.c23_record_v2 checks in one run (row-level limit; d74.c23_batches_per_run is the batch-level limit).',
  'number', to_jsonb(400), 1, 5000, 'rows', 'D74 checks', 'rollup target d74-c23-receipts; security.c23_record_v2', 4003, 'CF-247 s1941 Engine-C23-Recovery (Platform Admin APPROVAL 2, 13 Dec 2026)')
on conflict do nothing;

-- 2. checkpoints, rotation and run records
create table if not exists pipeline.c23_row_checks (
  batch_id uuid not null,
  receipt_id bigint not null,
  row_id uuid,
  course_id uuid,
  field text not null,
  read_back text not null,
  reason text,
  checked_at timestamptz not null default now(),
  run_id bigint,
  primary key (batch_id, receipt_id)
);
comment on table pipeline.c23_row_checks is 'CF-247 s1941: the C23 consumer read-back of each admitted D74 row (one row per batch and receipt): showing, not_showing (with reason), not_admitted, or the write outcome for fields without a consumer read-back. Written by security.c23_record_v2 as each row is checked, so the work of a run is kept across runs; a batch''s C23 receipt is written only when all its rows have a current check. Never read by the consumer API.';
alter table pipeline.c23_row_checks enable row level security;
revoke all on table pipeline.c23_row_checks from public, anon, authenticated;

create table if not exists pipeline.c23_batch_progress (
  batch_id uuid primary key,
  rows_total integer not null default 0,
  rows_checked integer not null default 0,
  visits integer not null default 0,
  last_progress_at timestamptz,
  completed_at timestamptz
);
comment on table pipeline.c23_batch_progress is 'CF-247 s1941: progress of each D74 batch through its C23 checks: rows total and checked, visits, last progress and completion. Batches not yet visited come before partly checked ones, so a large batch cannot hold the others. Written by security.c23_record_v2. Never read by the consumer API.';
alter table pipeline.c23_batch_progress enable row level security;
revoke all on table pipeline.c23_batch_progress from public, anon, authenticated;

create table if not exists pipeline.c23_runs (
  id bigserial primary key,
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  budget_ms integer,
  rows_checked integer not null default 0,
  courses_read integer not null default 0,
  batches_recorded integer not null default 0,
  batches_passed integer not null default 0,
  batches_failed integer not null default 0,
  batches_deferred integer not null default 0,
  stop_reason text,
  ms integer
);
comment on table pipeline.c23_runs is 'CF-247 s1941: one row per run of security.c23_record_v2: budget, rows checked, consumer courses read, batch receipts recorded (passed and failed), batches left part-checked, why the run stopped and how long it took. Source of the throughput and clearance figures of security.c23_progress_v1. Never read by the consumer API.';
alter table pipeline.c23_runs enable row level security;
revoke all on table pipeline.c23_runs from public, anon, authenticated;

-- 3. C2: what the statement limit leaves of the current call
create or replace function security.run_remaining_seconds_v1()
returns numeric language sql stable set search_path to '' as $f$
  select case when s.setting::numeric > 0
              then s.setting::numeric / 1000.0 - extract(epoch from clock_timestamp() - statement_timestamp()) end
    from pg_catalog.pg_settings s where s.name = 'statement_timeout'
$f$;
revoke all on function security.run_remaining_seconds_v1() from public, anon, authenticated;
comment on function security.run_remaining_seconds_v1() is 'CF-247 s1941 (C2): the seconds the statement limit leaves of the current top-level call (statement_timeout less the time since statement_timestamp()); null when there is no limit. Inside the scheduler procedures a COMMIT does not restart the limit, so this is the time left for the whole tick.';

-- C2 in both scheduler procedures: a further target starts only when its estimate fits what the statement limit leaves
do $edit$
declare v_def text := pg_get_functiondef('security.rollup_tick_v1()'::regprocedure); v_old text; v_new text;
begin
  v_old := $e$        v_r record; v_el numeric; v_n int := 0;
$e$; v_new := $e$        v_r record; v_el numeric; v_n int := 0;
        v_left numeric; v_guard numeric;  -- CF-247 s1941 (C2)
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1941: edit 1 of security.rollup_tick_v1() not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$  v_protect := security.pipeline_num_v1('rollup.protected_priority_max', 5)::int;
$e$; v_new := $e$  v_protect := security.pipeline_num_v1('rollup.protected_priority_max', 5)::int;
  v_guard := security.pipeline_num_v1('rollup.timeout_margin_seconds', 10);  -- CF-247 s1941 (C2)
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1941: edit 2 of security.rollup_tick_v1() not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$    if v_n > 0 and (v_el > v_budget or v_el + v_r.exp_ms / 1000.0 > v_finish) then
$e$; v_new := $e$    v_left := security.run_remaining_seconds_v1();  -- CF-247 s1941 (C2): what the statement limit leaves of this call (a COMMIT does not restart it)
    if v_n > 0 and (v_el > v_budget or v_el + v_r.exp_ms / 1000.0 > v_finish
                    or (v_left is not null and v_left - v_guard < v_r.exp_ms / 1000.0)) then
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1941: edit 3 of security.rollup_tick_v1() not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end $edit$;
do $edit$
declare v_def text := pg_get_functiondef('security.rollup_tick_group_v1(text)'::regprocedure); v_old text; v_new text;
begin
  v_old := $e$        v_r record; v_el numeric; v_n int := 0;
$e$; v_new := $e$        v_r record; v_el numeric; v_n int := 0;
        v_left numeric; v_guard numeric;  -- CF-247 s1941 (C2)
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1941: edit 1 of security.rollup_tick_group_v1(text) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$  v_protect := security.pipeline_num_v1('rollup.protected_priority_max', 5)::int;
$e$; v_new := $e$  v_protect := security.pipeline_num_v1('rollup.protected_priority_max', 5)::int;
  v_guard := security.pipeline_num_v1('rollup.timeout_margin_seconds', 10);  -- CF-247 s1941 (C2)
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1941: edit 2 of security.rollup_tick_group_v1(text) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$    if v_n > 0 and (v_el > v_budget or v_el + v_r.exp_ms / 1000.0 > v_finish) then
$e$; v_new := $e$    v_left := security.run_remaining_seconds_v1();  -- CF-247 s1941 (C2): what the statement limit leaves of this call (a COMMIT does not restart it)
    if v_n > 0 and (v_el > v_budget or v_el + v_r.exp_ms / 1000.0 > v_finish
                    or (v_left is not null and v_left - v_guard < v_r.exp_ms / 1000.0)) then
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1941: edit 3 of security.rollup_tick_group_v1(text) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end $edit$;

-- 4. one row's consumer read-back from given Website v3 and Zoho v3 payloads: the same rules as security.fee_readback_v2 and
--    security.intake_readback_v1 (equality checked in the rehearsal), so a course read once serves all its rows
create or replace function security.c23_row_readback_v1(p_field text, p_row uuid, p_web jsonb, p_zoho jsonb)
returns jsonb language plpgsql stable security definer set search_path to '' as $f$
declare f catalogue.course_fees%rowtype; i catalogue.course_intakes%rowtype; v_web boolean; v_zoho boolean;
begin
  if p_field = 'fees' then
    select * into f from catalogue.course_fees x where x.id = p_row;
    if f.id is null then return jsonb_build_object('class', 'not_admitted', 'reason', 'no_row'); end if;
    if f.status is distinct from 'active' then return jsonb_build_object('class', 'not_admitted', 'reason', 'held_' || coalesce(f.status, 'unknown')); end if;
    if not exists (select from catalogue.courses c where c.id = f.course_id and c.course_code is not null) then
      return jsonb_build_object('class', 'not_showing', 'reason', 'no_course_code'); end if;
    v_web := exists (select 1 from jsonb_array_elements(case when jsonb_typeof(p_web #> '{item,tuition_history}') = 'array' then p_web #> '{item,tuition_history}' else '[]'::jsonb end
                                                        || case when jsonb_typeof(p_web #> '{item,tuition}') = 'object' then jsonb_build_array(p_web #> '{item,tuition}') else '[]'::jsonb end) t
                      where (t->>'year')::int = f.fee_year and ((t->>'amount')::numeric = f.amount or (t->>'annual_amount')::numeric = f.amount));
    v_zoho := exists (select 1 from jsonb_array_elements(case when jsonb_typeof(p_zoho #> '{item,tuition_history}') = 'array' then p_zoho #> '{item,tuition_history}' else '[]'::jsonb end
                                                        || case when jsonb_typeof(p_zoho #> '{item,tuition}') = 'object' then jsonb_build_array(p_zoho #> '{item,tuition}') else '[]'::jsonb end) t
                      where (t->>'year')::int = f.fee_year and ((t->>'amount')::numeric = f.amount or (t->>'annual_amount')::numeric = f.amount));
    if v_web and v_zoho then return jsonb_build_object('class', 'showing'); end if;
    return jsonb_build_object('class', 'not_showing',
      'reason', case when jsonb_typeof(p_web->'item') is distinct from 'object' and jsonb_typeof(p_zoho->'item') is distinct from 'object' then 'course_not_served'
                     when not v_web and not v_zoho then 'neither_consumer'
                     when not v_web then 'website_v3_missing' else 'zoho_v3_missing' end);
  end if;
  -- intakes and deadline rows (security.intake_readback_v1)
  select * into i from catalogue.course_intakes x where x.id = p_row;
  if i.id is null or i.status is distinct from 'active' then return jsonb_build_object('class', 'not_admitted'); end if;
  v_web := exists (select 1 from jsonb_array_elements(case when jsonb_typeof(p_web #> '{item,intakes}') = 'array' then p_web #> '{item,intakes}' else '[]'::jsonb end) t
                    where t->>'start_date' = i.start_date::text);
  v_zoho := exists (select 1 from jsonb_array_elements(case when jsonb_typeof(p_zoho #> '{item,intakes}') = 'array' then p_zoho #> '{item,intakes}' else '[]'::jsonb end) t
                     where t->>'start_date' = i.start_date::text);
  if v_web and v_zoho then return jsonb_build_object('class', 'showing'); end if;
  return jsonb_build_object('class', 'not_showing', 'reason', case when not v_web and not v_zoho then 'neither_consumer' when not v_web then 'website_v3_missing' else 'zoho_v3_missing' end);
end $f$;
revoke all on function security.c23_row_readback_v1(text, uuid, jsonb, jsonb) from public, anon, authenticated;
comment on function security.c23_row_readback_v1(text, uuid, jsonb, jsonb) is 'CF-247 s1941: the consumer read-back of one admitted fee row (rules of security.fee_readback_v2) or intake row (security.intake_readback_v1) from Website v3 and Zoho v3 payloads read once for the course.';

-- the course's two consumer payloads, read as the original read-backs read them (a failure is null)
create or replace function security.c23_course_payloads_v1(p_code text)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare w jsonb; z jsonb;
begin
  begin w := public.website_v3_course(p_code, 'IN'); exception when query_canceled then raise; when others then w := null; end;
  begin z := public.zoho_v3_course(p_code); exception when query_canceled then raise; when others then z := null; end;
  return jsonb_build_object('w', w, 'z', z);
end $f$;
revoke all on function security.c23_course_payloads_v1(text) from public, anon, authenticated;
comment on function security.c23_course_payloads_v1(text) is 'CF-247 s1941: public.website_v3_course(code, ''IN'') and public.zoho_v3_course(code) for one course, read once for all its rows (an error is null, as in the original read-backs).';

-- 5. a batch's C23 result from its row checks (parts a to c as security.d74_batch_c23_v1; part d from pipeline.c23_row_checks)
do $edit$
declare v_def text := pg_get_functiondef('security.d74_batch_c23_v1(uuid)'::regprocedure); v_s int; v_e int; v_anchor text; v_end text;
begin
  if (length(v_def) - length(replace(v_def, 'security.d74_batch_c23_v1(', ''))) / length('security.d74_batch_c23_v1(') <> 1 then
    raise exception 's1941: the D74 batch check name is not found once'; end if;
  v_def := replace(v_def, 'security.d74_batch_c23_v1(', 'security.c23_batch_check_v2(');
  v_anchor := 'cross join lateral (select case when b.field = ''fees'' then security.fee_readback_v2(';
  v_end := ' end v) rb';
  if (length(v_def) - length(replace(v_def, v_anchor, ''))) / length(v_anchor) <> 1 then raise exception 's1941: part (d) read-back not found once'; end if;
  if (length(v_def) - length(replace(v_def, v_end, ''))) / length(v_end) <> 1 then raise exception 's1941: part (d) end not found once'; end if;
  v_s := position(v_anchor in v_def); v_e := position(v_end in v_def) + length(v_end);
  if v_e <= v_s then raise exception 's1941: part (d) bounds'; end if;
  v_def := substr(v_def, 1, v_s - 1)
    || 'left join pipeline.c23_row_checks k on k.batch_id = d3.batch_id and k.receipt_id = d3.receipt_id  -- CF-247 s1941: the row''s checkpointed read-back'
    || chr(10) || '            cross join lateral (select case when k.receipt_id is null then null else jsonb_build_object(''class'', k.read_back, ''reason'', k.reason) end v) rb'
    || substr(v_def, v_e);
  execute v_def;
end $edit$;
revoke all on function security.c23_batch_check_v2(uuid) from public, anon, authenticated;
comment on function security.c23_batch_check_v2(uuid) is 'CF-247 s1941: one D74 batch''s C23 result: (a) a complete reader-job receipt, (b) an outcome for every row judged, (c) an acknowledged refresh per admitted course, as security.d74_batch_c23_v1; (d) each admitted row''s consumer read-back from pipeline.c23_row_checks. all_pass also needs the batch done or stopped.';

-- 6. the bounded, checkpointed run
create or replace function security.c23_record_v2(p_rows_max integer default null, p_budget_seconds numeric default null)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare
  t0 timestamptz := clock_timestamp();
  v_margin numeric := security.pipeline_num_v1('rollup.timeout_margin_seconds', 10);
  v_budget numeric := coalesce(p_budget_seconds, security.pipeline_num_v1('d74.c23_budget_seconds', 20));
  v_rows_max integer := coalesce(p_rows_max, security.pipeline_num_v1('d74.c23_rows_per_run', 400)::integer);
  v_left numeric := security.run_remaining_seconds_v1();
  v_deadline timestamptz;
  v_run bigint;
  b record; r record; v jsonb; v_cache jsonb := '{}'::jsonb; v_code text; v_payload jsonb; v_rb jsonb;
  v_rows integer := 0; v_courses integer := 0; v_rec integer := 0; v_pass integer := 0; v_fail integer := 0; v_def integer := 0;
  v_stop text := 'queue_empty'; v_total integer; v_done integer; v_capped boolean := false; v_halt boolean := false;
begin
  v_deadline := t0 + make_interval(secs => greatest(least(v_budget, coalesce(v_left - v_margin, v_budget)), 0));
  if not pg_try_advisory_xact_lock(hashtext('d74-c23-record')) then return jsonb_build_object('busy', true); end if;  -- fixed: one runner (the v1 lock)
  insert into pipeline.c23_runs(budget_ms) values (round(extract(epoch from v_deadline - t0) * 1000)) returning id into v_run;
  for b in
    select x.id, x.field, x.state, x.created_at, (c.batch_id is null) is_new, c.recorded_at last_eval, p.last_progress_at
      from pipeline.d74_field_batches x
      left join pipeline.d74_c23_receipts c on c.batch_id = x.id
      left join pipeline.c23_batch_progress p on p.batch_id = x.id
     where x.state in ('done', 'stopped')
       and exists (select from pipeline.d74_row_dispositions d where d.batch_id = x.id and d.receipt_id is not null)
       and (c.batch_id is null
            or (not c.all_pass and coalesce(x.completed_at, x.created_at)
                  > now() - make_interval(hours => security.pipeline_num_v1('d74.c23_recheck_hours', 48)::integer)))
     order by (c.batch_id is null) desc, (p.last_progress_at is null) desc, p.last_progress_at, c.recorded_at nulls first, x.created_at
     limit security.pipeline_num_v1('d74.c23_batches_per_run', 50)::integer
  loop
    if clock_timestamp() >= v_deadline then v_stop := 'budget'; exit; end if;
    if v_rows >= v_rows_max then v_stop := 'rows_per_run'; exit; end if;
    -- rows of this batch that still need a check: never checked, or not showing and not checked since the batch's last evaluation
    for r in
      select d.receipt_id, (e.detail->>'row_id')::uuid row_id, d.course_id
        from pipeline.d74_row_dispositions d join pipeline.admin_control_events e on e.id = d.receipt_id
       where d.batch_id = b.id and d.receipt_id is not null and coalesce(e.detail->>'row_id', '') ~ '^[0-9a-f-]{36}$'
         and not exists (select from pipeline.c23_row_checks k where k.batch_id = b.id and k.receipt_id = d.receipt_id
                           and (k.read_back = 'showing' or b.last_eval is null or k.checked_at >= b.last_eval))
       order by d.course_id, d.receipt_id
    loop
      if clock_timestamp() >= v_deadline then v_stop := 'budget'; v_halt := true; exit; end if;
      if v_rows >= v_rows_max then v_stop := 'rows_per_run'; v_halt := true; exit; end if;
      begin  -- each row in its own subtransaction
        if b.field = 'fees' or b.field in ('intakes', 'deadline') then
          if b.field = 'fees' then
            select c.course_code into v_code from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id where f.id = r.row_id;
          else
            select c.course_code into v_code from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id where i.id = r.row_id;
          end if;
          if v_code is not null and not (v_cache ? v_code) then
            v_cache := v_cache || jsonb_build_object(v_code, security.c23_course_payloads_v1(v_code));
            v_courses := v_courses + 1;
          end if;
          v_payload := case when v_code is null then jsonb_build_object('w', null, 'z', null) else v_cache -> v_code end;
          v_rb := security.c23_row_readback_v1(case when b.field = 'fees' then 'fees' else 'intakes' end, r.row_id, v_payload -> 'w', v_payload -> 'z');
        else
          select jsonb_build_object('class', case when o.state in ('valid', 'recovered') then 'showing' else coalesce(o.state, 'not_validated') end, 'reason', o.reason)
            into v_rb from (select 1) one left join lateral (select x.state, x.reason from pipeline.pilot_write_outcomes x where x.receipt_event_id = r.receipt_id order by x.id desc limit 1) o on true;
        end if;
        insert into pipeline.c23_row_checks as k (batch_id, receipt_id, row_id, course_id, field, read_back, reason, checked_at, run_id)
        values (b.id, r.receipt_id, r.row_id, r.course_id, b.field, coalesce(v_rb->>'class', '?'), v_rb->>'reason', clock_timestamp(), v_run)
        on conflict (batch_id, receipt_id) do update set read_back = excluded.read_back, reason = excluded.reason, checked_at = excluded.checked_at,
          run_id = excluded.run_id, row_id = excluded.row_id, course_id = excluded.course_id;
        v_rows := v_rows + 1;
      exception when query_canceled then
        v_capped := true;  -- the statement limit was reached inside this row: its work is rolled back; the rows before it are kept
      end;
      if v_capped then v_stop := 'statement_limit'; v_halt := true; exit; end if;
    end loop;
    -- the batch's rows and its checks now
    select count(*), count(*) filter (where exists (select from pipeline.c23_row_checks k where k.batch_id = b.id and k.receipt_id = d.receipt_id
                                                     and (k.read_back = 'showing' or b.last_eval is null or k.checked_at >= b.last_eval)))
      into v_total, v_done
      from pipeline.d74_row_dispositions d join pipeline.admin_control_events e on e.id = d.receipt_id
     where d.batch_id = b.id and d.receipt_id is not null and coalesce(e.detail->>'row_id', '') ~ '^[0-9a-f-]{36}$';
    if v_done = v_total then
      v := security.c23_batch_check_v2(b.id);
      insert into pipeline.d74_c23_receipts as x (batch_id, provider_id, field, reporting_year, job_id, batch_state, receipts, sources, refresh, readback, all_pass)
      values (b.id, (v->>'provider_id')::uuid, v->>'field', (v->>'reporting_year')::integer, (v->>'job_id')::uuid, v->>'state',
              v->'receipts', v->'sources', coalesce(v->'refresh', '{}'::jsonb), coalesce(v->'readback', '{}'::jsonb), (v->>'all_pass')::boolean)
      on conflict (batch_id) do update set batch_state = excluded.batch_state, receipts = excluded.receipts, sources = excluded.sources,
             refresh = excluded.refresh, readback = excluded.readback, all_pass = excluded.all_pass, evaluations = x.evaluations + 1, recorded_at = now();
      v_rec := v_rec + 1;
      if (v->>'all_pass')::boolean then v_pass := v_pass + 1; else v_fail := v_fail + 1; end if;
      insert into pipeline.c23_batch_progress as p (batch_id, rows_total, rows_checked, visits, last_progress_at, completed_at)
      values (b.id, v_total, v_done, 1, now(), now())
      on conflict (batch_id) do update set rows_total = excluded.rows_total, rows_checked = excluded.rows_checked, visits = p.visits + 1,
             last_progress_at = now(), completed_at = now();
    else
      v_def := v_def + 1;
      insert into pipeline.c23_batch_progress as p (batch_id, rows_total, rows_checked, visits, last_progress_at)
      values (b.id, v_total, v_done, 1, now())
      on conflict (batch_id) do update set rows_total = excluded.rows_total, rows_checked = excluded.rows_checked, visits = p.visits + 1, last_progress_at = now();
    end if;
    exit when v_halt;  -- the batch's progress is recorded before the run stops, so it rotates behind batches not yet visited
  end loop;
  update pipeline.c23_runs set finished_at = clock_timestamp(), rows_checked = v_rows, courses_read = v_courses, batches_recorded = v_rec,
         batches_passed = v_pass, batches_failed = v_fail, batches_deferred = v_def, stop_reason = v_stop,
         ms = round(extract(epoch from clock_timestamp() - t0) * 1000) where id = v_run;
  return jsonb_build_object('run', v_run, 'rows_checked', v_rows, 'courses_read', v_courses, 'recorded', v_rec, 'passed', v_pass, 'failed', v_fail,
    'deferred', v_def, 'stop', v_stop, 'ms', round(extract(epoch from clock_timestamp() - t0) * 1000));
end $f$;
revoke all on function security.c23_record_v2(integer, numeric) from public, anon, authenticated;
comment on function security.c23_record_v2(integer, numeric) is 'CF-247 s1941: rollup target d74-c23-receipts. Checks the consumer read-back of admitted D74 rows within a time budget (d74.c23_budget_seconds, never past the statement limit less rollup.timeout_margin_seconds), d74.c23_rows_per_run rows and d74.c23_batches_per_run batches; each row is checkpointed in pipeline.c23_row_checks; a batch receipt is written to pipeline.d74_c23_receipts only when all its rows have a current check. Arguments override the row limit and budget for a manual run.';

-- 7. counts, throughput and clearance
create or replace function security.c23_progress_v1()
returns jsonb language sql stable security definer set search_path to '' as $f$
  with eligible as (
    select x.id, x.created_at, (c.batch_id is null) is_new
      from pipeline.d74_field_batches x left join pipeline.d74_c23_receipts c on c.batch_id = x.id
     where x.state in ('done', 'stopped')
       and exists (select from pipeline.d74_row_dispositions d where d.batch_id = x.id and d.receipt_id is not null)
       and (c.batch_id is null or (not c.all_pass and coalesce(x.completed_at, x.created_at)
              > now() - make_interval(hours => security.pipeline_num_v1('d74.c23_recheck_hours', 48)::integer)))),
  rows_left as (
    select count(*) n from eligible g join pipeline.d74_row_dispositions d on d.batch_id = g.id and d.receipt_id is not null
     where not exists (select from pipeline.c23_row_checks k where k.batch_id = g.id and k.receipt_id = d.receipt_id)),
  hour as (select coalesce(sum(rows_checked), 0) rows_h, coalesce(sum(batches_recorded), 0) batches_h, count(*) runs_h
             from pipeline.c23_runs where started_at > now() - interval '1 hour')
  select jsonb_build_object(
    'batches_remaining', (select count(*) from eligible), 'batches_never_checked', (select count(*) from eligible where is_new),
    'rows_remaining_unchecked', (select n from rows_left),
    'batches_committed', (select count(*) from pipeline.d74_c23_receipts), 'batches_passed', (select count(*) from pipeline.d74_c23_receipts where all_pass),
    'batches_failed', (select count(*) from pipeline.d74_c23_receipts where not all_pass),
    'rows_checked_total', (select count(*) from pipeline.c23_row_checks),
    'rows_last_hour', (select rows_h from hour), 'batches_last_hour', (select batches_h from hour), 'runs_last_hour', (select runs_h from hour),
    'oldest_backlog_hours', (select round(extract(epoch from now() - min(created_at)) / 3600.0, 1) from eligible where is_new),
    'estimated_clearance_hours', (select case when h.rows_h > 0 then round((select n from rows_left)::numeric / h.rows_h, 1) end from hour h))
$f$;
revoke all on function security.c23_progress_v1() from public, anon, authenticated;
comment on function security.c23_progress_v1() is 'CF-247 s1941: C23 counts (remaining, never checked, committed, passed, failed), rows checked, the last hour''s throughput, the oldest backlog age and the estimated clearance time at that throughput.';

-- the C23 screen read gains the progress figures (additive)
do $edit$
declare v_def text := pg_get_functiondef('public.admin_d74_c23_v1(uuid)'::regprocedure); v_old text; v_new text;
begin
  v_old := $e$  return jsonb_build_object(
    'by_field',$e$; v_new := $e$  return jsonb_build_object(
    'progress', security.c23_progress_v1(),  -- CF-247 s1941
    'by_field',$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1941: edit 1 of public.admin_d74_c23_v1(uuid) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end $edit$;

-- the cycle evidence read-back reads each course once (same rows, same classes)
do $edit$
declare v_def text := pg_get_functiondef('security.mdg_cycle_c23_readback_v1(uuid)'::regprocedure); v_old text; v_new text;
begin
  v_old := $e$r record; b jsonb; n int := 0;$e$; v_new := $e$r record; b jsonb; n int := 0; v_cache jsonb := '{}'::jsonb; v_code text;  -- CF-247 s1941$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1941: edit 1 of security.mdg_cycle_c23_readback_v1(uuid) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$    b := case r.domain when 'fees' then security.fee_readback_v2(r.row_id) else security.intake_readback_v1(r.row_id) end;
$e$; v_new := $e$    -- CF-247 s1941: each course's two consumer payloads are read once for all its rows (security.c23_row_readback_v1 keeps the read-back rules)
    v_code := (select c.course_code from catalogue.courses c where c.id = case r.domain when 'fees' then (select f.course_id from catalogue.course_fees f where f.id = r.row_id)
                                                                                    else (select i.course_id from catalogue.course_intakes i where i.id = r.row_id) end);
    if v_code is not null and not (v_cache ? v_code) then v_cache := v_cache || jsonb_build_object(v_code, security.c23_course_payloads_v1(v_code)); end if;
    b := security.c23_row_readback_v1(case r.domain when 'fees' then 'fees' else 'intakes' end, r.row_id, (v_cache -> v_code) -> 'w', (v_cache -> v_code) -> 'z');
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1941: edit 2 of security.mdg_cycle_c23_readback_v1(uuid) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end $edit$;

-- 8. G1: the existing target calls the bounded run
update pipeline.rollup_targets set call_sql = 'select security.c23_record_v2()', call_md5 = md5('select security.c23_record_v2()'), expected_ms = 25000,
       schedule = '1-59/2 * * * *', rollup_group = 'B',  -- every 2 minutes in lane B (lane A keeps its time for the 60-second acceptance); measured about 1 row a second per run budget
       note = coalesce(note || ' | ', '') || 'CF-247 s1941 (Platform Admin APPROVAL 2, 13 Dec 2026): bounded, checkpointed C23 checks (security.c23_record_v2).', updated_at = now()
 where target_code = 'd74-c23-receipts' and call_sql = 'select security.d74_c23_record_v1()';
do $t$ begin
  if not exists (select from pipeline.rollup_targets where target_code = 'd74-c23-receipts' and call_sql = 'select security.c23_record_v2()') then
    raise exception 's1941: rollup target d74-c23-receipts was not repointed'; end if;
end $t$;

-- 9. housekeeping (Decision 260)
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, replaced_by, introduced_in, retire_after, usage, note, registered_at, updated_at)
values
 ('function', 'security.d74_c23_record_v1', 'Platform', 'D74 checks', 'C23 checks of up to d74.c23_batches_per_run batches in one call, no clock', 'retiring', '{}',
  'security.c23_record_v2 (CF-247 s1941)', null, current_date + 14, '{}'::jsonb, 'CF-247 s1941: no longer scheduled; kept unchanged (D74 build key); dropped by a paste file after hygiene.retire_after_days', now(), now()),
 ('function', 'security.d74_batch_c23_v1', 'Platform', 'D74 checks', 'One batch''s C23 checks with a consumer read per row', 'retiring', '{}',
  'security.c23_batch_check_v2 (CF-247 s1941)', null, current_date + 14, '{}'::jsonb, 'CF-247 s1941: still the single-batch read of public.admin_d74_c23_v1(p_batch); kept unchanged (D74 build key)', now(), now())
on conflict (kind, name) do update set status = 'retiring', replaced_by = excluded.replaced_by, retire_after = excluded.retire_after,
  note = coalesce(pipeline.component_register.note || ' | ', '') || excluded.note, updated_at = now();
