-- CF-247 s2047: rolled back. One tick on live data compares pairs from more than one field when more than one field is waiting.
do $t$
declare r jsonb; f text[];
begin
  r := security.d74_proof_compare_tick_v1();
  if coalesce((r->>'skipped')::boolean, false) then raise exception 'CF-DBTEST-PASSED s2047 (tick busy: %)', r; end if;
  select array_agg(distinct x->>'field') into f from jsonb_array_elements(r->'compared') x;
  if jsonb_array_length(r->'compared') >= 2 and coalesce(cardinality(f), 0) < 2 then
    raise exception 'one field took the whole tick: %', f; end if;
  raise exception 'CF-DBTEST-PASSED s2047 fields % pairs %', f, jsonb_array_length(r->'compared');
end $t$;
