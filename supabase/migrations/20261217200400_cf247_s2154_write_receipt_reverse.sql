-- CF-247 s2154 Engine-ReaderGateMaintenance: a governed, receipt-keyed reverse route for a reversible page write whose own signed read no longer
-- proves it (COORD-S1 release 135 (a), P0, 22 Dec 2026 12:38; release 134 (a), P0, 22 Dec 2026 11:40).
--   * Fault (live, 22 Dec 2026 14:30 AEDT). An Admit now cycle under a mapping version since retired wrote fee_slot_replace receipts that superseded
--     an international schedule row with an amount the page prints for another audience. Each receipt is reversible and carries reverse.reactivate
--     with the exact prior row, but security.d74_receipt_withdraw_v1 accepts only D74 insert receipts, and no route reverses fee_slot_replace or an
--     admit_now_intake_fill receipt. Switching the mapping back stops new writes; it does not restore the rows.
--   * Fix: security.write_receipt_reverse_v1(receipt, reason, lane) reverses one receipt of an action listed in the setting
--     receipt_reverse.actions (pipeline toolset; fee_slot_replace and admit_now_intake_fill at start), in one fenced transaction:
--       - only a pilot_write_v1 receipt marked reversible, whose reverse block names no in-place restore (refused restore_not_supported);
--       - refused locked (a manual lock on the course for the field), not_active (the written row is no longer active), newer_row (a later receipt
--         names the row, or a newer row sits in the fee slot), prior_row_changed (a prior row is not superseded in the same slot with the same amount),
--         prior_evidence_gone (a prior row's evidence no longer stands), no_signed_read, identity_not_proved;
--       - the fault is proved from the newest signed, fenced fields_v1 read of the written row's own stored bytes: for a fee, the read no longer gives
--         the written amount for the slot's year and audience; for an intake, the read has no entry for the written date. A read that still proves the
--         written value is refused no_fault_proved: the route never withdraws a value the page still proves;
--       - the write withdraws the written row (fees inactive, intakes withdrawn) and reactivates exactly the prior rows the receipt names; the reversal
--         is itself a reversible pilot_write_v1 receipt (write_receipt_reverse, keeping the whole old row); a second call on the same receipt answers
--         already, with the first reversal's event; a refusal is recorded (write_receipt_reverse_refused);
--       - search is republished for the course and field, and Website v3 and Zoho v3 are read back: answered, the withdrawn value shown only when
--         another active row still holds it, and for a fee each reactivated amount shown.
-- No catalogue value: no university, address, course code, amount or date in this file. G3 untouched (the consumers are only read). Nothing dropped
-- or deleted. One setting (receipt_reverse.actions, a list). No job, no schedule.
-- Replaces: nothing (no route reversed these receipts)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2154-write-receipt-reverse-contract.spec.mjs; supabase/tests/s2154_write_receipt_reverse.sql (rolled back)

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, unit, sort, section, used_by)
select 'pipeline', 'receipt_reverse.actions', 'Receipt reverse: receipt kinds',
       'The admin event actions whose reversible page-write receipts the governed receipt reverse route may reverse (release 135 (a)).',
       'list', '["fee_slot_replace", "admit_now_intake_fill"]'::jsonb, 'receipt kinds', 3661, 'D74', 'security.write_receipt_reverse_v1'
where not exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'receipt_reverse.actions');

