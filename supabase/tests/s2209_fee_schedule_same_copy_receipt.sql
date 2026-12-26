-- CF-247 s2209 FeeSchedule-RegistrationState part 3 (COORD-S1 release 264 section 2), rolled back. No university, registration, evidence id, address or
-- code is written here: the fixture is a live registered fee list with a readable stored copy, found by query.
--   (A) the dry-run capture path: a second capture of the same bytes at the registered address answers the existing copy (new false) and adds no row;
--       other bytes still get their own new row;
--   (B) the writer cites the oldest readable copy of the same bytes (its answer's evidence_id), not the copy named in the request: with a newer copy
--       of the same bytes standing for the dry run's second copy, the written row cites the writer's answer, which is the copy the verified apply now
--       finds its receipts under.
-- Each case is undone by its own raised marker; the run ends with CF-DBTEST-PASSED (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare c record; fx record; v_found boolean := false; r jsonb; v_n0 bigint; v_n1 bigint; v_path text; v_mime text; v_new uuid; v_row record; v_code text; v_e text := '';
begin
  if security.pilot_write_validator_md5_v1() <> '1c92e4add6b3bc266114261881856a20' then raise exception 's2209 (0): the validator md5 changed'; end if;

  -- fixture: an active registration whose address has a readable stored copy the writer would cite
  for c in select rg.schedule_key, rg.fee_year, rg.url, rg.provider_cricos, s.provider_id, s.id source_id
             from pipeline.fee_schedule_registrations rg
             join pipeline.sources s on s.url = rg.url and s.source_type = 'provider_fee_schedule' and s.status = 'active'
            where rg.state = 'active' and not coalesce(rg.capture_only, false) and not coalesce(rg.authorised_scope_required, false)
            order by rg.schedule_key loop
    select e.id, e.content_hash, e.storage_path, e.mime_type, e.captured_at into fx from pipeline.evidence_artifacts e
     where e.source_url = c.url and e.valid_to is null and e.content_hash ~ '^[0-9a-f]{64}$'
       and e.id = security.fee_schedule_same_copy_v1(c.provider_id, c.url, e.content_hash)
     order by e.captured_at desc limit 1;
    if fx.id is not null then v_found := true; exit; end if;
  end loop;
  if not v_found then raise exception 's2209: no registered list with a readable stored copy today (fixture)'; end if;
  v_mime := case when fx.mime_type in ('application/pdf', 'text/html') then fx.mime_type else 'application/pdf' end;
  v_path := 'layer2/AU/fee-schedules/' || upper(c.provider_cricos) || '/' || c.fee_year::text || '/' || fx.content_hash || (case when v_mime = 'application/pdf' then '.pdf' else '.html' end);

  -- (A) the capture path reuses the same bytes' copy
  begin
    select count(*) into v_n0 from pipeline.evidence_artifacts where content_hash = fx.content_hash;
    r := public.svc_fee_schedule_capture_v1(c.provider_cricos, c.fee_year, v_path, c.url, fx.content_hash, c.schedule_key, 1, v_mime);
    select count(*) into v_n1 from pipeline.evidence_artifacts where content_hash = fx.content_hash;
    if (r->>'evidence_id')::uuid is distinct from fx.id or (r->>'new')::boolean is not false or v_n1 <> v_n0 then
      raise exception 's2209 (A): a second capture of the same bytes added a row or named another copy: % (% -> %)', r, v_n0, v_n1; end if;
    r := public.svc_fee_schedule_capture_v1(c.provider_cricos, c.fee_year,
           'layer2/AU/fee-schedules/' || upper(c.provider_cricos) || '/' || c.fee_year::text || '/' || repeat('0', 64) || (case when v_mime = 'application/pdf' then '.pdf' else '.html' end),
           c.url, repeat('0', 64), c.schedule_key, 1, v_mime);
    if (r->>'new')::boolean is not true then raise exception 's2209 (A): other bytes did not get their own row: %', r; end if;
    raise exception 's2209-undo';
  exception when others then if sqlerrm <> 's2209-undo' then raise; end if;
  end;

  -- (B) the writer cites the oldest readable copy, whatever copy the request names
  begin
    select f.id, f.course_id, f.amount into v_row from catalogue.course_fees f
     where f.source_id = c.source_id and f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.fee_year = c.fee_year
     order by f.id limit 1;
    if v_row.id is null then
      v_e := v_e || ' | (B) the fixture list has no live row of its year: the writer case is guarded by the spec';
      raise exception 's2209-undo';
    end if;
    select cr.registration_code into v_code from catalogue.course_registrations cr
     where cr.course_id = v_row.course_id and exists (select 1 from security.fee_schedule_bind_v1(c.provider_id, cr.registration_code, '') b where b.course_id = v_row.course_id)
     order by cr.registration_code limit 1;
    if v_code is null then
      v_e := v_e || ' | (B) the fixture row has no bindable code: the writer case is guarded by the spec';
      raise exception 's2209-undo';
    end if;
    insert into pipeline.evidence_artifacts (evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata)  -- test only: stands for the dry run's second copy
    values ('source_snapshot', c.url, fx.storage_path, fx.content_hash, fx.mime_type, now(),
            jsonb_build_object('kind', 'fee_schedule_capture', 'provider_id', c.provider_id, 's2209_test', true))
    returning id into v_new;
    r := public.svc_fee_schedule_apply(c.provider_cricos, c.fee_year, fx.storage_path, c.url, fx.content_hash, c.schedule_key,
                                       jsonb_build_array(jsonb_build_object('course_cricos', v_code, 'title', '', 'amount', v_row.amount)));
    if (r->>'evidence_id')::uuid is distinct from fx.id or (r->>'evidence_id')::uuid = v_new then
      raise exception 's2209 (B): the writer did not cite the oldest readable copy: % (oldest %, newer %)', r, fx.id, v_new; end if;
    if (r->>'applied')::int < 1 then raise exception 's2209 (B): the writer wrote nothing: %', r; end if;
    if not exists (select 1 from catalogue.course_fees f where f.course_id = v_row.course_id and f.source_id = c.source_id and f.status = 'active'
                     and f.evidence_id = (r->>'evidence_id')::uuid) then
      raise exception 's2209 (B): the written row does not cite the writer''s own answer: % / %', r,
        (select jsonb_agg(jsonb_build_object('id', left(f.id::text, 8), 'ev', left(f.evidence_id::text, 8), 'st', f.status, 'key', f.source_fee_key)) from catalogue.course_fees f where f.course_id = v_row.course_id); end if;
    raise exception 's2209-undo';
  exception when others then if sqlerrm <> 's2209-undo' then raise; end if;
  end;

  raise exception 'CF-DBTEST-PASSED s2209 (fixture list %, copy %)%', left(c.schedule_key, 6), left(fx.id::text, 8), v_e;
end $t$;
