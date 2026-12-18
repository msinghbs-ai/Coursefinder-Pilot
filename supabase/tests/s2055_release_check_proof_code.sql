-- CF-247 s2055: rolled back. The UTS fees comparison made before s2048 changed the candidate fee proof is stale, not unequal; proof_code_since is
-- reported; a comparison made after the change counts.
do $t$
declare r jsonb; c text := 'c32e03af1086'; since timestamptz; cmp timestamptz;
begin
  r := security.reader_build_release_check_v1(c);
  since := (r->'proof_code_since'->>'fees')::timestamptz;
  select max(compared_at) into cmp from pipeline.d74_proof_equivalence where job_id = '938c78b3-9219-4bf1-bb42-26db8919d45f' and field = 'fees';
  if since is null then raise exception 'no fees proof_code_since: %', r->'proof_code_since'; end if;
  if cmp is not null and cmp < since and exists (select from jsonb_array_elements(r->'blockers') x where x->>'field' = 'fees' and x->>'blocker' = 'field_equivalence_unequal'
       and (x->>'unequal_jobs')::int > (select count(distinct job_id) from pipeline.d74_proof_equivalence where reader_build = c and field = 'fees' and not equal and compared_at >= since)) then
    raise exception 'pre-change UTS comparison still counted: %', r->'blockers'; end if;
  raise exception 'CF-DBTEST-PASSED s2055 proof_code_since % ; fees %', r->'proof_code_since', r->'equivalence'->('fees@' || c);
end $t$;
