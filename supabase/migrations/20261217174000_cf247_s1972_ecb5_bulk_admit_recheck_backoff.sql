-- CF-247 s1972 Engine-ContainerExecutionBoundary, slice ECB-5 (Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; 14:37 correction: "Do not re-prove
-- the 18,453 parked readings until reader releases and field-level fingerprints are corrected"; COORD-S1 #3304: "ECB-5: re-check backoff ONLY").
-- What: security.bulk_admit_tick_v1 (bulk-admit, every minute) re-checks up to 400 parked proved rows a minute whose gate was shut, each every
--   bulk_admit.recheck_minutes (30). Measured live 16 Dec: 18,538 parked rows, 18,306 checked more than 10 times (one 2,071 times; 2.18 million checks
--   in all); every row that reopened in 24 h (424) did so within 2 to 9 checks. The re-check costs about 5.4 database seconds a minute.
-- Amended 17 Dec 2026 (SS-Programme-Control #3371 item 2; Platform Admin 07:32 item 3; version 174000; s1978 took 173800): the eligible probe is indexed
--   and a changed rule wakes its rows. The tick ordered every due-or-not parked row by security.admit_course_lacks_v1 (one call per parked row, about
--   22,000, every minute) before its limit. Now each parked row carries next_check_at (indexed, open rows only), set when it is parked or checked from
--   the same backoff; the tick reads only the rows due (index) and orders those. A rule change for a university (its mapping module's active version, or
--   one of its own reader rules) sets that university's parked rows due at once (bounded by the university; the tick still takes
--   bulk_admit.reoffer_per_tick a minute). A shared rule change does not wake every row; those rows come due on their own backoff (at most
--   bulk_admit.recheck_max_minutes).
-- Change: re-check backoff only. A row is re-checked every bulk_admit.recheck_minutes for its first bulk_admit.backoff_after_checks checks (10), then
--   the wait doubles for each further bulk_admit.backoff_after_checks checks, up to bulk_admit.recheck_max_minutes (1440). A row that opens is offered
--   as before. Nothing is re-proved, withdrawn or written differently; no row is skipped for ever (the longest unchecked still goes first).
-- Not changed: the gate (security.d74_proof_source_v1), the admission, the writers, any cron or queue. No spend.
-- Replaces: security.bulk_admit_tick_v1() (live md5 d3445a007e0beb5ec85fed088efb2344; guarded text edits). New: column
--   pipeline.bulk_admit_skipped.next_check_at with its index, function security.bulk_admit_wake_v1 and two wake triggers.
-- Retires: nothing.

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
 ('pipeline', 'bulk_admit.backoff_after_checks', 'Bulk admission: checks before the re-check wait grows',
  'A parked proved row is re-checked every "re-check minutes" for this many checks; then the wait doubles for each further run of this many checks.',
  'number', to_jsonb(10), 1, 1000, 'checks', 4071, 'D74 checks', 'security.bulk_admit_tick_v1 (s1972 ECB-5)',
  'CF-247 s1972 ECB-5 (Platform Admin by name, 16 Dec 2026 14:25): every reopened row in 24 h opened within 2 to 9 checks'),
 ('pipeline', 'bulk_admit.recheck_max_minutes', 'Bulk admission: longest wait between re-checks of a parked row',
  'The re-check wait of a parked proved row grows up to this many minutes, so a row whose gate stays shut is still checked at least this often.',
  'number', to_jsonb(1440), 30, 10080, 'minutes', 4072, 'D74 checks', 'security.bulk_admit_tick_v1 (s1972 ECB-5)',
  'CF-247 s1972 ECB-5 (Platform Admin by name, 16 Dec 2026 14:25)')
on conflict (toolset_key, key) do nothing;

-- next_check_at: when a parked row is next due; open rows only are indexed
alter table pipeline.bulk_admit_skipped add column if not exists next_check_at timestamptz;
comment on column pipeline.bulk_admit_skipped.next_check_at is 'CF-247 s1972 ECB-5: when this parked row is next re-checked (re-check backoff); a rule change of its university sets it to now.';
create or replace function security.bulk_admit_next_check_v1(p_from timestamptz, p_checks integer)
returns timestamptz language sql stable set search_path = '' as $f$
  select p_from + make_interval(mins => least(security.pipeline_num_v1('bulk_admit.recheck_max_minutes', 1440),
           security.pipeline_num_v1('bulk_admit.recheck_minutes', 30) * power(2, least(20, greatest(0, (coalesce(p_checks, 0) - 1)
             / greatest(security.pipeline_num_v1('bulk_admit.backoff_after_checks', 10)::integer, 1))))::numeric)::integer)  -- fixed: 2^20 caps the doubling
$f$;
comment on function security.bulk_admit_next_check_v1(timestamptz, integer) is 'CF-247 s1972 ECB-5: the next re-check of a parked row: bulk_admit.recheck_minutes, doubling each bulk_admit.backoff_after_checks checks, up to bulk_admit.recheck_max_minutes.';
update pipeline.bulk_admit_skipped s set next_check_at = security.bulk_admit_next_check_v1(coalesce(s.last_checked_at, s.skipped_at), s.checks)
 where s.offered_at is null and s.next_check_at is null;
create index if not exists bulk_admit_skipped_due_idx on pipeline.bulk_admit_skipped (next_check_at) where offered_at is null;

do $e$
declare d text := replace(pg_get_functiondef('security.bulk_admit_tick_v1()'::regprocedure), chr(13), '');
        pairs text[][] := array[
  [$o$       and (s.last_checked_at is null or s.last_checked_at < now() - make_interval(mins => security.pipeline_num_v1('bulk_admit.recheck_minutes', 30)::integer))  -- CF-247 s1944: a shut gate is not checked every minute$o$,
   $n$       and coalesce(s.next_check_at, '-infinity') <= now()  -- CF-247 s1944: a shut gate is not checked every minute; s1972 ECB-5: indexed due time, re-check backoff$n$],
  [$o$              coalesce(s.last_checked_at, s.skipped_at), s.candidate_id  -- CF-247 s1944: then the longest unchecked (no row starves)$o$,
   $n$              s.next_check_at nulls first, s.candidate_id  -- CF-247 s1944: then the longest due (no row starves; s1972 ECB-5)$n$],
  [$o$    update pipeline.bulk_admit_skipped k set checks = k.checks + 1, reason = coalesce(s.s, k.reason), last_checked_at = now(),$o$,
   $n$    update pipeline.bulk_admit_skipped k set checks = k.checks + 1, reason = coalesce(s.s, k.reason), last_checked_at = now(),
           next_check_at = security.bulk_admit_next_check_v1(now(), k.checks + 1),  -- s1972 ECB-5$n$],
  [$o$    insert into pipeline.bulk_admit_skipped (candidate_id, provider_id, job_id, field, reason)
    select c.id, c.provider_id, c.stored_by_job, c.field, s.s$o$,
   $n$    insert into pipeline.bulk_admit_skipped (candidate_id, provider_id, job_id, field, reason, next_check_at)
    select c.id, c.provider_id, c.stored_by_job, c.field, s.s, security.bulk_admit_next_check_v1(now(), 0)  -- s1972 ECB-5$n$]];
        i int;
begin
  if md5(pg_get_functiondef('security.bulk_admit_tick_v1()'::regprocedure)) <> 'd3445a007e0beb5ec85fed088efb2344' then raise exception 's1972: security.bulk_admit_tick_v1 is not the reviewed body'; end if;
  for i in 1 .. array_length(pairs, 1) loop
    if (length(d) - length(replace(d, pairs[i][1], ''))) / length(pairs[i][1]) <> 1 then raise exception 's1972: anchor % not found once', i; end if;
    d := replace(d, pairs[i][1], pairs[i][2]);
  end loop;
  execute d;
end $e$;

-- a rule change of one university wakes that university's parked rows (bounded by the university; the tick's per-minute limit still applies)
create or replace function security.bulk_admit_wake_v1() returns trigger language plpgsql security definer set search_path = '' as $f$
begin
  if new.provider_id is not null then
    update pipeline.bulk_admit_skipped s set next_check_at = now()
     where s.provider_id = new.provider_id and s.offered_at is null and coalesce(s.next_check_at, '-infinity') > now();
  end if;
  return null;
end $f$;
comment on function security.bulk_admit_wake_v1() is 'CF-247 s1972 ECB-5: a university''s parked bulk-admit rows come due at once when its mapping module or one of its own reader rules changes.';
revoke all on function security.bulk_admit_wake_v1() from public, anon, authenticated;
create or replace trigger bulk_admit_wake_mapping after insert or update of active_version on pipeline.mapping_module_state
  for each row execute function security.bulk_admit_wake_v1();
create or replace trigger bulk_admit_wake_rules after insert or update on pipeline.reader_rules
  for each row when (new.scope = 'provider') execute function security.bulk_admit_wake_v1();

-- read-back
do $rb$
begin
  if pg_get_functiondef('security.bulk_admit_tick_v1()'::regprocedure) !~ 's1972 ECB-5: indexed due time' then raise exception 's1972 read-back: backoff missing'; end if;
  if exists (select 1 from pipeline.bulk_admit_skipped where offered_at is null and next_check_at is null) then raise exception 's1972 read-back: an open row has no due time'; end if;
  if (select count(*) from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key in ('bulk_admit.backoff_after_checks', 'bulk_admit.recheck_max_minutes')) <> 2 then raise exception 's1972 read-back: settings'; end if;
end $rb$;
