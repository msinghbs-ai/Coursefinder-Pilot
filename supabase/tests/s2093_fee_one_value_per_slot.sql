-- CF-247 s2093 one fee value per slot (COORD-S1 release 87 item 1), rolled back. On a live active course with one active 2027 international annual
-- tuition row from an approved source and no lock (picked at run time, no fixed id):
--   (1) a second active row with another key and amount is put in the same slot (the defect's shape: two active values);
--   (2) the native writer writes a new page value with a third key: it is admitted and replaces both older rows whatever their key; the slot holds
--       one active row; the receipt keeps both old values, is reversible and names both superseded rows; a neighbouring slot (another audience) is untouched;
--   (3) the same reading again is unchanged and writes nothing;
--   (4) the unchanged path with a duplicate left in the slot: the duplicate is superseded with a receipt and the live row re-confirmed;
--   (5) the same key with a new amount changes in place and the receipt keeps the old amount of that row;
--   (6) a manually locked course keeps its duplicate: the reading is unchanged and both rows stay active.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_course uuid; v_src uuid; v_f0 uuid; v_a0 numeric; v_f1 uuid; v_f3 uuid; v_f4 uuid; v_nb uuid; v_nbs text; r jsonb; v_row jsonb; e record; v_n int;
begin
  select f.id, f.course_id, f.source_id, f.amount into v_f0, v_course, v_src, v_a0
    from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id and c.lifecycle_status = 'active'
    join search.enrichment_source_gates g on g.source_id = f.source_id and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition' and g.gate_status = 'approved'
   where f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.audience = 'international' and f.fee_year = 2027 and f.campus_id is null and f.basis = 'annual'
     and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = f.course_id)
     and not exists (select 1 from pipeline.module_golden_pages p where p.provider_id = c.provider_id and p.module = 'fees' and p.retired_at is null and p.held)
     and not exists (select 1 from pipeline.work_resource_claims w where w.resource_key = security.mdg_fence_key_v1(f.course_id, 'fees') and w.state = 'active' and w.lease_until > clock_timestamp())
     and (select count(*) from catalogue.course_fees z where z.course_id = f.course_id and z.status = 'active' and z.fee_type = 'provider_current_tuition' and z.fee_year = 2027) = 1
   order by f.id limit 1;
  if v_f0 is null then raise exception 'test setup: no single-row 2027 slot'; end if;

  -- (1) the defect's shape: a second active value in the slot under another key; a neighbouring slot (domestic audience) for the untouched check
  insert into catalogue.course_fees (course_id, fee_year, audience, fee_type, amount, currency_code, basis, source_id, source_fee_key, status, notes, last_verified_at, valid_from)
  values (v_course, 2027, 'international', 'provider_current_tuition', v_a0 + 100, 'AUD', 'annual', v_src, 's2093-test:old', 'active', 's2093 test', now() - interval '1 day', current_date)
  returning id into v_f1;
  insert into catalogue.course_fees (course_id, fee_year, audience, fee_type, amount, currency_code, basis, source_id, source_fee_key, status, notes, last_verified_at, valid_from)
  values (v_course, 2027, 'domestic', 'provider_current_tuition', v_a0 + 200, 'AUD', 'annual', v_src, 's2093-test:domestic', 'active', 's2093 test', now() - interval '1 day', current_date)
  returning id, status into v_nb, v_nbs;
  if (select count(*) from catalogue.course_fees z where z.course_id = v_course and z.status = 'active' and z.fee_year = 2027 and z.fee_type = 'provider_current_tuition' and z.audience = 'international') <> 2 then
    raise exception 'test setup: the slot does not hold two active rows'; end if;

  -- (2) a new page value with a third key replaces both
  v_row := jsonb_build_object('course_id', v_course, 'fee_year', 2027, 'amount', v_a0 + 777, 'period', 'year', 'source_id', v_src,
                              'source_fee_key', 's2093-test:new', 'row_text', 's2093 test quote', 'notes', 's2093 test');
  r := security.native_fee_admit_v1(jsonb_build_array(v_row), null, 'reader_job:s2093-test');
  if r->'rows'->0->>'outcome' <> 'admitted' or (r->'rows'->0->>'replaced')::boolean is not true then raise exception 'the new value did not replace: %', r->'rows'; end if;
  select count(*) into v_n from catalogue.course_fees z where z.course_id = v_course and z.status = 'active' and z.fee_year = 2027 and z.fee_type = 'provider_current_tuition'
     and z.audience = 'international' and z.campus_id is null and z.basis = 'annual';
  if v_n <> 1 then raise exception 'the slot holds % active rows after the replacement', v_n; end if;
  if (select status from catalogue.course_fees where id = v_f0) <> 'superseded' or (select status from catalogue.course_fees where id = v_f1) <> 'superseded' then
    raise exception 'an older row of the slot is still active, whatever its key'; end if;
  if (select status from catalogue.course_fees where id = v_nb) is distinct from v_nbs then raise exception 'the neighbouring slot was touched'; end if;
  select x.* into e from pipeline.admin_control_events x where x.action = 'fee_slot_replace' and x.target = (r->'rows'->0->>'fee_id') order by x.id desc limit 1;
  if e.id is null or e.detail->>'contract' <> 'pilot_write_v1' or (e.detail->>'reversible')::boolean is not true then raise exception 'no reversible replacement receipt'; end if;
  if not (e.detail->'before' @> jsonb_build_array(jsonb_build_object('fee_id', v_f0, 'amount', v_a0)) and e.detail->'before' @> jsonb_build_array(jsonb_build_object('fee_id', v_f1, 'amount', v_a0 + 100))) then
    raise exception 'the receipt does not keep both old values: %', e.detail->'before'; end if;
  if not (e.detail->'superseded_row_ids' @> to_jsonb(array[v_f0, v_f1])) or (e.detail->'after'->>'amount')::numeric <> v_a0 + 777 then
    raise exception 'the receipt rows or new value are wrong: %', e.detail; end if;

  -- (3) the same reading again: unchanged, nothing written
  select count(*) into v_n from pipeline.admin_control_events x where x.action = 'fee_slot_replace' and x.detail->>'course_id' = v_course::text;
  r := security.native_fee_admit_v1(jsonb_build_array(v_row), null, 'reader_job:s2093-test');
  if r->'rows'->0->>'outcome' <> 'unchanged' then raise exception 'the same reading was not unchanged: %', r->'rows'; end if;
  if (select count(*) from pipeline.admin_control_events x where x.action = 'fee_slot_replace' and x.detail->>'course_id' = v_course::text) <> v_n then
    raise exception 'an unchanged reading wrote a receipt'; end if;

  -- (4) the unchanged path with a duplicate left in the slot (the 7 live courses' shape on a re-run)
  insert into catalogue.course_fees (course_id, fee_year, audience, fee_type, amount, currency_code, basis, source_id, source_fee_key, status, notes, last_verified_at, valid_from)
  values (v_course, 2027, 'international', 'provider_current_tuition', v_a0 + 300, 'AUD', 'annual', v_src, 's2093-test:dup', 'active', 's2093 test', now() - interval '1 day', current_date)
  returning id into v_f3;
  r := security.native_fee_admit_v1(jsonb_build_array(v_row), null, 'reader_job:s2093-test');
  if r->'rows'->0->>'outcome' <> 'admitted' or (r->'rows'->0->>'replaced')::boolean is not true or (select status from catalogue.course_fees where id = v_f3) <> 'superseded' then
    raise exception 'a re-run did not clear the duplicate: %', r->'rows'; end if;
  if (select count(*) from catalogue.course_fees z where z.course_id = v_course and z.status = 'active' and z.fee_year = 2027 and z.fee_type = 'provider_current_tuition' and z.audience = 'international') <> 1 then
    raise exception 'a re-run left more than one active row'; end if;

  -- (5) the same key with a new amount: changed in place, the old amount of that row kept
  r := security.native_fee_admit_v1(jsonb_build_array(v_row || jsonb_build_object('amount', v_a0 + 888)), null, 'reader_job:s2093-test');
  select x.* into e from pipeline.admin_control_events x where x.action = 'fee_slot_replace' and x.detail->>'course_id' = v_course::text order by x.id desc limit 1;
  if r->'rows'->0->>'outcome' <> 'admitted' or not (e.detail->'before' @> jsonb_build_array(jsonb_build_object('amount', v_a0 + 777, 'same_row', true))) then
    raise exception 'an in-place change did not keep the old amount: % / %', r->'rows', e.detail->'before'; end if;

  -- (6) a manually locked course keeps its duplicate
  perform set_config('cf.manual_edit', 'on', true);
  insert into catalogue.course_fees (course_id, fee_year, audience, fee_type, amount, currency_code, basis, source_id, source_fee_key, status, notes, last_verified_at, valid_from)
  values (v_course, 2027, 'international', 'provider_current_tuition', v_a0 + 400, 'AUD', 'annual', v_src, 's2093-test:locked', 'active', 's2093 test', now() - interval '1 day', current_date)
  returning id into v_f4;
  perform set_config('cf.manual_edit', '', true);
  insert into pipeline.manual_locks (entity, entity_id, field, mode) values ('course', v_course, 'fees', 'value');
  r := security.native_fee_admit_v1(jsonb_build_array(v_row || jsonb_build_object('amount', v_a0 + 888)), null, 'reader_job:s2093-test');
  if r->'rows'->0->>'outcome' <> 'unchanged' or (select status from catalogue.course_fees where id = v_f4) <> 'active' then
    raise exception 'a lock did not hold: %', r->'rows'; end if;

  raise exception 'CF-DBTEST-PASSED s2093: one value per slot, old values receipted, unchanged writes nothing, re-run clears a duplicate, in-place change kept, lock holds';
end $t$;
