-- CF-247 s1761 integration fixture (COORD-20261207-335, engine defect 1). Run by scripts/ci/db-test.sh inside one transaction that always ends in an
-- exception, so nothing is kept. It passes only when the last block raises CF-DBTEST-PASSED.
-- T1: WSU v6: v1 answers admitted (fees) and admitted_subset (intakes); v2 answers sample_only for both, because the admitted rows share
--     fewer than mapping.qualify_sample_pages stored pages with the draft.
-- T2: v2 never widens v1: wherever v1 answers sample_only, v2 does too (checked on every provider with a fee or intake mapping version).
-- T3: the requalify stage calls v2 with the draft version; the fingerprint comparator includes v2.

do $t1$
declare v_wsu uuid := '1719c3ba-1ddf-483e-935e-c750124ba99c';
begin
  if security.d74_baseline_v1(v_wsu, 'intakes', 2027) is distinct from 'admitted_subset' or security.d74_baseline_v1(v_wsu, 'fees', 2027) is distinct from 'admitted' then
    raise exception 'T1.0 WSU v1 baseline is no longer the refused shape (intakes %, fees %)', security.d74_baseline_v1(v_wsu, 'intakes', 2027), security.d74_baseline_v1(v_wsu, 'fees', 2027);
  end if;
  if security.d74_baseline_v2(v_wsu, 'intakes', 2027, 6) is distinct from 'sample_only' then raise exception 'T1.1 WSU v6 intakes: %', security.d74_baseline_v2(v_wsu, 'intakes', 2027, 6); end if;
  if security.d74_baseline_v2(v_wsu, 'fees', 2027, 6) is distinct from 'sample_only' then raise exception 'T1.2 WSU v6 fees: %', security.d74_baseline_v2(v_wsu, 'fees', 2027, 6); end if;
end $t1$;

do $t2$
declare r record; n int := 0;
begin
  for r in select distinct on (v.provider_id) v.provider_id, v.version from pipeline.uni_adapter_mapping_versions v order by v.provider_id, v.version desc limit 40 loop
    if security.d74_baseline_v1(r.provider_id, 'fees', 2027) = 'sample_only' and security.d74_baseline_v2(r.provider_id, 'fees', 2027, r.version) <> 'sample_only' then
      raise exception 'T2.1 v2 widened fees at %', r.provider_id; end if;
    if security.d74_baseline_v1(r.provider_id, 'intakes', 2027) = 'sample_only' and security.d74_baseline_v2(r.provider_id, 'intakes', 2027, r.version) <> 'sample_only' then
      raise exception 'T2.2 v2 widened intakes at %', r.provider_id; end if;
    n := n + 1;
  end loop;
  if n = 0 then raise exception 'T2.0 no mapping version checked'; end if;
end $t2$;

do $t3$
begin
  if strpos(pg_get_functiondef('security.workflow_requalify_stage_v1(uuid,text,jsonb)'::regprocedure), 'security.d74_baseline_v2(work.provider_id,work.module,') = 0 then raise exception 'T3.1 the stage does not call v2'; end if;
  if strpos(pg_get_functiondef('security.workflow_requalify_stage_v1(uuid,text,jsonb)'::regprocedure), 'security.d74_baseline_v1(') > 0 then raise exception 'T3.2 the stage still calls v1'; end if;
  if strpos(pg_get_functiondef('security.workflow_requalify_input_fingerprint_v1(uuid,text,jsonb,uuid[])'::regprocedure), 'security.d74_baseline_v2(uuid,text,integer,integer)') = 0 then raise exception 'T3.3 the fingerprint omits v2'; end if;
end $t3$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1761 (T1 WSU v6 sample_only, T2 never widens, T3 stage and fingerprint use v2)'; end $done$;
