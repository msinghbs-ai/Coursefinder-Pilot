-- CF-247 s2038: rolled back. The release check reads, returns its parts and blockers, and changes nothing.
do $t$
declare r jsonb; r2 jsonb;
begin
  r := security.reader_build_release_check_v1(null);
  r2 := security.reader_build_release_check_v1('no-such-build');
  if r->>'intended' is null or not (r ? 'blockers') or not (r ? 'equivalence') then raise exception 'parts missing: %', left(r::text, 300); end if;
  if not exists (select from jsonb_array_elements(r2->'blockers') b where b->>'blocker' = 'no_equivalence_evidence_on_candidate') then raise exception 'an unknown candidate is not blocked'; end if;
  if r is null then raise exception 'CF-DBTEST-PASSED never'; end if;
  raise exception 'PROBE s2038 % blockers % candidate check %', left((r - 'equivalence' - 'jobs_by_build_route')::text, 700), jsonb_array_length(r->'blockers'), jsonb_array_length(r2->'blockers');
end $t$;
