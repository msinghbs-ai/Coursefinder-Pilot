-- CF-247 s2043: rolled back. A field the intended build never compares is listed under not_compared and never blocks; a compared field below the
-- minimum on the candidate still blocks.
do $t$
declare r jsonb; b text := (select reader_build from pipeline.reader_jobs where reader_build is not null order by created_at desc limit 1);
begin
  r := security.reader_build_release_check_v1(b);
  if r->'not_compared' is null then raise exception 'not_compared missing'; end if;
  if exists (select from jsonb_array_elements(r->'blockers') x where x->>'field' in (select jsonb_array_elements_text(r->'not_compared'))) then
    raise exception 'a field never compared still blocks: %', r->'blockers'; end if;
  if exists (select from jsonb_each(r->'equivalence') e(k, v) where split_part(k, '@', 2) = b and (v->>'clean') = 'false'
               and coalesce((r->'equivalence'->(split_part(k, '@', 1) || '@' || (r->>'intended'))->>'jobs')::int, 0) > 0
               and b is distinct from r->>'intended'
               and not exists (select from jsonb_array_elements(r->'blockers') x where x->>'field' = split_part(k, '@', 1))) then
    raise exception 'a compared field below the minimum does not block'; end if;
  raise exception 'CF-DBTEST-PASSED s2043 candidate % phase % not_compared % blockers %', b, r->>'phase', r->'not_compared', jsonb_array_length(r->'blockers');
end $t$;
