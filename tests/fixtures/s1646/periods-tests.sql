-- CF-247 s1646 executed cases. Runs only inside a rolled-back rehearsal after 20261213095500 (a temp table s1646_before, if present, holds the
-- result before the change). A draft that passes is saved qualified inside the transaction and rolled back with it.
create temp table s1646_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare prov uuid := 'de2201a1-69ee-40ff-b6aa-0e54e535e6c0'; job uuid := '90bbabab-eef6-49d9-bf1f-6dc604de64d3'; r jsonb; b jsonb;
begin
  r := security.uni_adapter_mapping_qualify_v2(prov, 5, job, 's1646 rolled-back test', 'pilot');
  begin execute 'select before from s1646_before' into b; exception when undefined_table then b := null; end;
  -- 1 Adelaide v5 on its 8a2ea87ea80b job: intakes now compared like with like; agreement reported before and after
  insert into s1646_t values (1, 'Adelaide v5: intakes compared on the same teaching periods both sides (agreement after >= before)',
    (r->>'intake_compared')::int > 0 and (b is null or (r->>'intake_agree')::numeric / greatest((r->>'intake_compared')::numeric, 1)
                                                      >= (b->>'intake_agree')::numeric / greatest((b->>'intake_compared')::numeric, 1)),
    jsonb_build_object('after', r - 'saved', 'before', b - 'saved'));
  -- 2 a university without declared periods is unchanged (whole sets): b75c0b3a / e47a940d v4, as in s1645
  r := security.uni_adapter_mapping_qualify_v2('e47a940d-186f-4a17-bb22-2b794b73248c', 4, 'b75c0b3a-c690-4ac6-802c-cdbfed092ede', 's1646 rolled-back test', 'admitted');
  insert into s1646_t values (2, 'a mapping without declared periods still compares whole sets (intake_basis whole_set)', r->>'intake_basis' = 'whole_set', r);
  insert into s1646_t values (3, 'md5 after', true, jsonb_build_object('v2', md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure))));
end $t$;
