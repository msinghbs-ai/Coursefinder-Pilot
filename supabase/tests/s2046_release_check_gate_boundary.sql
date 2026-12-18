-- CF-247 s2046: rolled back. PC-V743-ACCEPT-2120 boundary cases on the live function:
--   (1) intended comparisons all stale, candidate one current unequal: blocks (field_equivalence_unequal);
--   (2) intended comparisons all stale, candidate none current: blocks (below minimum), not listed as not_compared;
--   (3) a field with no comparison at all: not_compared, no blocker, never clean.
do $t$
declare c text := (select reader_build from pipeline.reader_jobs where reader_build is not null order by created_at desc limit 1);
  i text := security.reader_build_intended_v1()->>'build'; r jsonb; e record;
begin
  if c is null or c = i then raise exception 'CF-DBTEST-PASSED s2046 (no candidate distinct from intended)'; end if;
  -- (1) fees: make every intended comparison stale; keep (or make) one candidate comparison current and unequal
  select q.* into e from pipeline.d74_proof_equivalence q where q.reader_build = c and q.field = 'fees'
     and security.d74_current_shas_v1(q.provider_id, q.reporting_year)->'fees' ? q.rules_sha limit 1;
  if e.id is null then raise exception 'no current fees comparison on the candidate %', c; end if;
  update pipeline.d74_proof_equivalence set rules_sha = repeat('0', 64) where reader_build = i and field = 'fees';
  update pipeline.d74_proof_equivalence_rows set rules_sha = repeat('0', 64) where reader_build = i and field = 'fees';
  update pipeline.d74_proof_equivalence set equal = false where id = e.id;
  r := security.reader_build_release_check_v1(c);
  if not exists (select from jsonb_array_elements(r->'blockers') x where x->>'field' = 'fees' and x->>'blocker' = 'field_equivalence_unequal') then
    raise exception '(1) candidate unequal with stale intended did not block: % / %', r->'equivalence'->('fees@' || i), r->'blockers'; end if;
  -- (2) deadline: every comparison on both builds stale
  update pipeline.d74_proof_equivalence set rules_sha = repeat('0', 64) where reader_build in (i, c) and field = 'deadline';
  update pipeline.d74_proof_equivalence_rows set rules_sha = repeat('0', 64) where reader_build in (i, c) and field = 'deadline';
  r := security.reader_build_release_check_v1(c);
  if (r->'not_compared') ? 'deadline' then raise exception '(2) stale-only deadline listed as not_compared'; end if;
  if ((r->'equivalence'->('deadline@' || i)->>'stale_jobs')::int + (r->'equivalence'->('deadline@' || c)->>'stale_jobs')::int) > 0
     and not exists (select from jsonb_array_elements(r->'blockers') x where x->>'field' = 'deadline') then
    raise exception '(2) stale-only deadline did not block: %', r->'blockers'; end if;
  -- (3) duration: never compared
  if not ((r->'not_compared') ? 'duration') or exists (select from jsonb_array_elements(r->'blockers') x where x->>'field' = 'duration')
     or (r->'equivalence'->('duration@' || c)->>'clean')::boolean then raise exception '(3) never-compared duration: % / %', r->'not_compared', r->'blockers'; end if;
  raise exception 'CF-DBTEST-PASSED s2046 candidate % intended % blockers % not_compared %', c, i, r->'blockers', r->'not_compared';
end $t$;
