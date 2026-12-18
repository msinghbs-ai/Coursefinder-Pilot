-- CF-247 s2052: rolled back. The Curtin job e03e8b98 (mapping v28, intakes module active v35) is not read on the active module; the earlier job
-- b2806f7b (v35) is; the ticks never take a job the helper refuses.
do $t$
declare p uuid := '982fb12f-41ed-4358-9d1b-d7422b3089dd'; a boolean; b boolean; r jsonb; bad int;
begin
  if not exists (select from pipeline.reader_jobs where id = 'e03e8b98-158a-455b-bae5-6e9fa71d2a37') then raise exception 'CF-DBTEST-PASSED s2052 (control job absent)'; end if;
  a := security.d74_job_read_active_module_v1(p, 'e03e8b98-158a-455b-bae5-6e9fa71d2a37', 'intakes');
  b := security.d74_job_read_active_module_v1(p, 'b2806f7b-bc50-41d0-b29f-03fa28f45827', 'intakes');
  if a or not b then raise exception 'helper wrong: v28 job %, v35 job %', a, b; end if;
  if security.d74_proof_source_v1(p, 'e03e8b98-158a-455b-bae5-6e9fa71d2a37', 'intakes', 2027) <> 'mapping_not_active' then raise exception 'proof source disagrees with the helper'; end if;
  r := security.d74_proof_compare_tick_v1() || jsonb_build_object('c2', security.proof_compare_confirmed_tick_v1()->'compared');
  select count(*) into bad from jsonb_array_elements(coalesce(r->'compared', '[]') || coalesce(r->'c2', '[]')) x
   where not security.d74_job_read_active_module_v1((x->>'provider_id')::uuid, (x->>'job_id')::uuid, x->>'field');
  if bad > 0 then raise exception '% comparisons of jobs not read on the active module', bad; end if;
  raise exception 'CF-DBTEST-PASSED s2052 v28 job refused, v35 job accepted, ticks clean';
end $t$;