create or replace function security.write_receipt_reverse_readback_v1(p_field text, p_value text, p_still boolean, p_prior text[], p_web jsonb, p_zoho jsonb)
returns jsonb language sql immutable set search_path to '' as $f$
  -- CF-247 s2154: both consumers answered with their course item; the withdrawn value shows exactly when another active row still holds it; each
  -- reactivated fee amount shows. A failed or missing answer is never ok.
  with a as (
    select jsonb_typeof(p_web -> 'item') = 'object' and not (p_web ? 'error') web_ok,
           jsonb_typeof(p_zoho -> 'item') = 'object' and not (p_zoho ? 'error') zoho_ok,
           case p_field when 'intakes' then
             array(select t ->> 'start_date' from jsonb_array_elements(case when jsonb_typeof(p_web #> '{item,intakes}') = 'array' then p_web #> '{item,intakes}' else '[]'::jsonb end) t)
           else array(select trim_scale((x #>> '{}')::numeric)::text from jsonb_path_query(coalesce(p_web, '{}'::jsonb), 'lax $.item.**.amount') x where jsonb_typeof(x) = 'number') end web_vals,
           case p_field when 'intakes' then
             array(select t ->> 'start_date' from jsonb_array_elements(case when jsonb_typeof(p_zoho #> '{item,intakes}') = 'array' then p_zoho #> '{item,intakes}' else '[]'::jsonb end) t)
           else array(select trim_scale((x #>> '{}')::numeric)::text from jsonb_path_query(coalesce(p_zoho, '{}'::jsonb), 'lax $.item.**.amount') x where jsonb_typeof(x) = 'number') end zoho_vals)
  select jsonb_build_object('another_active_row_holds_value', coalesce(p_still, false), 'website_answered', web_ok, 'zoho_answered', zoho_ok,
                            'website_shows_withdrawn', p_value = any (web_vals), 'zoho_shows_withdrawn', p_value = any (zoho_vals),
                            'website_shows_reactivated', coalesce(p_prior, '{}') <@ web_vals, 'zoho_shows_reactivated', coalesce(p_prior, '{}') <@ zoho_vals,
                            'ok', web_ok and zoho_ok and p_still is not null
                                  and (p_value = any (web_vals)) = p_still and (p_value = any (zoho_vals)) = p_still
                                  and coalesce(p_prior, '{}') <@ web_vals and coalesce(p_prior, '{}') <@ zoho_vals)
    from a
$f$;
comment on function security.write_receipt_reverse_readback_v1(text, text, boolean, text[], jsonb, jsonb) is
  'CF-247 s2154: both-consumer read-back of a receipt reversal (withdrawn value, reactivated fee amounts).';

create or replace function security.write_receipt_reverse_v1(p_receipt bigint, p_reason text, p_lane text)
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2154 (COORD-S1 releases 134 (a) and 135 (a)): reverse one reversible page-write receipt whose own signed read no longer proves the written
-- value; withdraw the written row, reactivate exactly the prior rows the receipt names, receipt the reversal, publish, read both consumers back.
declare
  e pipeline.admin_control_events; d jsonb; v_why text; v_field text; v_row uuid; v_course uuid; c catalogue.courses;
  fr catalogue.course_fees; ir catalogue.course_intakes; v_before jsonb; v_ev uuid; v_job uuid; v_out jsonb; v_fault text;
  v_prior uuid[] := '{}'; v_prior_amt text[] := '{}'; p jsonb; px catalogue.course_fees; v_n int; v_f jsonb; v_event bigint; v_prev bigint;
  v_pub jsonb; w jsonb; z jsonb; v_still boolean; v_value text; v_amt numeric; v_year int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if p_receipt is null or nullif(btrim(p_reason), '') is null or nullif(btrim(p_lane), '') is null then
    raise exception 'INVALID_INPUT: the receipt, a reason and the lane are required' using errcode = '22023';
  end if;
  loop  -- one pass; each check leaves with its reason
    select * into e from pipeline.admin_control_events where id = p_receipt;
    if e.id is null then v_why := 'unknown_receipt'; exit; end if;
    d := e.detail;
    if not (e.action = any (array(select jsonb_array_elements_text(security.pipeline_list_v1('receipt_reverse.actions', '[]'::jsonb)))))
       or d ->> 'contract' is distinct from 'pilot_write_v1' or (d ->> 'reversible') is distinct from 'true'
       or d ->> 'table' not in ('catalogue.course_fees', 'catalogue.course_intakes') then
      v_why := 'not_a_reversible_receipt'; exit;
    end if;
    -- idempotent: a receipt already reversed answers with the first reversal
    select r.id into v_prev from pipeline.admin_control_events r
     where r.action = 'write_receipt_reverse' and r.detail ->> 'receipt_id' = p_receipt::text order by r.id limit 1;
    if v_prev is not null then
      return jsonb_build_object('reversed', true, 'already', true, 'receipt', p_receipt, 'reversal_event', v_prev);
    end if;
    if jsonb_typeof(d #> '{reverse,restore}') in ('object', 'array') then v_why := 'restore_not_supported'; exit; end if;
    if not pg_input_is_valid(d ->> 'row_id', 'uuid') or not pg_input_is_valid(d ->> 'course_id', 'uuid') then v_why := 'no_row_named'; exit; end if;
    v_row := (d ->> 'row_id')::uuid; v_course := (d ->> 'course_id')::uuid;
    v_field := case d ->> 'table' when 'catalogue.course_fees' then 'fees' else 'intakes' end;
    select * into c from catalogue.courses where id = v_course;
    if c.id is null then v_why := 'unknown_course'; exit; end if;
    if exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = v_course
                  and m.field = any (case v_field when 'fees' then array['tuition', 'fees', 'all'] else array['intakes', 'all'] end)) then
      v_why := 'locked'; exit;
    end if;
    -- a later receipt that names the row (a newer write or change of it) is never reversed over
    if exists (select 1 from pipeline.admin_control_events l where l.id > e.id and l.target = v_row::text
                  and l.action not in ('write_receipt_reverse_refused')) then
      v_why := 'newer_row'; exit;
    end if;
    if v_field = 'fees' then
      select * into fr from catalogue.course_fees where id = v_row and course_id = v_course for update;
      if fr.id is null or fr.status is distinct from 'active' then v_why := 'not_active'; exit; end if;
      if exists (select 1 from catalogue.course_fees x where x.course_id = fr.course_id and x.id <> fr.id and x.created_at > e.created_at
                    and x.audience is not distinct from fr.audience and x.fee_type = fr.fee_type and x.fee_year is not distinct from fr.fee_year
                    and x.campus_id is not distinct from fr.campus_id and x.basis is not distinct from fr.basis) then
        v_why := 'newer_row'; exit;
      end if;
      -- the prior rows: each still superseded, in the same slot, with the amount the receipt kept, on evidence that still stands
      for p in select * from jsonb_array_elements(case when jsonb_typeof(d #> '{reverse,reactivate}') = 'array' then d #> '{reverse,reactivate}' else '[]'::jsonb end) loop
        if not pg_input_is_valid(p ->> 'fee_id', 'uuid') then v_why := 'prior_row_changed'; exit; end if;
        select * into px from catalogue.course_fees x where x.id = (p ->> 'fee_id')::uuid for update;
        if px.id is null or px.status is distinct from 'superseded' or px.course_id <> fr.course_id
           or px.audience is distinct from fr.audience or px.fee_type is distinct from fr.fee_type or px.fee_year is distinct from fr.fee_year
           or px.campus_id is distinct from fr.campus_id or px.basis is distinct from fr.basis
           or px.amount is distinct from (p ->> 'amount')::numeric then
          v_why := 'prior_row_changed'; exit;
        end if;
        if px.evidence_id is not null and not exists (select 1 from pipeline.evidence_artifacts a where a.id = px.evidence_id
                                                         and (a.valid_to is null or a.valid_to > now())) then
          v_why := 'prior_evidence_gone'; exit;
        end if;
        v_prior := v_prior || px.id; v_prior_amt := v_prior_amt || trim_scale(px.amount)::text;
      end loop;
      if v_why is not null then exit; end if;
      v_ev := fr.evidence_id; v_before := to_jsonb(fr); v_value := trim_scale(fr.amount)::text;
    else
      select * into ir from catalogue.course_intakes where id = v_row and course_id = v_course for update;
      if ir.id is null or ir.status is distinct from 'active' then v_why := 'not_active'; exit; end if;
      if ir.start_date is null then v_why := 'no_date'; exit; end if;
      v_ev := ir.evidence_id; v_before := to_jsonb(ir); v_value := ir.start_date::text;
    end if;
    -- the fault, proved from the newest successful fields_v1 read of the written row's own stored bytes, fenced by its own job
    select r.job_id, r.output into v_job, v_out
      from pipeline.reader_job_results r join pipeline.evidence_artifacts a on a.id = r.evidence_id and r.evidence_sha256 = a.content_hash
     where r.evidence_id = v_ev and r.route = 'fields_v1' and r.status = 'ok'
       and exists (select 1 from pipeline.reader_job_items it where it.job_id = r.job_id and it.evidence_id = r.evidence_id and it.route = r.route
                     and it.result_reader_version = r.reader_version and it.fenced)
     order by r.recorded_at desc limit 1;
    if v_job is null then v_why := 'no_signed_read'; exit; end if;
    -- that read is the course's own page (it prints the course's own code)
    if upper(coalesce(v_out ->> 'cricos', '')) <> upper(coalesce(c.course_code, ''))
       and not exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(v_out -> 'cricos_codes') = 'array' then v_out -> 'cricos_codes' else '[]'::jsonb end) cc
                        where upper(cc) = upper(c.course_code)) then
      v_why := 'identity_not_proved'; exit;
    end if;
    if v_field = 'fees' then
      v_amt := case when jsonb_typeof(v_out #> '{fee,amount}') = 'number' then (v_out #>> '{fee,amount}')::numeric end;
      v_year := case when jsonb_typeof(v_out #> '{fee,year}') = 'number' then (v_out #>> '{fee,year}')::int end;
      if v_out ->> 'fee_status' = 'read' and v_amt = fr.amount and v_year is not distinct from fr.fee_year
         and coalesce((v_out ->> 'international_view')::boolean, false) = (fr.audience = 'international') then
        v_why := 'no_fault_proved'; exit;
      end if;
      v_fault := 'not_reproduced: fee_status ' || coalesce(v_out ->> 'fee_status', 'none') || ', amount ' || coalesce(v_amt::text, 'none')
                 || ', year ' || coalesce(v_year::text, 'none') || ', international_view ' || coalesce(v_out ->> 'international_view', 'none');
    else
      select count(*) into v_n
        from jsonb_array_elements(case when jsonb_typeof(v_out -> 'intakes') = 'array' then v_out -> 'intakes' else '[]'::jsonb end) x
       where x ->> 'date' = ir.start_date::text;
      if v_n > 0 then v_why := 'no_fault_proved'; exit; end if;
      v_fault := 'not_reproduced: the read has no entry for the written date';
    end if;
    -- the write, under the course's field fence
    v_f := security.mdg_governed_begin_v1('receipt_reverse:' || p_receipt, array[v_course], array[v_field], null);
    if not (coalesce(v_f -> 'claimed', '[]'::jsonb) ? v_course::text) then
      perform security.mdg_governed_end_v1(v_f, 'write_receipt_reverse_fenced'); v_why := 'fenced'; exit;
    end if;
    perform security.mdg_present_v1(v_f);
    if v_field = 'fees' then
      update catalogue.course_fees set status = 'inactive', updated_at = now(),  -- fixed: course_fees has no withdrawn status (check constraint)
             notes = coalesce(notes, '') || ' | withdrawn by receipt reverse of ' || p_receipt::text || ' (s2154)'
       where id = v_row and status = 'active';
      update catalogue.course_fees set status = 'active', updated_at = now(),
             notes = coalesce(notes, '') || ' | reactivated by receipt reverse of ' || p_receipt::text || ' (s2154)'
       where id = any (v_prior) and status = 'superseded';
      get diagnostics v_n = row_count;
      if v_n <> cardinality(v_prior) then raise exception 'RECEIPT_REVERSE: a prior row changed during the reversal' using errcode = 'P0001'; end if;
      v_still := exists (select 1 from catalogue.course_fees o where o.course_id = v_course and o.status = 'active' and o.amount = fr.amount and o.id <> v_row);
    else
      update catalogue.course_intakes set status = 'withdrawn' where id = v_row and status = 'active';
      v_still := exists (select 1 from catalogue.course_intakes o where o.course_id = v_course and o.status = 'active' and o.start_date = ir.start_date);
    end if;
    insert into pipeline.admin_control_events (area, action, target, detail)
    values (v_field, 'write_receipt_reverse', v_row::text,
            jsonb_build_object('contract', 'pilot_write_v1', 'by', p_lane, 'reason', p_reason, 'receipt_id', p_receipt, 'receipt_action', e.action,
                               'table', d ->> 'table', 'field', v_field, 'write', 'reverse', 'row_id', v_row, 'course_id', v_course,
                               'provider_id', c.provider_id, 'fault', v_fault, 'job', v_job, 'evidence_id', v_ev,
                               'before', v_before, 'after', jsonb_build_object('status', case v_field when 'fees' then 'inactive' else 'withdrawn' end),
                               'reactivated', to_jsonb(v_prior), 'reversible', true,
                               'reverse', jsonb_build_object('reactivate', v_row, 'deactivate', to_jsonb(v_prior)),
                               'decision', 'COORD-S1 releases 134 (a) and 135 (a): a reversible page write whose own signed read no longer proves it is reversed through a governed route'))
    returning id into v_event;
    perform security.mdg_governed_end_v1(v_f, 'write_receipt_reverse');
    v_pub := security.gdam_publish_v1(array[v_course], 'courses', v_field);
    begin w := public.website_v3_course(c.course_code, 'IN'); exception when others then w := null; end;
    begin z := public.zoho_v3_course(c.course_code); exception when others then z := null; end;
    return jsonb_build_object('reversed', true, 'receipt', p_receipt, 'reversal_event', v_event, 'field', v_field, 'row_id', v_row,
                              'course_id', v_course, 'fault', v_fault, 'job', v_job, 'reactivated', to_jsonb(v_prior), 'publish', v_pub,
                              'consumers', security.write_receipt_reverse_readback_v1(v_field, v_value, v_still,
                                             case v_field when 'fees' then v_prior_amt end, w, z)
                                           || jsonb_build_object('publisher', v_pub ->> 'publisher'));
  end loop;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values (coalesce(v_field, 'pipeline'), 'write_receipt_reverse_refused', p_receipt::text,
          jsonb_build_object('reason', v_why, 'lane', p_lane, 'note', p_reason, 'receipt_id', p_receipt));
  return jsonb_build_object('reversed', false, 'receipt', p_receipt, 'refused', v_why);
end $f$;
comment on function security.write_receipt_reverse_v1(bigint, text, text) is
  'CF-247 s2154: reverse one reversible page-write receipt (setting receipt_reverse.actions) whose own signed read no longer proves the written value.';
revoke all on function security.write_receipt_reverse_v1(bigint, text, text) from public, anon, authenticated;
revoke all on function security.write_receipt_reverse_readback_v1(text, text, boolean, text[], jsonb, jsonb) from public, anon, authenticated;
