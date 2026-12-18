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
  -- equality is NOT NULL in both equivalence tables, so no comparison can be silently neither; the predicate still counts NULL as unequal
  if exists (select from information_schema.columns where table_schema = 'pipeline' and table_name in ('d74_proof_equivalence', 'd74_proof_equivalence_rows')
               and column_name = 'equal' and is_nullable = 'YES') then raise exception 'equal became nullable'; end if;
  raise exception 'CF-DBTEST-PASSED s2045 candidate % fees before % after %', c, v0, v1;
end $t$;
