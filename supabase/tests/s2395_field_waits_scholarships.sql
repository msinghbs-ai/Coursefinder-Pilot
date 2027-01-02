-- Guards: CF-247 s2395 FieldWaits-ForPass part 3 (DELIVERY-CONTRACT.md section 5, engine test 1). Run after its own migration (and s2393, s2394), then rolled back.
-- Picked at run time: one award that is live and passes every check at each of three universities of two countries, taken off here only; one university without any award, which gives nothing. Nothing of this test is kept,
-- and the request to the reader leaves the database only when a transaction is kept.
--   (A) closed to signed-in callers; the field is taken for named universities only, never for all or for single courses;
--   (B) with the empty list the step publishes as today, and proposes nothing; a university without awards ends with nothing;
--   (C) with the field named: nothing is published, each award stands as one line with its facts and fingerprint, a preview proposes nothing, and the reviewer's list shows the award;
--   (D) one passed, one refused: only the passed one is published, with its receipt on its line; the PASS is then used: taken off and asked again, it waits;
--   (E) a changed fact (here the amount) makes the old PASS void;
--   (F) the other route that publishes by itself holds the award back too; an award that is live stays live.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare x record; v_aw uuid[] := '{}'; v_pr uuid[] := '{}'; v_cc text[] := '{}'; v_names text[] := '{}'; v_none uuid; v_unit uuid; r jsonb; l jsonb; v_live bigint; v_n integer; v_state text;
begin
  for x in select f.scholarship_id id, s.provider_id, k.iso_alpha2 cc, p.canonical_name nm from security.scholarship_publishability_v1() f join scholarship.scholarships s on s.id = f.scholarship_id and s.publication_status = 'published'
             join catalogue.providers p on p.id = s.provider_id and p.lifecycle_status = 'active' join ref.countries k on k.id = p.country_id
            where f.publishable and not security.provider_sch_search_off_v1(s.provider_id) and not exists (select 1 from security.provider_hidden_v1 h where h.provider_id = s.provider_id) and not exists (select 1 from security.layer4_search_blocked_scholarships b where b.scholarship_id = s.id)
            order by (k.iso_alpha2 <> 'AU') desc, md5(s.id::text) loop
    continue when x.provider_id = any (v_pr) or cardinality(array_positions(v_cc, x.cc)) >= case when x.cc = 'AU' then 2 else 1 end or cardinality(v_aw) >= 3 or (x.cc <> 'AU' and cardinality(v_aw) >= 1);
    v_aw := v_aw || x.id; v_pr := v_pr || x.provider_id; v_cc := v_cc || x.cc; v_names := v_names || x.nm;
  end loop;
  if cardinality(v_aw) < 3 or (select count(distinct z) from unnest(v_cc) z) < 2 then raise exception 's2395 setup: % awards at %', cardinality(v_aw), v_names; end if;
  select p.id into v_none from catalogue.providers p where p.lifecycle_status = 'active' and not exists (select 1 from scholarship.scholarships s where s.provider_id = p.id) and not security.provider_sch_search_off_v1(p.id)
     and not exists (select 1 from security.provider_hidden_v1 h where h.provider_id = p.id) limit 1;
  update scholarship.scholarships set publication_status = 'unpublished' where id = any (v_aw);  -- test only: rolled back
  update pipeline.platform_toolset_settings set value = '1' where toolset_key = 'pipeline' and key = 'admit_now.field_read_checks';  -- test only: no waiting for the reader
  select count(*) into v_live from scholarship.scholarships where publication_status = 'published';

  -- (A)
  if has_function_privilege('authenticated', 'security.admit_now_scholarships_v1(uuid)', 'execute') or has_function_privilege('authenticated', 'public.svc_scholarships_admit_now_v1(text,uuid,text,boolean)', 'execute') then raise exception '(A) open to a signed-in caller'; end if;
  begin perform security.admit_now_enqueue_v1('{"universities": "all", "fields": ["scholarships"]}', null, 'uniadmit'); raise exception '(A) taken for every university'; exception when sqlstate '22023' then null; end;
  begin perform security.admit_now_enqueue_v1(jsonb_build_object('courses', (select jsonb_build_array(c.id) from catalogue.courses c where c.lifecycle_status = 'active' limit 1), 'fields', '["scholarships"]'::jsonb), null, 'uniadmit'); raise exception '(A) taken for a course'; exception when sqlstate '22023' then null; end;

  -- (B)
  begin
    for i in 1 .. 3 loop
      insert into pipeline.admit_now_units (provider_id, fields, lane, state) values (v_pr[i], array['scholarships'], 'uniadmit', 'running') returning id into v_unit;
      r := security.admit_now_scholarships_v1(v_unit);
      if (select s.publication_status from scholarship.scholarships s where s.id = v_aw[i]) <> 'published' or (r #>> '{counts,filled}')::integer < 1 or jsonb_array_length(r->'receipt_ids') <> (r #>> '{counts,filled}')::integer then raise exception '(B) % : %', v_names[i], r; end if;
    end loop;
    if exists (select 1 from pipeline.admit_now_waiting_values) then raise exception '(B) the empty list proposes'; end if;
    insert into pipeline.admit_now_units (provider_id, fields, lane, state) values (v_none, array['scholarships'], 'uniadmit', 'running') returning id into v_unit;
    r := security.admit_now_scholarships_v1(v_unit);
    if r->>'state' <> 'done' or r #>> '{counts,filled}' <> '0' then raise exception '(B) a university without awards: %', r; end if;
    raise exception 's2395 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;

  -- (C) through the one call's own queue, as a lane asks it
  update pipeline.platform_toolset_settings set value = '["scholarships"]' where toolset_key = 'pipeline' and key = 'admit_now.pass_first_fields';  -- test only
  r := public.svc_scholarships_admit_now_v1('uniadmit', v_pr[1], 'publish', true);
  if coalesce((r #>> '{publish,not_yet_because,WAITS_FOR_PASS}')::integer, 0) < 1 or exists (select 1 from pipeline.admit_now_waiting_values) then raise exception '(C) a preview: %', r; end if;
  for i in 1 .. 3 loop
    r := security.admit_now_enqueue_v1(jsonb_build_object('universities', jsonb_build_array(v_pr[i]), 'fields', '["scholarships"]'::jsonb), null, 'uniadmit');
    select ru.unit_id into v_unit from pipeline.admit_now_request_units ru where ru.request_id = (r->>'request_id')::uuid;
    update pipeline.admit_now_units set state = 'running', started_at = now(), phase = null, field_step = 'scholarships' where id = v_unit;
    r := security.admit_now_field_chunk_v1(v_unit);
    if (select coalesce((u.counts #>> '{scholarships,held,WAITS_FOR_PASS}')::integer, 0) from pipeline.admit_now_units u where u.id = v_unit) < 1 then raise exception '(C) % does not wait: % %', v_names[i], r, (select to_jsonb(u) from pipeline.admit_now_units u where u.id = v_unit); end if;
  end loop;
  if exists (select 1 from scholarship.scholarships s where s.id = any (v_aw) and s.publication_status = 'published') then raise exception '(C) published without a PASS'; end if;
  l := public.svc_admit_now_waiting_v1(p_field => 'scholarships')->'lines';
  select jsonb_agg(e order by array_position(v_aw, (e->>'award_id')::uuid)) into l from jsonb_array_elements(l) e where (e->>'award_id')::uuid = any (v_aw) and length(e #>> '{value,name}') > 3 and e->>'url' like 'http%' and e->'course_id' = 'null'::jsonb;
  if jsonb_array_length(l) <> 3 then raise exception '(C) the reviewer sees % awards of 3', jsonb_array_length(l); end if;

  -- (D)
  r := public.svc_admit_now_pass_v1('acceptance', jsonb_build_array(jsonb_build_object('id', l #> '{0,id}', 'fingerprint', l #> '{0,fingerprint}', 'answer', 'PASS'), jsonb_build_object('id', l #> '{1,id}', 'fingerprint', l #> '{1,fingerprint}', 'answer', 'HOLD', 'reason', 'another condition further down')));
  if r->>'passed' <> '1' or r->>'held' <> '1' then raise exception '(D) the answers: %', r; end if;
  for i in 1 .. 2 loop r := public.svc_scholarships_admit_now_v1('uniadmit', v_pr[i], 'publish', false); end loop;
  select string_agg(s.publication_status, ',' order by array_position(v_aw, s.id)) into v_state from scholarship.scholarships s where s.id = any (v_aw);
  if v_state <> 'published,unpublished,unpublished' then raise exception '(D) %', v_state; end if;
  if not exists (select 1 from pipeline.admit_now_waiting_values w join pipeline.admin_control_events e on e.id = w.receipt_id and e.target = v_aw[1]::text where w.award_id = v_aw[1] and w.state = 'written') then raise exception '(D) the line has no receipt'; end if;
  update scholarship.scholarships set publication_status = 'unpublished' where id = v_aw[1];
  perform public.svc_scholarships_admit_now_v1('uniadmit', v_pr[1], 'publish', false);
  if (select s.publication_status from scholarship.scholarships s where s.id = v_aw[1]) = 'published' or (select w.state from pipeline.admit_now_waiting_values w where w.award_id = v_aw[1]) <> 'waiting' then raise exception '(D) a used PASS counts again'; end if;

  -- (E)
  perform public.svc_admit_now_pass_v1('acceptance', jsonb_build_array(jsonb_build_object('id', l #> '{2,id}', 'fingerprint', l #> '{2,fingerprint}', 'answer', 'PASS')));
  update scholarship.scholarships set award_value_text = coalesce(award_value_text, '') || ' changed' where id = v_aw[3];
  perform public.svc_scholarships_admit_now_v1('uniadmit', v_pr[3], 'publish', false);
  if (select s.publication_status from scholarship.scholarships s where s.id = v_aw[3]) = 'published' or (select count(*) from pipeline.admit_now_waiting_values w where w.award_id = v_aw[3]) <> 2 then raise exception '(E) a changed award uses the old PASS'; end if;

  -- (F)
  if security.admit_now_awards_go_v1(v_aw, 'auto-publish', true) <> '{}' then raise exception '(F) the other route publishes without a PASS'; end if;
  if (select count(*) from scholarship.scholarships where publication_status = 'published') <> v_live then raise exception '(F) a live award was taken off'; end if;
  raise exception 'CF-DBTEST-PASSED s2395: % (%): empty list publishes 3; named: 3 wait, 1 passed and published, 1 refused, a used and a changed one wait again', array_to_string(v_names, ', '), array_to_string(v_cc, ',');
end $t$;
