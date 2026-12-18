-- CF-247 s2045: rolled back. Equivalence counts only comparisons under the current field fingerprint; a NULL equality counts as unequal; a stale
-- comparison is reported and never qualifies.
do $t$
declare r jsonb; e record; c text := (select reader_build from pipeline.reader_jobs where reader_build is not null order by created_at desc limit 1);
  v0 jsonb; v1 jsonb;
begin
  r := security.reader_build_release_check_v1(c);
  v0 := r->'equivalence'->('fees@' || c);
  if v0->'stale_jobs' is null then raise exception 'stale_jobs missing: %', v0; end if;
  -- a comparison on the candidate under a fingerprint that is not current: stale, never counted
  select q.* into e from pipeline.d74_proof_equivalence q where q.reader_build = c and q.field = 'fees' limit 1;
  if e.id is null then raise exception 'CF-DBTEST-PASSED s2045 (no fees comparison on %)', c; end if;
  update pipeline.d74_proof_equivalence set rules_sha = repeat('0', 64) where id = e.id;
  v1 := security.reader_build_release_check_v1(c)->'equivalence'->('fees@' || c);
  if (v1->>'stale_jobs')::int < 1 then raise exception 'a stale comparison was not reported: % -> %', v0, v1; end if;
  -- a NULL equality on a current comparison counts as unequal
  update pipeline.d74_proof_equivalence set rules_sha = e.rules_sha, equal = null where id = e.id;
  v1 := security.reader_build_release_check_v1(c)->'equivalence'->('fees@' || c);
  if (security.d74_current_shas_v1(e.provider_id, e.reporting_year)->'fees' ? e.rules_sha) and (v1->>'unequal_jobs')::int < 1 then
    raise exception 'a NULL equality was not counted as unequal: %', v1; end if;
  raise exception 'CF-DBTEST-PASSED s2045 candidate % fees before % after %', c, v0, v1;
end $t$;
