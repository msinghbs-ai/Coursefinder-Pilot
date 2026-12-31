-- Guards: CF-247 s2369 AdmitNow-UniversityProfile (COORD-S1 release 658 section 8c item 4). Run after s2367, s2368 and its own migration, then rolled back.
-- Universities are picked at run time: one in Australia and one in New Zealand or Canada, live, with a website. Their profile is emptied inside this test. No worker is called: a request leaves the database only when a
-- transaction is kept. The workers' answers are given here through their own database functions ("invented" values).
--   (A) runs only when it is named, never for "all"; closed to signed-in callers; the button's own check still stands;
--   (B) at both universities: each worker is asked once, its queue hands out this university first, and the unit waits; nothing is written while it waits;
--   (C) at both: three parts filled, one receipt each with before and after; the same request again asks nobody and writes nothing;
--   (D) held under the worker's own reason: a description the reader held, no logo found, no contact found; and a hand lock;
--   (E) workers that never answer: held as not read, the unit ends.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare x record; r jsonb; u pipeline.admit_now_units; v_unit uuid; v_p uuid; v_say text[] := '{}'; v_q bigint; v_n integer; v_before bigint; v_actor uuid := security.system_actor_id(); v_read uuid;
begin
  update pipeline.admit_now_units set state = 'done', finished_at = now() where state in ('queued', 'running');  -- test only: rolled back
  -- (A)
  begin perform security.admit_now_enqueue_v1('{"universities": "all", "fields": ["university"]}', v_actor, 's2369'); raise exception '(A) taken for all at once'; exception when sqlstate '22023' then null; end;
  begin perform public.admin_provider_description_fill_v1(array[gen_random_uuid()]); raise exception '(A) the button answers nobody signed in'; exception when sqlstate '42501' then null; end;
  if has_function_privilege('authenticated', 'security.admit_now_university_v1(uuid)', 'execute') then raise exception '(A) open to a signed-in caller'; end if;

  for x in select * from (values (1, array['AU']), (2, array['NZ', 'CA'])) k(n, cc) loop
    select p.id into v_p from catalogue.providers p join ref.countries k on k.id = p.country_id and k.iso_alpha2 = any (x.cc)
     where p.lifecycle_status = 'active' and p.publication_status = 'published' and p.website ~* '^https://' and not security.third_party_host_v1(p.website) and not exists (select 1 from pipeline.manual_locks l where l.entity = 'provider' and l.entity_id = p.id)
       and not exists (select 1 from security.provider_hidden_v1 h where h.provider_id = p.id) and exists (select 1 from catalogue.courses c where c.provider_id = p.id and c.lifecycle_status = 'active')
       and (security.provider_description_identity_v1(p.id, coalesce((select a.source_url from pipeline.evidence_artifacts a where a.id = security.provider_description_stored_v1(p.id)), p.website))->>'ok')::boolean order by md5(p.id::text) limit 1;
    if v_p is null then raise exception 's2369 setup: no university in %', x.cc; end if;
    update catalogue.providers set description = null, phone = null, email = null where id = v_p;  -- test only: rolled back
    update catalogue.provider_assets set is_primary = false where provider_id = v_p and asset_type in ('logo', 'logo_dark', 'logo_light');  -- test only
    update pipeline.provider_description_reads set state = 'superseded' where provider_id = v_p and state in ('queued', 'reading', 'proposed');  -- test only
    update pipeline.provider_contact_points set is_current = false where provider_id = v_p;  -- test only

    -- (B)
    select coalesce(max(id), 0) into v_q from net.http_request_queue; select max(id) into v_before from pipeline.admin_control_events;
    r := security.admit_now_enqueue_v1(jsonb_build_object('universities', jsonb_build_array(v_p), 'fields', '["university"]'::jsonb), v_actor, 's2369');
    select ru.unit_id into v_unit from pipeline.admit_now_request_units ru where ru.request_id = (r->>'request_id')::uuid;
    update pipeline.admit_now_units set state = 'running', started_at = now(), phase = null where id = v_unit;
    perform security.admit_now_chunk_v1(v_unit, 50); r := security.admit_now_chunk_v1(v_unit, 50);
    select * into u from pipeline.admit_now_units where id = v_unit;
    select count(*) into v_n from net.http_request_queue q where q.id > v_q and convert_from(q.body, 'utf8')::jsonb->>'mode' in ('provider_description', 'logo_find', 'contact_page');
    if r->>'state' <> 'waiting' or v_n <> 3 or u.detail #>> '{university_parts,description,state}' <> 'asked' or u.detail #>> '{university_parts,logo,state}' <> 'asked' or u.detail #>> '{university_parts,contacts,state}' <> 'asked' then
      raise exception '(B) % requests, % %', v_n, u.detail, u.last_error; end if;
    perform security.admit_now_chunk_v1(v_unit, 50);
    if (select count(*) from net.http_request_queue q where q.id > v_q and convert_from(q.body, 'utf8')::jsonb->>'mode' in ('provider_description', 'logo_find', 'contact_page')) <> 3 then raise exception '(B) asked twice'; end if;
    r := public.svc_provider_contact_next(1); if r #>> '{0,provider_id}' is distinct from v_p::text then raise exception '(B) the contact worker is handed another university: %', r; end if;
    r := public.svc_logo_find_next(20); if not exists (select 1 from jsonb_array_elements(r->'items') i where i->>'provider_id' = v_p::text) then raise exception '(B) the logo worker is not handed this university'; end if;

    -- (C) the answers come
    v_read := (u.detail #>> '{university_parts,description,read}')::uuid;
    update catalogue.providers set description = 'An invented text of this rolled-back test.' where id = v_p; update pipeline.provider_description_reads set state = 'admitted' where id = v_read;
    perform public.svc_provider_contact_record(v_p, '+00 1234 56789', 'info@example.org', 'https://example.org/contact', '{}');
    perform public.svc_logo_find_record(v_p, 'found', null, 'test', 'test/s2369-' || x.n || '.png', 'image/png', repeat(x.n::text, 64), 200, 200, 'https://example.org/logo.png', 'https://example.org/', '{}');
    for i in 1 .. 4 loop perform security.admit_now_chunk_v1(v_unit, 50); exit when (select state from pipeline.admit_now_units where id = v_unit) <> 'running'; end loop;
    select * into u from pipeline.admit_now_units where id = v_unit;
    if u.state <> 'done' or u.counts #>> '{university,filled}' <> '3' or jsonb_array_length(u.detail->'university_receipt_ids') <> 3 then raise exception '(C) the unit: % % % %', u.state, u.counts, u.detail, u.last_error; end if;
    select count(*) into v_n from pipeline.admin_control_events e where e.id > v_before and e.action = 'provider_fill_v1' and e.target = v_p::text and e.detail->'before' <> e.detail->'after';
    if v_n <> 3 then raise exception '(C) % receipts', v_n; end if;
    select coalesce(max(id), 0) into v_q from net.http_request_queue;
    r := security.admit_now_enqueue_v1(jsonb_build_object('universities', jsonb_build_array(v_p), 'fields', '["university"]'::jsonb), v_actor, 's2369');
    select ru.unit_id into v_unit from pipeline.admit_now_request_units ru where ru.request_id = (r->>'request_id')::uuid;
    update pipeline.admit_now_units set state = 'running', started_at = now(), phase = null where id = v_unit;
    for i in 1 .. 4 loop perform security.admit_now_chunk_v1(v_unit, 50); exit when (select state from pipeline.admit_now_units where id = v_unit) <> 'running'; end loop;
    select * into u from pipeline.admit_now_units where id = v_unit;
    if u.state <> 'done' or u.counts #>> '{university,unchanged}' <> '3' or exists (select 1 from net.http_request_queue q where q.id > v_q and convert_from(q.body, 'utf8')::jsonb->>'mode' in ('provider_description', 'logo_find', 'contact_page')) then
      raise exception '(C) an unchanged university: % %', u.counts, u.last_error; end if;
    v_say := v_say || format('%s: three parts filled with a receipt each; again: unchanged 3, nobody asked', (select p.canonical_name from catalogue.providers p where p.id = v_p));
  end loop;

  -- (D), then (E), at the second university
  for x in select * from (values (1, 'held'), (2, 'silent')) k(n, what) loop
    update catalogue.providers set description = null, phone = null, email = null where id = v_p; update catalogue.provider_assets set is_primary = false where provider_id = v_p;  -- test only
    update pipeline.provider_contact_points set is_current = false where provider_id = v_p;  -- test only
    if x.n = 2 then update pipeline.platform_toolset_settings set value = '2' where toolset_key = 'pipeline' and key = 'admit_now.field_read_checks'; end if;
    r := security.admit_now_enqueue_v1(jsonb_build_object('universities', jsonb_build_array(v_p), 'fields', '["university"]'::jsonb), v_actor, 's2369');
    select ru.unit_id into v_unit from pipeline.admit_now_request_units ru where ru.request_id = (r->>'request_id')::uuid;
    update pipeline.admit_now_units set state = 'running', started_at = now(), phase = null where id = v_unit;
    perform security.admit_now_chunk_v1(v_unit, 50); perform security.admit_now_chunk_v1(v_unit, 50);
    if x.n = 1 then
      update pipeline.provider_description_reads set state = 'held', rule = 'about-page missing' where id = (select (d.detail #>> '{university_parts,description,read}')::uuid from pipeline.admit_now_units d where d.id = v_unit);
      perform public.svc_provider_contact_record(v_p, null, null, null, '{}'); perform public.svc_logo_find_record(v_p, 'not_found', 'no logo on the home page', null, null, null, null, null, null, null, 'https://example.org/', '{}');
    end if;
    for i in 1 .. 6 loop perform security.admit_now_chunk_v1(v_unit, 50); exit when (select state from pipeline.admit_now_units where id = v_unit) <> 'running'; end loop;
    select * into u from pipeline.admit_now_units where id = v_unit; r := u.counts #> '{university,held}';
    if u.state <> 'done' or u.counts #>> '{university,filled}' <> '0' or r is distinct from (case x.n when 1 then '{"DESCRIPTION_ABOUT_PAGE_MISSING": 1, "LOGO_NOT_FOUND": 1, "CONTACT_NOT_FOUND": 1}'::jsonb else '{"DESCRIPTION_NOT_READ": 1, "LOGO_NOT_READ": 1, "CONTACT_NOT_READ": 1}'::jsonb end) then
      raise exception '(%) %: % % %', case x.n when 1 then 'D' else 'E' end, x.what, u.state, u.counts, u.last_error; end if;
    v_say := v_say || format('%s: %s', x.what, r);
  end loop;
  insert into pipeline.manual_locks (entity, entity_id, field, mode) select 'provider', v_p, 'description', l.mode from pipeline.manual_locks l limit 1;  -- test only
  if security.provider_description_fill_core_v1(array[v_p], v_actor) #>> '{providers,0,outcome}' <> 'manual' then raise exception '(D) a hand lock'; end if;
  raise exception 'CF-DBTEST-PASSED s2369: %', array_to_string(v_say, ' | ');
end $t$;
