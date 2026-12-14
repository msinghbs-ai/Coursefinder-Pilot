-- Guards: Engine-AdmissionSingleQueue items 7 and 8 (Platform Admin by name, 14 Dec 2026 22:55 AEDT).
-- CF-247 s1956 fixture cases. Each returns one line; run.sh compares the s1955 build ("before") with s1955 then s1956 ("after").
create function fixture.s1956_case(p text) returns text language plpgsql as $f$
declare a bigint; v text; ev uuid := '30000000-0000-0000-0000-000000000001'; c1 uuid := '40000000-0000-0000-0000-000000000001'; it uuid;
begin
  perform fixture.reset();
  truncate pipeline.d74_proved_candidates, pipeline.evidence_artifacts, catalogue.course_fees, pipeline.layer4_review_items;
  if p = 't1_proof_wait_trace' then   -- item 7: a proof wait clears run_id; the offer trace still lists the key
    perform fixture.row(2); a := fixture.item();
    perform fixture.plan(1, '{"state": "busy", "reason": "PROOF_CHECKPOINT_PENDING"}');
    perform fixture.tick();
    return (select coalesce((detail->'items')::text, '-') || ' ' || coalesce((detail->'settled')::text, '-') from pipeline.admit_stage_trace where kind = 'offer' order by id desc limit 1);
  end if;
  if p = 't2_retry_trace' then        -- item 7: an s1955 new offer clears run_id; the trace still lists the key
    perform fixture.row(2); a := fixture.item();
    perform fixture.tick();
    return (select coalesce((detail->'items')::text, '-') || ' ' || coalesce((detail->'settled')::text, '-') from pipeline.admit_stage_trace where kind = 'offer' order by id desc limit 1);
  end if;
  if p = 'r1_missing_after_admitted' then  -- PC-V73-35: a missing value is never called ADMITTED because the same job decided it earlier
    perform fixture.row(2); a := fixture.item();
    perform fixture.prior('J1', 2027, 2, 'C1', 'ADMITTED', interval '2 hours', 501);
    perform fixture.tick();
    return (select state || '/' || reason || '/' || settled_by from pipeline.admit_ready_items where id = a);
  end if;
  -- item 8: a fee proof for a year already held
  insert into pipeline.evidence_artifacts values (ev, 'sha-1', null);
  insert into pipeline.d74_proved_candidates (evidence_id, field, reporting_year, value, quote, checks, evidence_sha256)
  values (ev, 'fees', 2027, case when p = 'f4_per_session' then '{"amount": "18750", "period": "session"}' else '{"amount": "37500", "period": "year"}' end::jsonb, '2027: A$37,500 per year',
          '{"aud_value": true, "target_year": true, "basis_proved": true, "domestic_view": false, "quote_on_page": true, "period_allowed": true, "year_disclaimer": false, "international_view": true}', 'sha-1');
  insert into fixture.filled values (c1, 'fees');
  insert into catalogue.course_fees (course_id, fee_year, amount, source_fee_key, evidence_id)
  values (c1, 2027, case when p = 'f2_identical' then 37500 else 39000 end, 'held', ev);
  insert into pipeline.admit_ready_items (provider_id, job_id, field, reporting_year, evidence_id, source, source_row_id, course_id, course_checked, proof_at)
  values (fixture.k('P'), fixture.k('J1'), 'fees', 2027, ev, 'candidate', (select max(id) from pipeline.d74_proved_candidates), c1, true, now()) returning id into a;
  if p = 'f3_switch_off' then
    insert into pipeline.platform_toolset_settings (toolset_key, key, value) values ('pipeline', 'admit.fee_change_layer4_on', '0') on conflict (toolset_key, key) do update set value = excluded.value;
  end if;
  perform fixture.tick();
  update pipeline.admit_ready_items set state = 'ready', reason = null, settled_by = null where id = a;  -- offered again: no second review
  perform fixture.tick();
  delete from pipeline.platform_toolset_settings where key = 'admit.fee_change_layer4_on';
  v := (select state || '/' || coalesce(reason, '-') from pipeline.admit_ready_items where id = a)
       || ' held=' || (select string_agg(amount::text || ':' || status, ',' order by amount) from catalogue.course_fees)
       || ' layer4=' || (select count(*) from pipeline.layer4_review_items);
  if p = 'f1_changed' and to_regprocedure('security.admit_fee_change_review_v1(bigint[])') is not null then
    select id into it from pipeline.layer4_review_items limit 1;
    perform security.layer4_tuition_apply_impl(null, it, null, 'fixture approval');
    v := v || ' approved=' || (select string_agg(amount::text || ':' || status, ',' order by amount) from catalogue.course_fees);
  end if;
  return v;
end $f$;
