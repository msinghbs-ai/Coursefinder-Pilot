-- CF-247 s2037: rolled back. Every review row names a blocking reason or is reviewable; a reviewable row carries a current base, an exact passed
-- qualification on the intended build by another actor; the snapshot is stable; the summary adds up.
do $t$
declare c text; v jsonb; v2 jsonb; bad text; n int;
begin
  select m.cohort into c from pipeline.maintenance_cohorts m where m.state = 'active' group by 1 order by count(*) desc limit 1;
  if c is null then raise exception 'CF-DBTEST-PASSED s2037 (no cohort)'; end if;
  v := security.reader_gate_review_v1(c, null, null, null);
  v2 := security.reader_gate_review_v1(c, null, null, null);
  if v->>'snapshot' is distinct from v2->>'snapshot' then raise exception 'snapshot not stable'; end if;
  select x->>'id' into bad from jsonb_array_elements(v->'rows') x
   where (x->>'reviewable')::boolean is distinct from (x->>'blocking' is null)
      or ((x->>'reviewable')::boolean and not (x#>>'{draft,parent}' = x#>>'{active,digest}' and x#>>'{qualification,state}' = 'passed'
              and x#>>'{qualification,image}' = x->>'image' and x#>>'{qualification,reviewer}' is distinct from x#>>'{draft,author}')) limit 1;
  if bad is not null then raise exception 'row % inconsistent', bad; end if;
  select sum(value::int) into n from jsonb_each_text(v->'summary'->'by_reason');
  if n <> jsonb_array_length(v->'rows') then raise exception 'summary does not add up'; end if;
  if n < 0 then raise exception 'CF-DBTEST-PASSED never'; end if;
  raise exception 'PROBE s2037 % rows % drafts % by reason % drafts by reason %', c, v->'summary'->>'rows', v->'summary'->>'drafts', v->'summary'->'by_reason', v->'summary'->'drafts_by_reason';
end $t$;
