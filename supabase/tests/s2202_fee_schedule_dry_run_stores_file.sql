-- CF-247 s2202 FeeSchedule-RegistrationState, part 2 (COORD-S1 release 257 §2), rolled back. No university, address, code or amount is written here:
-- the registration used is a live held PDF list with no PDF copy stored, taken by query; the stored copies are invented sha-256 values recorded
-- through the capture path (no storage object is written); every change is rolled back.
--   (1) only a text rendering of the address is stored: a dry run of its sha-256 does not switch the list on (no copy in the registered format);
--   (2) the capture path stores one evidence row per sha-256 (a second call returns the same row, not new), and the dry-run record accepts it;
--   (3) a text rendering newer than the PDF copy: the dry run of the PDF copy switches the list on (the rendering never decides it);
--   (4) a PDF copy stored after the dry run (the file changed): refused until a new dry run;
--   (5) the registration is still held, no live fee row changed and the record keeps the route and store outcome.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare r pipeline.fee_schedule_registrations; v_prov uuid; v_pdf text := repeat('2a', 32); v_pdf2 text := repeat('3b', 32); v_txt text := repeat('4c', 32);
        v_cap jsonb; v_cap2 jsonb; v_ev uuid; v_res jsonb; v_err text; v_ok jsonb; v_fees_before text; v_fees_after text; v_path text;
begin
  select * into r from pipeline.fee_schedule_registrations f
   where f.state = 'held' and coalesce(f.format, '') <> 'html' and f.url like 'https:%'
     and not exists (select 1 from pipeline.evidence_artifacts e where e.source_url = f.url and e.mime_type = 'application/pdf' and e.storage_path ~* '[.]pdf$')
   order by f.schedule_key limit 1;
  if r.schedule_key is null then raise exception 's2202: a held PDF registration with no PDF copy stored is needed to test with'; end if;
  select distinct p.provider_id into v_prov from catalogue.provider_registrations p
   where lower(p.registration_scheme) = 'cricos' and upper(btrim(p.registration_code)) = upper(r.provider_cricos) limit 1;
  select md5(coalesce(string_agg(f.id::text || f.status || f.amount::text, ',' order by f.id), '')) into v_fees_before from catalogue.course_fees f
    join catalogue.courses c on c.id = f.course_id where c.provider_id = v_prov;

  -- (1) a text rendering only (the shape an on-demand crawl stores)
  insert into pipeline.evidence_artifacts (evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata)
  values ('source_snapshot', r.url, 'layer2/AU/s2202-test/' || v_txt || '.html.gz', v_txt, 'text/html', now() + interval '2 seconds', '{"kind": "s2202_test_rendering"}');
  perform security.fee_schedule_dry_run_record_v1(r.schedule_key, r.codes, null, v_txt, '{"parsed_rows": 3}');
  begin perform security.fee_schedule_registration_state_set_v1(r.schedule_key, 'active', 's2202 rolled-back test'); v_err := null;
  exception when others then v_err := sqlerrm; end;
  if v_err is null or v_err not like 'INVALID_INPUT: no stored copy of the registered address in its registered format%' then
    raise exception 's2202 (1): a text rendering switched a PDF list on or was refused for another reason (%)', v_err; end if;

  -- (2) the PDF bytes stored through the capture path, once per sha-256
  v_path := 'layer2/AU/fee-schedules/' || upper(r.provider_cricos) || '/' || r.fee_year::text || '/' || v_pdf || '.pdf';
  v_cap := public.svc_fee_schedule_capture_v1(r.provider_cricos, r.fee_year, v_path, r.url, v_pdf, r.schedule_key, 1, 'application/pdf');
  v_cap2 := public.svc_fee_schedule_capture_v1(r.provider_cricos, r.fee_year, v_path, r.url, v_pdf, r.schedule_key, 1, 'application/pdf');
  if not (v_cap->>'new')::boolean or (v_cap2->>'new')::boolean or v_cap->>'evidence_id' <> v_cap2->>'evidence_id' then
    raise exception 's2202 (2): the capture path did not store one row per sha-256 (% / %)', v_cap, v_cap2; end if;
  v_ev := (v_cap->>'evidence_id')::uuid;
  update pipeline.evidence_artifacts set captured_at = now() + interval '1 second' where id = v_ev;  -- older than the rendering
  v_res := security.fee_schedule_dry_run_record_v1(r.schedule_key, r.codes, v_ev, v_pdf,
             '{"parsed_rows": 3, "via": "firecrawl", "store": {"stored": true}}'::jsonb);
  if not (v_res->>'recorded')::boolean then raise exception 's2202 (2): the dry run with its stored file was not recorded'; end if;

  -- (3) the rendering is newer, the PDF copy decides; switched on inside a block that is then undone
  begin
    v_ok := security.fee_schedule_registration_state_set_v1(r.schedule_key, 'active', 's2202 rolled-back test: held to active');
    raise exception 's2202-undo';
  exception when others then
    if sqlerrm <> 's2202-undo' then raise exception 's2202 (3): the dry run of the PDF copy did not switch the list on: %', sqlerrm; end if;
  end;
  if v_ok->>'after' <> 'active' or (v_ok->>'dry_run_event')::bigint <> (v_res->>'id')::bigint then
    raise exception 's2202 (3): held -> active did not rest on the dry run of the PDF copy: %', v_ok; end if;

  -- (4) the PDF changed after the dry run: a newer PDF copy
  v_cap := public.svc_fee_schedule_capture_v1(r.provider_cricos, r.fee_year,
             'layer2/AU/fee-schedules/' || upper(r.provider_cricos) || '/' || r.fee_year::text || '/' || v_pdf2 || '.pdf', r.url, v_pdf2, r.schedule_key, 1, 'application/pdf');
  update pipeline.evidence_artifacts set captured_at = now() + interval '3 seconds' where id = (v_cap->>'evidence_id')::uuid;
  begin perform security.fee_schedule_registration_state_set_v1(r.schedule_key, 'active', 's2202 rolled-back test'); v_err := null;
  exception when others then v_err := sqlerrm; end;
  if v_err is null or v_err not like 'INVALID_INPUT: no dry run is on record%' then
    raise exception 's2202 (4): a dry run of an older PDF switched the list on (%)', v_err; end if;

  -- (5) still held, fees unchanged, the record keeps the route and the store outcome
  if (select state from pipeline.fee_schedule_registrations where schedule_key = r.schedule_key) <> 'held' then
    raise exception 's2202 (5): the registration is not held after the undone switch'; end if;
  select md5(coalesce(string_agg(f.id::text || f.status || f.amount::text, ',' order by f.id), '')) into v_fees_after from catalogue.course_fees f
    join catalogue.courses c on c.id = f.course_id where c.provider_id = v_prov;
  if v_fees_after is distinct from v_fees_before then raise exception 's2202 (5): a live fee row changed'; end if;
  if (select detail->>'read_via' from pipeline.admin_control_events where id = (v_res->>'id')::bigint) is distinct from 'firecrawl'
     or (select detail->'store'->>'stored' from pipeline.admin_control_events where id = (v_res->>'id')::bigint) is distinct from 'true' then
    raise exception 's2202 (5): the dry-run record does not keep the route and the store outcome'; end if;

  raise exception 'CF-DBTEST-PASSED s2202: a text rendering never decides a PDF list; the dry run of the stored PDF switches it on; a later PDF is refused; one capture row per sha-256; fees unchanged';
end $t$;
