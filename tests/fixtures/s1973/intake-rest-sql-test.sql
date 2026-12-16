-- CF-247 s1973 ECB-1 (SS-Programme-Control #3333, #3336): the intake tick's rest, executed. After an empty search the tick rests; a fields_v1 job
-- finished, an intake batch or an intake judgement written since, or d74.intake_empty_rescan_minutes passed, or a last search that found work, each
-- wake it, each giving the searched answer ("jobs"), never an early busy or held return; while rested a pending intake batch is still read back. Runs on a database with the live functions and s1973; triggers off; rolled back.
begin;
set local session_replication_role = replica;
create temp table s1973_out(n int, label text, ok boolean, detail text) on commit drop;
do $t$
declare r jsonb; p uuid := gen_random_uuid(); j uuid := gen_random_uuid(); y int; pb uuid := gen_random_uuid();
  procedure_last_run text;
begin
  insert into pipeline.pilot_write_validator_qualifications (validator_md5, validator_version, cases, passed, failed, verdict, results)
  values (security.pilot_write_validator_md5_v1(), 's1973-test', 1, 1, 0, 'pass', '[]');
  y := extract(year from (now() at time zone 'Australia/Melbourne'))::int + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int;
  -- a pending intake batch (written long before the last search), so every answer shows whether it was read back
  insert into pipeline.d74_field_batches (id, provider_id, job_id, field, reporting_year, state, created_at)
  values (pb, gen_random_uuid(), gen_random_uuid(), 'intakes', y, 'awaiting_readback', now() - interval '30 days');
  -- 1. the last search found nothing a minute ago and nothing changed: rest
  insert into pipeline.admit_tick_runs (tick, started_at, ms, jobs_taken, deferred_time, candidates) values ('intakes', now() - interval '1 minute', 1, 0, 0, 0);
  r := security.admit_intakes_tick_v2();
  insert into s1973_out values (1, 'an empty search a minute ago, nothing changed: rested', r->>'rested' = 'true', r::text);
  insert into s1973_out values (2, 'while rested, the pending intake batch is still read back (its id in checked)',
    exists (select 1 from jsonb_array_elements(r->'checked') c where c->>'batch' = pb::text), r::text);
  -- 2. a fields_v1 job finished since the last search: searched
  insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, state, requested_by, reason, finished_at)
  values (j, 'fields_v1', 'fields-v1', 'reader-01', 1, 'done', 'ondemand-submit', 's1973 test', now() - interval '30 seconds');
  insert into pipeline.admit_tick_runs (tick, started_at, ms, jobs_taken, deferred_time, candidates) values ('intakes', now() - interval '1 minute', 1, 0, 0, 0);
  r := security.admit_intakes_tick_v2();
  insert into s1973_out values (3, 'a reader job finished since: searched', r ? 'jobs' and not r ? 'rested' and not r ? 'busy' and not r ? 'status', r::text);
  delete from pipeline.reader_jobs where id = j;
  -- 3. an intake batch written since: searched
  insert into pipeline.d74_field_batches (provider_id, job_id, field, reporting_year, state, created_at) values (p, j, 'intakes', y, 'done', now() - interval '30 seconds');
  insert into pipeline.admit_tick_runs (tick, started_at, ms, jobs_taken, deferred_time, candidates) values ('intakes', now() - interval '1 minute', 1, 0, 0, 0);
  r := security.admit_intakes_tick_v2();
  insert into s1973_out values (4, 'an intake batch written since: searched', r ? 'jobs' and not r ? 'rested' and not r ? 'busy' and not r ? 'status', r::text);
  delete from pipeline.d74_field_batches where provider_id = p;
  -- 4. an intake judgement written since: searched
  insert into pipeline.d74_job_judgements (provider_id, job_id, field, reporting_year, inputs_key, outcome, last_judged_at) values (p, j, 'intakes', y, 'k', 'held', now() - interval '30 seconds');
  insert into pipeline.admit_tick_runs (tick, started_at, ms, jobs_taken, deferred_time, candidates) values ('intakes', now() - interval '1 minute', 1, 0, 0, 0);
  r := security.admit_intakes_tick_v2();
  insert into s1973_out values (5, 'an intake judgement written since: searched', r ? 'jobs' and not r ? 'rested' and not r ? 'busy' and not r ? 'status', r::text);
  delete from pipeline.d74_job_judgements where provider_id = p;
  -- 5. the rest has run out: searched
  insert into pipeline.admit_tick_runs (tick, started_at, ms, jobs_taken, deferred_time, candidates)
  values ('intakes', now() - make_interval(mins => security.pipeline_num_v1('d74.intake_empty_rescan_minutes', 10)::int + 1), 1, 0, 0, 0);
  r := security.admit_intakes_tick_v2();
  insert into s1973_out values (6, 'the rest ran out (setting + 1 minute): searched', r ? 'jobs' and not r ? 'rested' and not r ? 'busy' and not r ? 'status', r::text);
  -- 6. the last search found work: searched
  insert into pipeline.admit_tick_runs (tick, started_at, ms, jobs_taken, deferred_time, candidates) values ('intakes', now() - interval '1 minute', 1, 1, 0, 3);
  r := security.admit_intakes_tick_v2();
  insert into s1973_out values (7, 'the last search found work: searched', r ? 'jobs' and not r ? 'rested' and not r ? 'busy' and not r ? 'status', r::text);
  -- 7. a job of another route, or a batch of another field, does not wake it
  insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, state, requested_by, reason, finished_at)
  values (j, 'page_text_v1', 'page-text-v1', 'reader-01', 1, 'done', 'ondemand-submit', 's1973 test', now() - interval '30 seconds');
  insert into pipeline.d74_field_batches (provider_id, job_id, field, reporting_year, state, created_at) values (p, j, 'fees', y, 'done', now() - interval '30 seconds');
  insert into pipeline.admit_tick_runs (tick, started_at, ms, jobs_taken, deferred_time, candidates) values ('intakes', now() - interval '1 minute', 1, 0, 0, 0);
  r := security.admit_intakes_tick_v2();
  insert into s1973_out values (8, 'another route''s job or another field''s batch: still rested', r->>'rested' = 'true', r::text);
end $t$;
select n, label, ok, left(detail, 140) detail from s1973_out order by n;
select count(*) filter (where ok) passed, count(*) total from s1973_out;
rollback;
