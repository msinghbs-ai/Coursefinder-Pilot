-- CF-247 s2155 A READY key no writer took is not the source baseline; the stranded keys are re-routed once (COORD-S1 release 136, Adelaide),
-- rolled back.
--   (1) the Adelaide 117265C fee key's latest READY (its cycle's write scope left the course out) is not taken;
--   (2) negative control: a fee key whose latest READY a writer took, with an active value for its year, still routes UNCHANGED_EVIDENCE on the
--       same content;
--   (3) the pass counts the stranded keys (whole platform and Adelaide) and, applied to Adelaide, re-routes 117265C, 115957B and 119283G READY
--       with the reason baseline_not_written, in one receipt;
--   (4) a second check of 117265C's same content stays READY (baseline_not_written) while no writer has taken it.
-- A missing prerequisite fails the test (s2155-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_prov uuid; v_a uuid; v_b uuid; v_c uuid; k record; r jsonb; v_all jsonb; v_adl jsonb; v_app jsonb; n int; v_neg record;
begin
  select c.provider_id, c.id into v_prov, v_a from catalogue.courses c where c.course_code = '117265C' and c.lifecycle_status = 'active';
  select c.id into v_b from catalogue.courses c where c.course_code = '115957B' and c.lifecycle_status = 'active' and c.provider_id = v_prov;
  select c.id into v_c from catalogue.courses c where c.course_code = '119283G' and c.lifecycle_status = 'active' and c.provider_id = v_prov;
  if v_a is null or v_b is null or v_c is null then raise exception 's2155-setup: 117265C, 115957B or 119283G is not an active Adelaide course'; end if;
  select o.* into k from pipeline.source_check_outcomes o join pipeline.entity_completeness e
      on e.entity_type = o.entity_type and e.entity_id = o.entity_id and e.domain = o.domain and e.scope_key = o.scope_key
   where o.entity_type = 'course' and o.entity_id = v_a and o.domain = 'fees' and o.routed = 'READY'
     and e.scope_payload ->> 'fee_type' = 'provider_current_tuition' and e.scope_payload ->> 'fee_year' = '2027'
   order by o.id desc limit 1;
  if k.id is null then raise exception 's2155-setup: 117265C has no READY fee check'; end if;
  -- (1)
  if security.mdg_ready_taken_v1(k.id) then raise exception '(1) the out-of-scope READY of 117265C counts as taken (outcome %)', k.id; end if;
  -- (2)
  select l.* into v_neg
    from (select distinct o.entity_type, o.entity_id, o.domain, o.scope_key from pipeline.source_check_outcomes o
           where o.routed = 'UNCHANGED_EVIDENCE' and o.domain = 'fees' and o.entity_type = 'course' and o.recorded_at > now() - interval '2 days'
           limit 400) kk
    cross join lateral (select o.* from pipeline.source_check_outcomes o where o.entity_type = kk.entity_type and o.entity_id = kk.entity_id
                          and o.domain = kk.domain and o.scope_key = kk.scope_key order by o.id desc limit 1) l
    cross join lateral (select o.id from pipeline.source_check_outcomes o where o.entity_type = kk.entity_type and o.entity_id = kk.entity_id
                          and o.domain = kk.domain and o.scope_key = kk.scope_key and o.routed = 'READY' order by o.id desc limit 1) rd
    join pipeline.entity_completeness e on e.entity_type = kk.entity_type and e.entity_id = kk.entity_id and e.domain = kk.domain and e.scope_key = kk.scope_key
   where l.routed = 'UNCHANGED_EVIDENCE' and l.evidence_id is not null and security.mdg_ready_taken_v1(rd.id)
     and e.scope_payload ->> 'fee_year' = '2027'
     and exists (select 1 from catalogue.course_fees f where f.course_id = kk.entity_id and f.status = 'active' and f.fee_year = 2027
                   and f.audience is not distinct from e.scope_payload ->> 'audience' and f.fee_type is not distinct from e.scope_payload ->> 'fee_type')
   limit 1;
  if v_neg.id is null then raise exception 's2155-setup: no taken fee key with an admitted 2027 value to use as the negative control'; end if;
  r := security.mdg_source_outcome_v1(v_neg.entity_type, v_neg.entity_id, v_neg.domain, v_neg.scope_key, 'changed',
         jsonb_build_object('content_sha256', v_neg.content_sha256, 'evidence_id', v_neg.evidence_id, 'source_url', v_neg.source_url, 'field_mask', v_neg.field_mask));
  if r ->> 'routed' is distinct from 'UNCHANGED_EVIDENCE' then raise exception '(2) the negative control did not stay UNCHANGED_EVIDENCE: %', r; end if;
  -- (3)
  v_all := security.mdg_stranded_reroute_v1(null, false, null, null);
  v_adl := security.mdg_stranded_reroute_v1(array[v_prov], false, null, null);
  if coalesce((v_adl #>> '{stranded,fees}')::int, 0) < 3 then raise exception '(3) the dry count holds fewer than the three Adelaide fee keys: %', v_adl; end if;
  v_app := security.mdg_stranded_reroute_v1(array[v_prov], true, 's2155 rolled-back test', 's1-build-test');
  if coalesce((v_app ->> 'ready')::int, 0) < 3 or v_app ->> 'receipt' is null then raise exception '(3) the pass did not re-route the Adelaide keys: %', v_app; end if;
  select count(*) into n from (select distinct on (o.entity_id) o.entity_id, o.routed, o.reason from pipeline.source_check_outcomes o
                                 join pipeline.entity_completeness e on e.entity_type = o.entity_type and e.entity_id = o.entity_id and e.domain = o.domain and e.scope_key = o.scope_key
                                where o.entity_type = 'course' and o.entity_id in (v_a, v_b, v_c) and o.domain = 'fees'
                                  and e.scope_payload ->> 'fee_type' = 'provider_current_tuition' and e.scope_payload ->> 'fee_year' = '2027'
                                order by o.entity_id, o.id desc) z
   where z.routed = 'READY' and z.reason = 'baseline_not_written';
  if n <> 3 then raise exception '(3) % of the three Adelaide keys are READY baseline_not_written', n; end if;
  -- (4)
  select o.* into k from pipeline.source_check_outcomes o where o.entity_type = 'course' and o.entity_id = v_a and o.domain = 'fees'
     and o.scope_key = k.scope_key order by o.id desc limit 1;
  r := security.mdg_source_outcome_v1(k.entity_type, k.entity_id, k.domain, k.scope_key, 'changed',
         jsonb_build_object('content_sha256', k.content_sha256, 'evidence_id', k.evidence_id, 'source_url', k.source_url, 'field_mask', k.field_mask));
  if r ->> 'routed' is distinct from 'READY' or r ->> 'reason' is distinct from 'baseline_not_written' then
    raise exception '(4) the same content of an untaken key did not stay READY: %', r;
  end if;
  raise exception 'CF-DBTEST-PASSED s2155 all=% adelaide=% applied=%', v_all -> 'stranded', v_adl -> 'stranded', v_app - 'receipt';
end $t$;
