-- CF-247 s2051: rolled back. Both comparison ticks finish within their own time on live data and never take a job larger than one proof chunk.
do $t$
declare t0 timestamptz; r1 jsonb; r2 jsonb; ms1 int; ms2 int; big int; lim int := security.pipeline_num_v1('d74.proof_chunk_pages', 25)::int;
begin
  t0 := clock_timestamp(); r2 := security.proof_compare_confirmed_tick_v1(); ms2 := extract(epoch from clock_timestamp() - t0) * 1000;
  t0 := clock_timestamp(); r1 := security.d74_proof_compare_tick_v1(); ms1 := extract(epoch from clock_timestamp() - t0) * 1000;
  select count(*) into big from (select x->>'job_id' j from jsonb_array_elements(coalesce(r1->'compared', '[]'::jsonb) || coalesce(r2->'compared', '[]'::jsonb)) x) s
    join pipeline.reader_jobs jj on jj.id::text = s.j and jj.items_total > lim;
  if big > 0 then raise exception 'a job larger than % pages was compared', lim; end if;
  if ms2 > 60000 or ms1 > 60000 then raise exception 'a tick took too long: confirmed % ms, regular % ms', ms2, ms1; end if;
  raise exception 'CF-DBTEST-PASSED s2051 confirmed tick % ms (% compared), regular tick % ms (% compared)', ms2, jsonb_array_length(coalesce(r2->'compared','[]')), ms1, jsonb_array_length(coalesce(r1->'compared','[]'));
end $t$;
