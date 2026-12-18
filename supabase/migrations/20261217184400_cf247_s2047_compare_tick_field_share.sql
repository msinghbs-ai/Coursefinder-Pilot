-- CF-247 s2047 MAINT-05 comparison selection by field share (Engine/UI-ReaderGateMaintenance, admin #3498, #3664; PC P0.2 "establish why only one
-- current deadline comparison exists").
-- The d74-proof-compare tick takes d74.compare_jobs_per_tick (job, field) pairs per run, newest first across all fields. On the candidate build intakes
-- produce most pairs, so deadline pairs wait behind them: at 18 Dec 10:50Z c32e03af1086 had 10 uncompared deadline jobs and 71 uncompared intakes jobs,
-- with one deadline comparison made. The selection now takes the newest pair of each field in turn (round robin by field, newest first within a field).
-- Same setting, same tick, same eligibility (current rules only), same comparison functions; no new job, no threshold change.
-- Replaces: security.d74_proof_compare_tick_v1() (guarded edit)
-- Retires: nothing
do $g$
declare d text; n int;
  a text := $o$    select z.* from z join cur on cur.provider_id = z.provider_id and cur.shas->z.field ? z.rules_sha
     order by z.at desc limit lim$o$;
  b text := $o$    -- CF-247 s2047: each field in turn (its newest pair first), so one field's volume never starves another's comparisons
    select w0.provider_id, w0.job_id, w0.field, w0.reader_build, w0.rules_sha, w0.at from (
      select z.*, row_number() over (partition by z.field order by z.at desc) field_rank
        from z join cur on cur.provider_id = z.provider_id and cur.shas->z.field ? z.rules_sha) w0
     order by w0.field_rank, w0.at desc limit lim$o$;
begin
  d := pg_get_functiondef('security.d74_proof_compare_tick_v1()'::regprocedure);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 's2047: anchor found % times (md5 %)', n, md5(d); end if;
  execute replace(d, a, b);
end $g$;
