-- CF-247 s2112 unchanged evidence that differs from the canonical fee, or a duplicate slot, reaches the governed writer (COORD-S1 release 95 §3),
-- rolled back. SAE 105481E is found by its registry code; its bound evidence is the copy that signs the 2027 annual fee. Every change is planted
-- inside a sub-block that is rolled back.
--   (1) the helper: the duplicate 2027 annual slot needs the writer; with the slot cleared to the signed value it does not; a changed canonical
--       amount (one row) needs it again;
--   (2) the cycle start: the course's unchanged fees key is counted fees:UNCHANGED_EVIDENCE_CANONICAL_DIFFERS and its stored page is an item of a
--       fees-only reader job of the cycle; with the slot cleared, the key stays UNCHANGED_EVIDENCE and no job reads the page;
--   (3) the governed writer, given the signed reading: one active 2027 annual row at the signed amount, the other value superseded and kept in
--       the fee_slot_replace receipt; run again, the equal value with one row is unchanged and writes no receipt.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare cid uuid; pv uuid; ev uuid; amt numeric; keep uuid; other uuid; other_amt numeric; v jsonb; n int; rc jsonb; src uuid; skey text;
        jobs uuid[]; dom jsonb; n_diff1 int; k1 int;
begin
  select c.id, c.provider_id, g.evidence_id into cid, pv, ev
    from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound'
   where c.course_code = '105481E' and c.lifecycle_status = 'active';
  if cid is null then raise exception 'test setup: SAE 105481E is not bound'; end if;
  select (x->>'amount')::numeric into amt
    from (select r.output from pipeline.reader_job_item_results r where r.evidence_id = ev and r.status = 'ok' and r.route = 'fields_v1' order by r.recorded_at desc limit 1) o,
         jsonb_array_elements(o.output->'d74_proof'->'rows') x
   where x->>'field' = 'fees' and x->'checks'->'quote_on_page' = 'true'::jsonb limit 1;
  if amt is null then raise exception 'test setup: no signed fee for the bound evidence'; end if;
  select f.id, f.source_id, f.source_fee_key into keep, src, skey from catalogue.course_fees f
   where f.course_id = cid and f.status = 'active' and f.fee_year = 2027 and f.basis = 'annual' and f.amount = amt limit 1;
  select f.id, f.amount into other, other_amt from catalogue.course_fees f
   where f.course_id = cid and f.status = 'active' and f.fee_year = 2027 and f.basis = 'annual' and f.amount <> amt limit 1;
  if keep is null or other is null then raise exception 'test setup: the 2027 annual slot does not hold the signed value and another value'; end if;

  -- (1) the helper
  if not security.fee_canonical_differs_v1(cid, ev) then raise exception '(1) the duplicate slot was not reported'; end if;
  begin
    update catalogue.course_fees set status = 'superseded' where id = other;
    if security.fee_canonical_differs_v1(cid, ev) then raise exception '(1) an equal value in a one-row slot was reported'; end if;
    update catalogue.course_fees set amount = amt - 1 where id = keep;
    if not security.fee_canonical_differs_v1(cid, ev) then raise exception '(1) a canonical amount that differs from the signed fee was not reported'; end if;
    raise exception 's2112-undo';
  exception when raise_exception then if sqlerrm <> 's2112-undo' then raise; end if;
  end;

  -- (2) the cycle start hands the key to a fees-only reader job of the stored page
  begin
    -- the key's last comparable check is this content hash, so the source outcome is UNCHANGED_EVIDENCE
    insert into pipeline.source_check_outcomes (entity_type, entity_id, domain, scope_key, outcome, routed, reason, field_mask, evidence_id, content_sha256, checked_at)
    select c.entity_type, c.entity_id, c.domain, c.scope_key, 'changed', 'READY', 'changed', c.target_mask, ev, e.content_hash, now()
      from pipeline.entity_completeness c, pipeline.evidence_artifacts e where c.entity_id = cid and c.domain = 'fees' and e.id = ev;
    v := security.mdg_cycle_start_v1(array[pv], 's2112 rolled-back test');
    n_diff1 := coalesce((v #>> '{sources,fees:UNCHANGED_EVIDENCE_CANONICAL_DIFFERS}')::int, 0);
    select count(*) into k1 from pipeline.mdg_burst_cohort c where c.burst_id = (v #>> '{bursts,fees,burst_id}')::uuid and c.entity_id = cid;
    if k1 < 1 or n_diff1 < k1 then raise exception '(2) the differing key was not counted (% of % keys): %', n_diff1, k1, v->'sources'; end if;
    jobs := array(select (x #>> '{}')::uuid from jsonb_array_elements(v->'jobs') x);
    dom := v->'job_domains';
    -- a job's items are its input manifest (pipeline.reader_job_manifests) until the reader opens it; a reused reading is an item at once
    if not exists (select 1 from pipeline.reader_job_manifests m cross join lateral jsonb_array_elements(m.items) x
                    where m.job_id = any (jobs) and x->>'evidence_id' = ev::text and dom->>(m.job_id::text) in ('fees', 'both'))
       and not exists (select 1 from pipeline.reader_job_items i where i.job_id = any (jobs) and i.evidence_id = ev and dom->>(i.job_id::text) in ('fees', 'both')) then
      raise exception '(2) no fees reader job of the cycle reads the stored page: %', v; end if;
    raise exception 's2112-undo:%:%', n_diff1, k1;
  exception when raise_exception then
    if sqlerrm not like 's2112-undo:%' then raise; end if;
    n_diff1 := split_part(sqlerrm, ':', 2)::int; k1 := split_part(sqlerrm, ':', 3)::int;
  end;
  begin
    update catalogue.course_fees set status = 'superseded' where id = other;
    -- the same unchanged content hash
    insert into pipeline.source_check_outcomes (entity_type, entity_id, domain, scope_key, outcome, routed, reason, field_mask, evidence_id, content_sha256, checked_at)
    select c.entity_type, c.entity_id, c.domain, c.scope_key, 'changed', 'READY', 'changed', c.target_mask, ev, e.content_hash, now()
      from pipeline.entity_completeness c, pipeline.evidence_artifacts e where c.entity_id = cid and c.domain = 'fees' and e.id = ev;
    v := security.mdg_cycle_start_v1(array[pv], 's2112 rolled-back test (control)');
    -- the other courses of the university are as before; only this course's keys leave the differing count
    if coalesce((v #>> '{sources,fees:UNCHANGED_EVIDENCE_CANONICAL_DIFFERS}')::int, 0) <> n_diff1 - k1 then
      raise exception '(2) an equal one-row slot was counted differing (expected %): %', n_diff1 - k1, v->'sources'; end if;
    jobs := array(select (x #>> '{}')::uuid from jsonb_array_elements(v->'jobs') x);
    dom := v->'job_domains';
    if exists (select 1 from pipeline.reader_job_manifests m cross join lateral jsonb_array_elements(m.items) x
                where m.job_id = any (jobs) and x->>'evidence_id' = ev::text and dom->>(m.job_id::text) = 'fees')
       or exists (select 1 from pipeline.reader_job_items i where i.job_id = any (jobs) and i.evidence_id = ev and dom->>(i.job_id::text) = 'fees') then
      raise exception '(2) an unchanged equal page was read in a fees-only job'; end if;
    raise exception 's2112-undo';
  exception when raise_exception then if sqlerrm <> 's2112-undo' then raise; end if;
  end;

  -- (3) the governed writer, given the signed reading
  begin
    v := security.native_fee_admit_v1(jsonb_build_array(jsonb_build_object(
           'course_id', cid, 'fee_year', 2027, 'audience', 'international', 'fee_type', 'provider_current_tuition', 'amount', amt, 'period', 'year',
           'currency_code', 'AUD', 'source_id', src, 'source_fee_key', skey, 'evidence_id', ev, 'read_at', now(), 'row_text', 's2112 rolled-back test')),
         null, 'reader_job:s2112-test');
    select count(*) into n from catalogue.course_fees f where f.course_id = cid and f.status = 'active' and f.fee_year = 2027 and f.basis = 'annual';
    if n <> 1 or not exists (select 1 from catalogue.course_fees f where f.id = keep and f.status = 'active' and f.amount = amt) then
      raise exception '(3) the slot does not hold one active row at the signed amount: % rows; %', n, v; end if;
    select e.detail into rc from pipeline.admin_control_events e where e.action = 'fee_slot_replace' and e.target = keep::text order by e.id desc limit 1;
    if rc is null or not exists (select 1 from jsonb_array_elements(rc->'before') b where (b->>'fee_id')::uuid = other and (b->>'amount')::numeric = other_amt) then
      raise exception '(3) the receipt does not keep the superseded value: %', rc; end if;
    select count(*) into n from pipeline.admin_control_events e where e.action = 'fee_slot_replace' and e.target = keep::text;
    v := security.native_fee_admit_v1(jsonb_build_array(jsonb_build_object(
           'course_id', cid, 'fee_year', 2027, 'audience', 'international', 'fee_type', 'provider_current_tuition', 'amount', amt, 'period', 'year',
           'currency_code', 'AUD', 'source_id', src, 'source_fee_key', skey, 'evidence_id', ev, 'read_at', now(), 'row_text', 's2112 rolled-back test')),
         null, 'reader_job:s2112-test');
    if v #>> '{rows,0,outcome}' is distinct from 'unchanged' then raise exception '(3) the equal one-row value was not unchanged: %', v->'rows'; end if;
    if (select count(*) from pipeline.admin_control_events e where e.action = 'fee_slot_replace' and e.target = keep::text) <> n then
      raise exception '(3) the unchanged value wrote a receipt'; end if;
    raise exception 's2112-undo';
  exception when raise_exception then if sqlerrm <> 's2112-undo' then raise; end if;
  end;

  raise exception 'CF-DBTEST-PASSED s2112: a duplicate or differing canonical fee behind unchanged evidence is read again from the stored page in a fees job and the governed writer leaves one row at the signed value with the old one receipted; an equal one-row slot stays unchanged';
end $t$;
