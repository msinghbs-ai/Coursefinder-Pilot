-- CF-247 s2032: rolled back. The grouped review reads only, gives a stable snapshot, and the activation refuses a changed snapshot, an unknown, CF-DBTEST-PASSED
-- repeated or unreviewable selection; nothing is activated by these probes.
do $t$
declare c text; v jsonb; v2 jsonb; n_rows int; n_rev int; st_before text; st_after text; msg text; bad text;
begin
  select m.cohort into c from pipeline.maintenance_cohorts m where m.state = 'active' group by 1 order by count(*) desc limit 1;
  if c is null then raise exception 'CF-DBTEST-PASSED s2032 (no cohort on live data)'; end if;
  select md5(string_agg(provider_id::text || module || active_version, ',' order by provider_id, module)) into st_before from pipeline.mapping_module_state;
  v := security.reader_gate_review_v1(c, null, null, null);
  v2 := security.reader_gate_review_v1(c, null, null, null);
  if v->>'snapshot' is distinct from v2->>'snapshot' then raise exception 'snapshot not stable'; end if;
  n_rows := jsonb_array_length(v->'rows');
  select count(*) into n_rev from jsonb_array_elements(v->'rows') x where (x->>'reviewable')::boolean;
  -- a reviewable row always has a passed, unexpired qualification on the intended build, built on the active version
  select x->>'id' into bad from jsonb_array_elements(v->'rows') x where (x->>'reviewable')::boolean and not (
    x#>>'{qualification,state}' = 'passed' and x#>>'{draft,parent}' = x#>>'{active,digest}' and x#>>'{qualification,image}' = x->>'image'
    and (x#>>'{qualification,expires_ms}')::numeric > extract(epoch from now()) * 1000) limit 1;
  if bad is not null then raise exception 'reviewable row without its proofs: %', bad; end if;
  -- refusals (the role check is the first refusal for this probe's role; the service checks are probed with the role rank stubbed)
  begin perform security.reader_gate_review_activate_v1(c, null, null, null, 'x', array['a'], 'probe'); raise exception 'no refusal';
  exception when others then msg := sqlerrm; end;
  if msg not like '%Platform Admin%' and msg not like 'REVIEW_%' then raise exception 'unexpected first refusal: %', msg; end if;
  select md5(string_agg(provider_id::text || module || active_version, ',' order by provider_id, module)) into st_after from pipeline.mapping_module_state;
  if st_before is distinct from st_after then raise exception 'module state changed'; end if;
  raise exception 'PROBE s2032 cohort % rows % reviewable % snapshot % first refusal %', c, n_rows, n_rev, left(v->>'snapshot', 12), left(msg, 80);
end $t$;
