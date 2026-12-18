-- CF-247 s2051 MAINT-04 / MAINT-06 comparison work bounded to one proof chunk (Engine/UI-ReaderGateMaintenance, admin #3498, #3664;
-- PC-V743-ACCEPT-0022 #3723 scheduler timeouts).
-- Cause (cron.job_run_details, 24 h to 18 Dec 13:46Z): 348 of 349 rollup-scheduler-b failures and 56 of 75 rollup-scheduler failures are the 120 s
-- statement limit inside a proof comparison: proof_compare_confirmed_tick_v1 / d74_proof_compare_tick_v1 -> d74_proof_compare_v1 ->
-- d74_english_proofs_v2 (D74's own English proof recomputed in the database for the whole job). The ticks' own cutoff is checked only between
-- comparisons, and the jobs first in line are large (c99ee635, 266 pages, read 17 Dec on c769bd8e2940): no attempt finishes, nothing records it,
-- and the same comparison is taken again every 4 minutes (proof-compare-confirmed has not finished since 11:16Z), costing about 120 s of database time
-- each time and ending the rest of that scheduler group's tick.
-- Now both ticks compare only jobs of at most d74.proof_chunk_pages pages (the existing size D74 proves in one run within d74.proof_call_seconds).
-- A larger job is not compared (it never counts toward equivalence; the release gate still needs d74.equivalence_min_jobs current equal jobs). No
-- setting, threshold, timeout, proof or comparison function changes.
-- Replaces: security.d74_proof_compare_tick_v1(), security.proof_compare_confirmed_tick_v1() (guarded edits)
-- Retires: nothing
do $g$
declare d text; n int;
  a1 text := $o$        from z join cur on cur.provider_id = z.provider_id and cur.shas->z.field ? z.rules_sha) w0$o$;
  b1 text := $o$        from z join cur on cur.provider_id = z.provider_id and cur.shas->z.field ? z.rules_sha
        -- CF-247 s2051: only a job that fits one proof chunk (a larger one could not be compared within the statement limit)
        join pipeline.reader_jobs jj on jj.id = z.job_id and jj.items_total <= security.pipeline_num_v1('d74.proof_chunk_pages', 25)::int) w0$o$;
  a2 text := $o$    select z.* from z join cur on cur.provider_id = z.provider_id and cur.shas->z.field ? z.rules_sha
     order by z.at desc limit lim$o$;
  b2 text := $o$    select z.* from z join cur on cur.provider_id = z.provider_id and cur.shas->z.field ? z.rules_sha
      -- CF-247 s2051: only a job that fits one proof chunk (a larger one could not be compared within the statement limit)
      join pipeline.reader_jobs jj on jj.id = z.job_id and jj.items_total <= security.pipeline_num_v1('d74.proof_chunk_pages', 25)::int
     order by z.at desc limit lim$o$;
begin
  d := pg_get_functiondef('security.d74_proof_compare_tick_v1()'::regprocedure);
  n := (length(d) - length(replace(d, a1, ''))) / length(a1);
  if n <> 1 then raise exception 's2051: compare tick anchor found % times (md5 %)', n, md5(d); end if;
  execute replace(d, a1, b1);
  d := pg_get_functiondef('security.proof_compare_confirmed_tick_v1()'::regprocedure);
  if md5(d) <> '2a1d687193ac00e9c30c4109265c4c38' then raise exception 's2051: proof_compare_confirmed_tick_v1 changed (md5 %)', md5(d); end if;
  n := (length(d) - length(replace(d, a2, ''))) / length(a2);
  if n <> 1 then raise exception 's2051: confirmed tick anchor found % times', n; end if;
  execute replace(d, a2, b2);
end $g$;
