-- Guards: CF-247 s2227 Dispatch-PageTextBusySetBased (COORD-S1 release 365 §1; S1-Build P0 FOUND 28 Dec 19:21). Run after the migration, then rolled back.
-- The stalled live case, chosen by row id: run 0de34d95 (state reading), whose reading stage hands security.page_text_ensure_v1 the copies it
-- fetched since it started (the same array as security.workflow_stage_v1). Every copy, provider and time is read from those rows; none is written here.
-- In flight is set up with one not-yet-claimed page_text_v1 manifest (inside this transaction only) that names every copy of the run but 30 (X).
-- The submit inside the function waits on the same advisory lock the stalled group A tick holds, so the test lets it wait 1 s at most: the
-- function's own handler then answers `refused` and the in-flight count is still returned (a refusal or a submit are both accepted).
--   (A) speed: one call on the whole run answers well inside the group A budget (it took about 119 s before s2227).
--   (B) the count: in flight = the copies needing a reading (the function's first query, written out) minus the 30 in X, plus any of X that an
--       earlier unfinished manifest already holds (by the old test).
--   (C) the old per-copy test, written out exactly as before s2227, agrees on a sample: X (30) and 30 copies of the manifest. A call on the 30
--       manifest copies counts 30 in flight and sends none (no submit); a call on X counts exactly the old test's busy copies of X.
--   (D) the validator's qualified set, the D74 build key, the active jobs and the page_text_v1 results are unchanged.
-- Every assertion is null-safe (is distinct from). Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v_run uuid := '0de34d95-db5d-4393-8023-8491eba206c1';
  r pipeline.university_runs; v_ev uuid[]; v_need uuid[]; v_x uuid[]; v_in uuid[]; v_job uuid := gen_random_uuid(); src pipeline.reader_job_manifests;
  r1 jsonb; r3 jsonb; r4 jsonb; t0 timestamptz; ms1 numeric; ms_old numeric;
  v_vmd5 text; v_bkey text; v_cron bigint; n_res0 bigint; n_res1 bigint; n_old_x int; n_old_in int; v_wait int;
begin
  select * into r from pipeline.university_runs where id = v_run;
  if r.id is null then raise exception 's2227 setup: run 0de34d95 not found'; end if;
  v_ev := array(select f.evidence_id from pipeline.university_fetch_plans f
                 where f.provider_id = r.provider_id and f.evidence_id is not null and f.last_fetched_at >= r.started_at);
  -- the function's first query, written out: the copies with no reading of any outcome on their bytes
  v_need := array(select distinct e.id from pipeline.evidence_artifacts e
                   where e.id = any (v_ev) and e.storage_path is not null and e.content_hash is not null
                     and not exists (select 1 from pipeline.reader_job_results q where q.evidence_id = e.id and q.route = 'page_text_v1' and q.status = 'ok'
                                       and q.evidence_sha256 is not distinct from e.content_hash and security.page_text_complete_v1(e.id, e.content_hash))
                     and not exists (select 1 from pipeline.reader_job_results q where q.evidence_id = e.id and q.route = 'page_text_v1'
                                       and q.evidence_sha256 is not distinct from e.content_hash and q.status <> 'ok'));
  if coalesce(cardinality(v_need), 0) < 100 then raise exception 's2227 setup: % of % copies need a reading, fewer than the stalled case', cardinality(v_need), cardinality(v_ev); end if;
  v_x := array(select x from unnest(v_need) x order by x limit 30);
  v_in := array(select x from unnest(v_need) x where x <> all (v_x) order by x limit 30);
  v_vmd5 := security.pilot_write_validator_md5_v1(); v_bkey := security.d74_build_key_v1();
  select count(*) into v_cron from cron.job where active;
  select count(*) into n_res0 from pipeline.reader_job_results where route = 'page_text_v1';
  v_wait := security.pipeline_num_v1('reader.page_text_ensure_wait_minutes', 30)::integer;

  -- one not-yet-claimed manifest (no job row: in flight by s2134) naming every copy of the run but X; its other columns copied from a real one
  select * into src from pipeline.reader_job_manifests where route = 'page_text_v1' order by created_at desc limit 1;
  if src.job_id is null then raise exception 's2227 setup: no page_text_v1 manifest to copy the shape of'; end if;
  insert into pipeline.reader_job_manifests (job_id, route, domains, pilot_tag, reader_version, fee_year, mappings, year_context, calendar_refs, items, items_count, settings_json_sha256, requested_fields)
  values (v_job, 'page_text_v1', src.domains, src.pilot_tag, src.reader_version, src.fee_year, src.mappings, src.year_context, src.calendar_refs,
          (select jsonb_agg(jsonb_build_object('evidence_id', x)) from unnest(v_ev) x where x <> all (v_x)),
          cardinality(v_ev) - 30, src.settings_json_sha256, src.requested_fields);
  perform set_config('lock_timeout', '1s', true);  -- fixed: the stalled tick holds the submit lock; the test does not wait for it

  -- (C) first, the old test exactly as before s2227, copy by copy (timed)
  t0 := clock_timestamp();
  select count(*) filter (where b) into n_old_x from (
    select exists (select 1 from pipeline.reader_job_manifests m left join pipeline.reader_jobs j on j.id = m.job_id
                    where m.route = 'page_text_v1' and j.finished_at is null
                      and coalesce(j.created_at, m.created_at) >= now() - make_interval(mins => v_wait)
                      and m.items @> jsonb_build_array(jsonb_build_object('evidence_id', u))) b from unnest(v_x) u) s;
  select count(*) filter (where b) into n_old_in from (
    select exists (select 1 from pipeline.reader_job_manifests m left join pipeline.reader_jobs j on j.id = m.job_id
                    where m.route = 'page_text_v1' and j.finished_at is null
                      and coalesce(j.created_at, m.created_at) >= now() - make_interval(mins => v_wait)
                      and m.items @> jsonb_build_array(jsonb_build_object('evidence_id', u))) b from unnest(v_in) u) s;
  ms_old := round(extract(epoch from clock_timestamp() - t0) * 1000);
  if n_old_in is distinct from 30 then raise exception 's2227 (C): the old test finds % of the 30 manifest copies in flight', n_old_in; end if;

  -- (A) and (B)
  t0 := clock_timestamp();
  r1 := security.page_text_ensure_v1(r.provider_id, v_ev, 's2227 rolled-back test', 3);
  ms1 := round(extract(epoch from clock_timestamp() - t0) * 1000);
  if ms1 > 20000 then raise exception 's2227 (A): % ms for % copies, not inside the budget', ms1, cardinality(v_ev); end if;
  if (r1->>'in_flight')::int is distinct from cardinality(v_need) - 30 + n_old_x then
    raise exception 's2227 (B): in flight %, expected % (% need a reading, 30 left out, % of them already held)', r1->>'in_flight', cardinality(v_need) - 30 + n_old_x, cardinality(v_need), n_old_x; end if;
  if (r1->>'refused') is not null and r1->>'refused' not like '%lock timeout%' then raise exception 's2227 (A): refused for another reason: %', r1->>'refused'; end if;

  -- (C) the new function on the sample
  r3 := security.page_text_ensure_v1(r.provider_id, v_in, 's2227 rolled-back test', 10);
  if (r3->>'in_flight')::int is distinct from 30 or (r3->>'submitted')::int is distinct from 0 or r3->'jobs' is distinct from '[]'::jsonb or r3->>'refused' is not null then
    raise exception 's2227 (C): on the 30 manifest copies %', r3; end if;
  -- the submit lock is never taken here when (A) already sent X's first copies; X is counted against the old test before any later send
  r4 := security.page_text_ensure_v1(r.provider_id, v_x, 's2227 rolled-back test', 30);
  if (r4->>'in_flight')::int is distinct from n_old_x + case when (r1->>'submitted')::int > 0 then (r1->>'submitted')::int else 0 end then
    raise exception 's2227 (C): on X % (old test: % in flight; (A) sent %)', r4, n_old_x, r1->>'submitted'; end if;

  -- (D)
  select count(*) into n_res1 from pipeline.reader_job_results where route = 'page_text_v1';
  if n_res1 is distinct from n_res0 then raise exception 's2227 (D): page_text_v1 results moved (% to %)', n_res0, n_res1; end if;
  if security.pilot_write_validator_md5_v1() is distinct from v_vmd5 then raise exception 's2227 (D): the validator md5 moved'; end if;
  if security.d74_build_key_v1() is distinct from v_bkey then raise exception 's2227 (D): the D74 build key moved'; end if;
  if (select count(*) from cron.job where active) is distinct from v_cron then raise exception 's2227 (D): the active jobs moved'; end if;
  raise exception 'CF-DBTEST-PASSED s2227: A % copies (% need a reading) in % ms, sent %, refused %; B in flight % as expected; C old test % ms on 60 copies: 30/30 and %/30 agree, sample call 30 in flight, 0 sent; D validator %, build key %, % active jobs unchanged',
    cardinality(v_ev), cardinality(v_need), ms1, r1->>'submitted', coalesce(r1->>'refused', 'none'), r1->>'in_flight', ms_old, n_old_x, left(v_vmd5, 8), left(v_bkey, 8), v_cron;
end $t$;
