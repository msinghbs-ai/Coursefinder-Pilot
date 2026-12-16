-- CF-247 s1972 Engine-ContainerExecutionBoundary, slice ECB-5 (Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; 14:37 correction: "Do not re-prove
-- the 18,453 parked readings until reader releases and field-level fingerprints are corrected"; COORD-S1 #3304: "ECB-5: re-check backoff ONLY").
-- What: security.bulk_admit_tick_v1 (bulk-admit, every minute) re-checks up to 400 parked proved rows a minute whose gate was shut, each every
--   bulk_admit.recheck_minutes (30). Measured live 16 Dec: 18,538 parked rows, 18,306 checked more than 10 times (one 2,071 times; 2.18 million checks
--   in all); every row that reopened in 24 h (424) did so within 2 to 9 checks. The re-check costs about 5.4 database seconds a minute.
-- Change: re-check backoff only. A row is re-checked every bulk_admit.recheck_minutes for its first bulk_admit.backoff_after_checks checks (10), then
--   the wait doubles for each further bulk_admit.backoff_after_checks checks, up to bulk_admit.recheck_max_minutes (1440). A row that opens is offered
--   as before. Nothing is re-proved, withdrawn or written differently; no row is skipped for ever (the longest unchecked still goes first).
-- Not changed: the gate (security.d74_proof_source_v1), the admission, the writers, any cron or queue. No spend.
-- Replaces: security.bulk_admit_tick_v1() (live md5 d3445a007e0beb5ec85fed088efb2344; one guarded text edit).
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

do $e$
declare d text := replace(pg_get_functiondef('security.bulk_admit_tick_v1()'::regprocedure), chr(13), '');
        s_old constant text := $o$       and (s.last_checked_at is null or s.last_checked_at < now() - make_interval(mins => security.pipeline_num_v1('bulk_admit.recheck_minutes', 30)::integer))  -- CF-247 s1944: a shut gate is not checked every minute$o$;
        s_new constant text := $n$       and (s.last_checked_at is null or s.last_checked_at < now() - make_interval(mins => least(security.pipeline_num_v1('bulk_admit.recheck_max_minutes', 1440),
             security.pipeline_num_v1('bulk_admit.recheck_minutes', 30) * power(2, least(20, greatest(0, (s.checks - 1) / greatest(security.pipeline_num_v1('bulk_admit.backoff_after_checks', 10)::integer, 1))))::numeric)::integer))
             -- CF-247 s1944: a shut gate is not checked every minute; s1972 ECB-5: the wait doubles for each bulk_admit.backoff_after_checks checks, up to bulk_admit.recheck_max_minutes  -- fixed: 2^20 caps the doubling$n$;
begin
  if md5(pg_get_functiondef('security.bulk_admit_tick_v1()'::regprocedure)) <> 'd3445a007e0beb5ec85fed088efb2344' then raise exception 's1972: security.bulk_admit_tick_v1 is not the reviewed body'; end if;
  if (length(d) - length(replace(d, s_old, ''))) / length(s_old) <> 1 then raise exception 's1972: anchor not found once'; end if;
  execute replace(d, s_old, s_new);
end $e$;

-- read-back
do $rb$
begin
  if pg_get_functiondef('security.bulk_admit_tick_v1()'::regprocedure) !~ 's1972 ECB-5' then raise exception 's1972 read-back: backoff missing'; end if;
  if (select count(*) from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key in ('bulk_admit.backoff_after_checks', 'bulk_admit.recheck_max_minutes')) <> 2 then raise exception 's1972 read-back: settings'; end if;
end $rb$;
