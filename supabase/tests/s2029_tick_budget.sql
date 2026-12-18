-- CF-247 s2029: rolled back. The tick takes at least one candidate even when selection is slow; the selector still returns rows.
do $t$
declare r jsonb; n int;
begin
  select count(*) into n from security.d74_extra_candidates_v1(security.d74_reporting_year_v1(), 3);
  r := security.d74_extra_fields_tick_v1();
  if n > 0 and r ? 'admissions' and jsonb_array_length(r->'admissions') = 0 and not (r ? 'busy') and r->>'status' is distinct from 'held' then
    raise exception 'tick took no candidate although % were selectable: %', n, left(r::text, 300); end if;
  raise exception 'CF-DBTEST-PASSED s2029 tick took % candidate(s) of % selectable', coalesce(jsonb_array_length(r->'admissions'), 0), n;
end $t$;
