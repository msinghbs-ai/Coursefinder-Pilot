-- CF-247 s1973 Engine-ContainerExecutionBoundary, slice ECB-1 (d74-verified-intakes; Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; 16:03 P0
-- Container First; COORD-S1 #3319). Migration version 20261217173300, above #2272 (172800) and the open ECB pull requests (172900 to 173200); COORD-S1 to record it.
-- What (measured live 16 Dec 16:30, read only): security.admit_intakes_tick_v2 runs every minute. In 24 h it ran 717 times; 637 runs found no candidate
--   and still took 19.1 s each (12,151 database seconds); the 80 runs with work took 22.8 s. The cost is the candidate search
--   security.admit_intake_candidates_v1: 17.5 s and about 358,000 buffer reads for an empty answer (EXPLAIN ANALYZE), every minute.
-- Change: after a search that found nothing, the next search waits until something it reads may have changed: a fields_v1 reader job finished, a
--   batch or judgement written, or d74.intake_empty_rescan_minutes (10) passed, which covers the time-based reasons (a due link re-check, a rest
--   ending, a course newly lacking the field). Read-backs of pending batches run every minute as before. A search that finds work is unchanged.
-- Not changed: the candidate rules, eligibility, locks, proofs, writers, receipts, the build key (this tick is not a build body), any cron or queue.
-- Replaces: security.admit_intakes_tick_v2() (live md5 cdb66672dc1c286dc6033d197ee39799; one guarded text edit).
-- Retires: nothing.

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
 ('pipeline', 'd74.intake_empty_rescan_minutes', 'Intakes: wait after an empty candidate search',
  'After a search for intake work finds nothing, it is run again only when a reader job finishes, a batch or judgement is written, or this many minutes pass.',
  'number', to_jsonb(10), 1, 120, 'minutes', 4064, 'D74 checks', 'security.admit_intakes_tick_v2 (s1973 ECB-1)',
  'CF-247 s1973 ECB-1 (Platform Admin by name, 16 Dec 2026 14:25): 637 empty searches a day at 19 s each')
on conflict (toolset_key, key) do nothing;

do $e$
declare d text := replace(pg_get_functiondef('security.admit_intakes_tick_v2()'::regprocedure), chr(13), '');
        s_old constant text := $o$  build:=security.d74_build_key_v1();
$o$;
        s_new constant text := $n$  build:=security.d74_build_key_v1();
  -- s1973 ECB-1: an empty search is not repeated until something it reads may have changed (a fields_v1 job finished, a batch or judgement written)
  -- or d74.intake_empty_rescan_minutes pass (the time-based reasons); read-backs above run every minute as before
  if exists (select 1 from (select r.started_at, r.candidates from pipeline.admit_tick_runs r where r.tick = 'intakes' order by r.id desc limit 1) last
              where last.candidates = 0
                and last.started_at > now() - make_interval(mins => greatest(security.pipeline_num_v1('d74.intake_empty_rescan_minutes', 10), 1)::integer)
                and not exists (select 1 from pipeline.reader_jobs j where j.route = 'fields_v1' and j.state = 'done' and j.finished_at >= last.started_at)
                and not exists (select 1 from pipeline.d74_field_batches b where b.field = 'intakes' and b.created_at >= last.started_at)
                and not exists (select 1 from pipeline.d74_job_judgements jj where jj.field = 'intakes' and jj.last_judged_at >= last.started_at)) then
    return jsonb_build_object('checked', checked, 'rested', true, 'reason', 'nothing changed since the last empty search');
  end if;
$n$;
begin
  if md5(pg_get_functiondef('security.admit_intakes_tick_v2()'::regprocedure)) <> 'cdb66672dc1c286dc6033d197ee39799' then raise exception 's1973: security.admit_intakes_tick_v2 is not the reviewed body'; end if;
  if (length(d) - length(replace(d, s_old, ''))) / length(s_old) <> 1 then raise exception 's1973: anchor not found once'; end if;
  execute replace(d, s_old, s_new);
end $e$;

-- read-back
do $rb$
begin
  if pg_get_functiondef('security.admit_intakes_tick_v2()'::regprocedure) !~ 's1973 ECB-1' then raise exception 's1973 read-back: rest missing'; end if;
  if (select count(*) from security.d74_build_drift_v1()) <> 0 then raise exception 's1973 read-back: D74 build drift'; end if;
end $rb$;
