-- CF-247 s2206 FeeSchedule-BasisAsRegistered (COORD-S1 release 265 sections 2 and 3), rolled back. No university, source, row id, address, code or amount
-- is written here: the fixture is a live fee-list row written by its list's verified route, found by query; its registration is changed only inside
-- this transaction. The real writer (public.svc_fee_schedule_apply), the label route and the real validator run; no outcome is injected.
--   (A) an indicative list over the live annual row of the same amount: the same row now carries indicative_annual and a note that says so; one live
--       fee for the course;
--   (B) an annual list: unchanged, annual with the annual note;
--   (C) the label route: preview writes nothing; apply corrects the label, writes one receipt citing the one it corrects, queues the refresh; the real
--       validator judges the new receipt (never invalid); a second apply answers already_as_registered and writes nothing;
--   (D) refusals: another family, a row changed after its receipt (manual locks are never written by a test: the lock check is guarded by the spec);
--   (E) preview only over today's live rows whose label differs from their registration inside the family: reported, nothing written.
-- Each case is undone by its own raised marker; the whole run ends with CF-DBTEST-PASSED (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare c record; fx record; v_code text; r jsonb; v_n0 bigint; v_n1 bigint; v_row catalogue.course_fees; v_new bigint; v_e text := ''; v_ids uuid[];
begin
  if security.pilot_write_validator_md5_v1() <> '1c92e4add6b3bc266114261881856a20' then raise exception 's2206 (0): the validator md5 changed'; end if;

  -- fixture: an active annual-family row whose latest receipt is its list's verified write and equals it, under an active unrestricted registration
  for c in select f.id fee_id, f.course_id, f.amount, f.fee_year, f.source_id, rg.schedule_key, rg.provider_cricos, rg.url, ev.storage_path, ev.content_hash,
                  s.provider_id
             from catalogue.course_fees f
             join pipeline.sources s on s.id = f.source_id and s.source_type = 'provider_fee_schedule' and s.status = 'active'
             join lateral (select e.id, e.created_at, e.detail from pipeline.admin_control_events e
                            where e.action = 'pilot_write_v1' and e.area = 'fees' and e.detail->>'row_id' = f.id::text order by e.id desc limit 1) rc on true
             join pipeline.fee_schedule_registrations rg on rg.schedule_key = rc.detail->>'schedule' and rg.fee_year = f.fee_year and rg.state = 'active'
                                                       and rg.basis = 'annual' and not coalesce(rg.authorised_scope_required, false)
             join pipeline.evidence_artifacts ev on ev.id = f.evidence_id and ev.content_hash ~ '^[0-9a-f]{64}$' and coalesce(ev.storage_path, '') <> ''
            where f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.basis = 'annual' and f.audience = 'international'
              and rc.detail->>'method' = 'schedule_verified' and rc.detail->>'source_id' = f.source_id::text and f.updated_at <= rc.created_at
              and security.fee_schedule_period_v1(rg) = 'year'
              and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = f.course_id)
              and (select count(*) from catalogue.course_fees o where o.course_id = f.course_id and o.status = 'active' and o.fee_type = 'provider_current_tuition') = 1
            order by f.id limit 40 loop
    select cr.registration_code into v_code from catalogue.course_registrations cr
     where cr.course_id = c.course_id and exists (select 1 from security.fee_schedule_bind_v1(c.provider_id, cr.registration_code, '') b where b.course_id = c.course_id)
     order by cr.registration_code limit 1;
    if v_code is not null then fx := c; exit; end if;
  end loop;
  if v_code is null then raise exception 's2206: no live fee-list row fits the fixture today'; end if;

  -- (A) an indicative list over the live annual row of the same amount
  begin
    update pipeline.fee_schedule_registrations set basis = 'indicative_annual' where schedule_key = fx.schedule_key and fee_year = fx.fee_year;  -- test only
    r := public.svc_fee_schedule_apply(fx.provider_cricos, fx.fee_year, fx.storage_path, fx.url, fx.content_hash, fx.schedule_key,
                                       jsonb_build_array(jsonb_build_object('course_cricos', v_code, 'title', '', 'amount', fx.amount)));
    select * into v_row from catalogue.course_fees where id = fx.fee_id;
    if v_row.basis is distinct from 'indicative_annual' or v_row.status <> 'active' or v_row.amount <> fx.amount
       or v_row.notes !~ 'indicative annual fee for one full-time year' then
      raise exception 's2206 (A): the indicative list did not store its own basis on the same row: % % % / %', v_row.basis, v_row.status, v_row.notes, r; end if;
    if (select count(*) from catalogue.course_fees o where o.course_id = fx.course_id and o.status = 'active' and o.fee_type = 'provider_current_tuition') <> 1 then
      raise exception 's2206 (A): a second live fee was written for the course'; end if;
    raise exception 's2206-undo';
  exception when others then if sqlerrm <> 's2206-undo' then raise; end if;
  end;

  -- (B) an annual list: unchanged
  begin
    r := public.svc_fee_schedule_apply(fx.provider_cricos, fx.fee_year, fx.storage_path, fx.url, fx.content_hash, fx.schedule_key,
                                       jsonb_build_array(jsonb_build_object('course_cricos', v_code, 'title', '', 'amount', fx.amount)));
    select * into v_row from catalogue.course_fees where id = fx.fee_id;
    if v_row.basis is distinct from 'annual' or v_row.notes !~ '; annual fee for one full-time year' then
      raise exception 's2206 (B): an annual list changed: % / % / %', v_row.basis, v_row.notes, r; end if;
    raise exception 's2206-undo';
  exception when others then if sqlerrm <> 's2206-undo' then raise; end if;
  end;

  -- (C) the label route
  begin
    update pipeline.fee_schedule_registrations set basis = 'indicative_annual' where schedule_key = fx.schedule_key and fee_year = fx.fee_year;  -- test only
    select count(*) into v_n0 from pipeline.admin_control_events where area = 'fees' and action = 'pilot_write_v1' and detail->>'row_id' = fx.fee_id::text;
    r := security.fee_schedule_basis_as_registered_v1(array[fx.fee_id], 's2206 test', false, 's2206 test');
    select count(*) into v_n1 from pipeline.admin_control_events where area = 'fees' and action = 'pilot_write_v1' and detail->>'row_id' = fx.fee_id::text;
    if r->'rows'->0->>'outcome' is distinct from 'would_correct' or v_n1 <> v_n0
       or (select basis from catalogue.course_fees where id = fx.fee_id) is distinct from 'annual' then
      raise exception 's2206 (C): the preview wrote or did not answer would_correct: %', r; end if;
    r := security.fee_schedule_basis_as_registered_v1(array[fx.fee_id], 's2206 test', true, 's2206 test');
    select * into v_row from catalogue.course_fees where id = fx.fee_id;
    v_new := (r->'rows'->0->>'receipt')::bigint;
    if r->'rows'->0->>'outcome' is distinct from 'corrected' or v_row.basis is distinct from 'indicative_annual' or v_row.amount <> fx.amount
       or v_row.status <> 'active' or v_row.notes !~ 'indicative annual fee for one full-time year' then
      raise exception 's2206 (C): the apply did not correct the label only: % / % %', r, v_row.basis, v_row.notes; end if;
    if not exists (select 1 from pipeline.admin_control_events e where e.id = v_new and e.detail->>'write' = 'basis_as_registered'
                     and e.detail->>'method' = 'schedule_verified' and e.detail->'after'->>'basis' = 'indicative_annual'
                     and e.detail->'before'->>'basis' = 'annual' and (e.detail->>'corrects_event')::bigint < v_new) then
      raise exception 's2206 (C): the receipt does not cite the one it corrects with before and after'; end if;
    if not exists (select 1 from search.course_refresh_requests q where q.course_id = fx.course_id and q.requested_at >= now()) then
      raise exception 's2206 (C): the course refresh was not queued'; end if;
    r := security.pilot_write_validate_v1(v_new);
    if r->>'state' = 'invalid' or r->>'state' is null then raise exception 's2206 (C): the validator found the corrected receipt invalid: %', r; end if;
    v_e := v_e || ' | (C) validator ' || coalesce(r->>'state', '?') || coalesce(':' || (r->>'reason'), '');
    select count(*) into v_n0 from pipeline.admin_control_events where area = 'fees' and action = 'pilot_write_v1' and detail->>'row_id' = fx.fee_id::text;
    r := security.fee_schedule_basis_as_registered_v1(array[fx.fee_id], 's2206 test', true, 's2206 test');
    select count(*) into v_n1 from pipeline.admin_control_events where area = 'fees' and action = 'pilot_write_v1' and detail->>'row_id' = fx.fee_id::text;
    if r->'rows'->0->>'outcome' is distinct from 'already_as_registered' or v_n1 <> v_n0 then
      raise exception 's2206 (C): a second apply wrote again: %', r; end if;
    raise exception 's2206-undo';
  exception when others then if sqlerrm <> 's2206-undo' then raise; end if;
  end;

  -- (D) refusals
  begin
    update pipeline.fee_schedule_registrations set basis = 'total' where schedule_key = fx.schedule_key and fee_year = fx.fee_year;  -- test only: another family
    r := security.fee_schedule_basis_as_registered_v1(array[fx.fee_id], 's2206 test', true, 's2206 test');
    if r->'rows'->0->>'outcome' is distinct from 'other_family' or (select basis from catalogue.course_fees where id = fx.fee_id) is distinct from 'annual' then
      raise exception 's2206 (D): another family was not refused: %', r; end if;
    raise exception 's2206-undo';
  exception when others then if sqlerrm <> 's2206-undo' then raise; end if;
  end;
  begin
    update pipeline.fee_schedule_registrations set basis = 'indicative_annual' where schedule_key = fx.schedule_key and fee_year = fx.fee_year;  -- test only
    update catalogue.course_fees set updated_at = clock_timestamp() + interval '1 second' where id = fx.fee_id;  -- test only: stands for a change after the receipt
    r := security.fee_schedule_basis_as_registered_v1(array[fx.fee_id], 's2206 test', true, 's2206 test');
    if r->'rows'->0->>'outcome' is distinct from 'changed_after_receipt' then raise exception 's2206 (D): a row changed after its receipt was not refused: %', r; end if;
    raise exception 's2206-undo';
  exception when others then if sqlerrm <> 's2206-undo' then raise; end if;
  end;

  -- (E) preview over today's live rows whose label differs from their registration inside the family
  select array_agg(f.id order by f.id) into v_ids
    from catalogue.course_fees f
    join lateral (select e.detail from pipeline.admin_control_events e
                   where e.action = 'pilot_write_v1' and e.area = 'fees' and e.detail->>'row_id' = f.id::text order by e.id desc limit 1) rc on true
    join pipeline.fee_schedule_registrations rg on rg.schedule_key = rc.detail->>'schedule' and rg.fee_year = f.fee_year and rg.state = 'active'
   where f.status = 'active' and f.fee_type = 'provider_current_tuition' and rc.detail->>'method' = 'schedule_verified'
     and f.basis is distinct from security.fee_schedule_expected_basis_v1(rg)
     and security.fee_basis_family_v1(f.basis) = security.fee_basis_family_v1(security.fee_schedule_expected_basis_v1(rg));
  if v_ids is not null then
    select count(*) into v_n0 from pipeline.admin_control_events where area = 'fees';
    r := security.fee_schedule_basis_as_registered_v1(v_ids, 's2206 test', false, 's2206 test');
    select count(*) into v_n1 from pipeline.admin_control_events where area = 'fees';
    if v_n1 <> v_n0 then raise exception 's2206 (E): a preview wrote a receipt'; end if;
    v_e := v_e || ' | (E) ' || cardinality(v_ids) || ' rows: '
           || (select string_agg(left(x->>'fee_id', 8) || ' ' || (x->>'from') || '>' || coalesce(x->>'to', '?') || ' ' || (x->>'outcome'), ', ') from jsonb_array_elements(r->'rows') x);
  else
    v_e := v_e || ' | (E) no live row differs';
  end if;

  raise exception 'CF-DBTEST-PASSED s2206 (fixture row %, list %)%', left(fx.fee_id::text, 8), left(fx.schedule_key, 6), v_e;
end $t$;
