-- Guards: CF-247 s2227 Dispatch-PageTextBusySetBased (COORD-S1 release 365 §1; S1-Build P0 FOUND 28 Dec 19:21). Run after the migration, then rolled back.
-- The stalled live case, chosen by row id: run 0de34d95 (state reading), whose reading stage hands security.page_text_ensure_v1 the copies it
-- fetched since it started (the same array as security.workflow_stage_v1). Every copy, provider and time is read from those rows; none is written here.
--   (A) speed: one call on the whole run (p_max 3) answers well inside the group A budget (it took about 119 s before s2227); not refused; 3 sent.
--   (B) a copy just sent is in flight: a second call counts the first call's 3 copies as in flight (in_flight + 3) and sends 3 others.
--   (C) the old per-copy test, written out exactly as before s2227, agrees copy by copy on a sample: the 6 sent copies and 30 others.
--       A call on only the 6 sends none and counts 6 in flight; a call on the 30 counts exactly the old test's busy copies and sends the rest.
--   (D) the validator's qualified set, the D74 build key, the active jobs and the page_text_v1 results are unchanged.
-- Every assertion is null-safe (is distinct from). Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v_run uuid := '0de34d95-db5d-4393-8023-8491eba206c1';
  r pipeline.university_runs; v_ev uuid[]; v_s1 uuid[]; v_s2 uuid[]; v_six uuid[]; v_other uuid[];
  r1 jsonb; r2 jsonb; r3 jsonb; r4 jsonb; t0 timestamptz; ms1 numeric; ms2 numeric;
  v_vmd5 text; v_bkey text; v_cron bigint; n_res0 bigint; n_res1 bigint; n_old_six int; n_old_other int; v_wait int;
begin
  select * into r from pipeline.university_runs where id = v_run;
  if r.id is null then raise exception 's2227 setup: run 0de34d95 not found'; end if;
  v_ev := array(select f.evidence_id from pipeline.university_fetch_plans f
                 where f.provider_id = r.provider_id and f.evidence_id is not null and f.last_fetched_at >= r.started_at);
  if coalesce(cardinality(v_ev), 0) < 100 then raise exception 's2227 setup: the run hands % copies, fewer than the stalled case', cardinality(v_ev); end if;
  v_vmd5 := security.pilot_write_validator_md5_v1(); v_bkey := security.d74_build_key_v1();
  select count(*) into v_cron from cron.job where active;
  select count(*) into n_res0 from pipeline.reader_job_results where route = 'page_text_v1';
  v_wait := security.pipeline_num_v1('reader.page_text_ensure_wait_minutes', 30)::integer;

  -- (A)
  t0 := clock_timestamp();
  r1 := security.page_text_ensure_v1(r.provider_id, v_ev, 's2227 rolled-back test', 3);
  ms1 := round(extract(epoch from clock_timestamp() - t0) * 1000);
  if r1->>'refused' is not null then raise exception 's2227 (A): refused: %', r1->>'refused'; end if;
  if (r1->>'submitted')::int is distinct from 3 then raise exception 's2227 (A): % sent, not 3 (%)', r1->>'submitted', r1; end if;
  if ms1 > 20000 then raise exception 's2227 (A): % ms for % copies, not inside the budget', ms1, cardinality(v_ev); end if;
  v_s1 := array(select distinct (it->>'evidence_id')::uuid from pipeline.reader_job_manifests m, jsonb_array_elements(m.items) it
                 where m.route = 'page_text_v1' and m.created_at = now());
  if coalesce(cardinality(v_s1), 0) is distinct from 3 or not (v_s1 <@ v_ev) then raise exception 's2227 (A): the new manifests name % copies of the run', v_s1; end if;

  -- (B)
  t0 := clock_timestamp();
  r2 := security.page_text_ensure_v1(r.provider_id, v_ev, 's2227 rolled-back test', 3);
  ms2 := round(extract(epoch from clock_timestamp() - t0) * 1000);
  if (r2->>'in_flight')::int is distinct from (r1->>'in_flight')::int + 3 then raise exception 's2227 (B): in flight % after %, not + 3', r2->>'in_flight', r1->>'in_flight'; end if;
  if (r2->>'submitted')::int is distinct from 3 or r2->>'refused' is not null then raise exception 's2227 (B): second call %', r2; end if;
  if (r2->>'failed') is distinct from (r1->>'failed') then raise exception 's2227 (B): failed count moved (% to %)', r1->>'failed', r2->>'failed'; end if;
  v_s2 := array(select distinct (it->>'evidence_id')::uuid from pipeline.reader_job_manifests m, jsonb_array_elements(m.items) it
                 where m.route = 'page_text_v1' and m.created_at = now()) ;
  v_s2 := array(select x from unnest(v_s2) x where x <> all (v_s1));
  if coalesce(cardinality(v_s2), 0) is distinct from 3 then raise exception 's2227 (B): the second call sent % new copies (% in all), not 3 others', cardinality(v_s2), v_s2; end if;

  -- (C) the old test, exactly as before s2227, copy by copy
  v_six := v_s1 || v_s2;
  v_other := array(select x from unnest(v_ev) x where x <> all (v_six)
                     and not exists (select 1 from pipeline.reader_job_results q where q.evidence_id = x and q.route = 'page_text_v1')
                     and exists (select 1 from pipeline.evidence_artifacts e where e.id = x and e.storage_path is not null and e.content_hash is not null)
                   order by x limit 30);
  select count(*) filter (where b) into n_old_six from (
    select exists (select 1 from pipeline.reader_job_manifests m left join pipeline.reader_jobs j on j.id = m.job_id
                    where m.route = 'page_text_v1' and j.finished_at is null
                      and coalesce(j.created_at, m.created_at) >= now() - make_interval(mins => v_wait)
                      and m.items @> jsonb_build_array(jsonb_build_object('evidence_id', u))) b from unnest(v_six) u) s;
  select count(*) filter (where b) into n_old_other from (
    select exists (select 1 from pipeline.reader_job_manifests m left join pipeline.reader_jobs j on j.id = m.job_id
                    where m.route = 'page_text_v1' and j.finished_at is null
                      and coalesce(j.created_at, m.created_at) >= now() - make_interval(mins => v_wait)
                      and m.items @> jsonb_build_array(jsonb_build_object('evidence_id', u))) b from unnest(v_other) u) s;
  if n_old_six is distinct from 6 then raise exception 's2227 (C): the old test finds % of the 6 sent copies in flight', n_old_six; end if;
  r3 := security.page_text_ensure_v1(r.provider_id, v_six, 's2227 rolled-back test', 10);
  if (r3->>'in_flight')::int is distinct from 6 or (r3->>'submitted')::int is distinct from 0 or r3->'jobs' is distinct from '[]'::jsonb then
    raise exception 's2227 (C): on the 6 sent copies %', r3; end if;
  r4 := security.page_text_ensure_v1(r.provider_id, v_other, 's2227 rolled-back test', 30);
  if (r4->>'in_flight')::int is distinct from n_old_other or (r4->>'submitted')::int is distinct from cardinality(v_other) - n_old_other then
    raise exception 's2227 (C): on % other copies % (old test: % in flight)', cardinality(v_other), r4, n_old_other; end if;

  -- (D)
  select count(*) into n_res1 from pipeline.reader_job_results where route = 'page_text_v1';
  if n_res1 is distinct from n_res0 then raise exception 's2227 (D): page_text_v1 results moved (% to %)', n_res0, n_res1; end if;
  if security.pilot_write_validator_md5_v1() is distinct from v_vmd5 then raise exception 's2227 (D): the validator md5 moved'; end if;
  if security.d74_build_key_v1() is distinct from v_bkey then raise exception 's2227 (D): the D74 build key moved'; end if;
  if (select count(*) from cron.job where active) is distinct from v_cron then raise exception 's2227 (D): the active jobs moved'; end if;
  raise exception 'CF-DBTEST-PASSED s2227: A % copies % ms (sent 3, in flight %, failed %); B % ms (in flight %, 3 others sent); C old test 6/6 and %/% agree; D validator %, build key %, % active jobs unchanged',
    cardinality(v_ev), ms1, r1->>'in_flight', r1->>'failed', ms2, r2->>'in_flight', n_old_other, cardinality(v_other), left(v_vmd5, 8), left(v_bkey, 8), v_cron;
end $t$;
