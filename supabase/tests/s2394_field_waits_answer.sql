-- Guards: CF-247 s2394 FieldWaits-ForPass part 2 (DELIVERY-CONTRACT.md section 5, engine test 1). Run after its own migration (and s2393), then rolled back.
-- Courses are picked at run time: one at each of three universities of two countries whose entry text was written by the engine and is proved again once it is taken off (here only). No value of this test is kept.
--   (A) closed: to a signed-in caller, to a name that is no reviewer, to an empty list and to more lines than the setting allows;
--   (B) the list gives each waiting value whole, with its sentence, page and fingerprint, and an unknown state gives none;
--   (C) one call answers a list: a PASS and a HOLD are recorded; a wrong fingerprint, an unknown line, a HOLD without a reason, another word and the asking lane's own value are each refused by name, and nothing of them moves;
--       one receipt holds them all;
--   (D) the next run writes the passed value and only that; then the answer can't be changed; until then it can;
--   (E) the whole way: proposed, passed, written, live on Website v3 and Zoho v3.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare x record; y record; v_ids uuid[] := '{}'; v_cc text[] := '{}'; v_names text[] := '{}'; v_unit uuid; r jsonb; l jsonb; v_n integer; v_hit boolean; v_key text; v_note text;
begin
  for x in select z.* from (select k.iso_alpha2 cc, p.id, p.canonical_name nm, row_number() over (partition by k.iso_alpha2 order by count(*) desc) rn from catalogue.course_entry_requirements q join catalogue.courses c on c.id = q.course_id and c.lifecycle_status = 'active'
             join catalogue.providers p on p.id = c.provider_id and p.publication_status = 'published' join ref.countries k on k.id = p.country_id
            where q.status = 'active' and q.provenance->>'contract' = 's2226' and k.iso_alpha2 in ('AU', 'NZ', 'CA') group by 1, 2, 3) z where z.rn <= 8 order by (z.cc <> 'AU') desc, z.rn loop
    continue when cardinality(array_positions(v_cc, x.cc)) >= case when x.cc = 'AU' then 2 else 1 end or cardinality(v_ids) >= 3;
    v_hit := false;
    for y in select c.id, c.stable_key from catalogue.courses c where c.provider_id = x.id and c.lifecycle_status = 'active' and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = c.id)
               and (select count(*) from catalogue.course_entry_requirements q where q.course_id = c.id and q.status = 'active') = 1 and exists (select 1 from catalogue.course_entry_requirements q where q.course_id = c.id and q.status = 'active' and q.provenance->>'contract' = 's2226')
              order by md5(c.id::text) limit 6 loop  -- fixed: the time limit
      begin
        update catalogue.course_entry_requirements q set status = 'inactive' where q.course_id = y.id and q.status = 'active';  -- test only: rolled back
        if security.admit_now_value_proved_v1('entry_wording', y.id)->>'reason' <> 'ROW_VERIFIED' or public.website_v3_course(y.stable_key) ? 'error' then raise exception 's2394 not this one' using errcode = 'P0099'; end if;
        v_ids := v_ids || y.id; v_hit := true;
      exception when sqlstate 'P0099' then null; end;
      exit when v_hit;
    end loop;
    if v_hit then v_cc := v_cc || x.cc; v_names := v_names || x.nm; end if;
  end loop;
  if cardinality(v_ids) < 3 or (select count(distinct z) from unnest(v_cc) z) < 2 then raise exception 's2394 setup: % courses at %', cardinality(v_ids), v_names; end if;
  update pipeline.platform_toolset_settings set value = '["entry_wording"]' where toolset_key = 'pipeline' and key = 'admit_now.pass_first_fields';  -- test only
  update pipeline.platform_toolset_settings set value = '200' where toolset_key = 'pipeline' and key = 'admit_now.field_step_seconds';  -- test only
  insert into pipeline.admit_now_units (provider_id, fields, course_ids, lane, state, courses) select c.provider_id, array['entry_wording'], v_ids, 's2394 maker', 'running', 3 from catalogue.courses c where c.id = v_ids[1] returning id into v_unit;
  r := security.admit_now_named_step_v1(v_unit, 'entry_wording', null);
  if r #>> '{counts,held,WAITS_FOR_PASS}' <> '3' then raise exception 's2394 setup: %', r; end if;

  -- (A)
  if has_function_privilege('authenticated', 'public.svc_admit_now_pass_v1(text,jsonb)', 'execute') or has_function_privilege('authenticated', 'public.svc_admit_now_waiting_v1(uuid,text,text,bigint,integer)', 'execute') then raise exception '(A) open to a signed-in caller'; end if;
  begin perform public.svc_admit_now_pass_v1('nobody', '[{"id": 1}]'); raise exception '(A) a stranger answers'; exception when insufficient_privilege then null; end;
  begin perform public.svc_admit_now_pass_v1('acceptance', '[]'); raise exception '(A) an empty list'; exception when sqlstate '22023' then null; end;
  begin
    update pipeline.platform_toolset_settings set value = '1' where toolset_key = 'pipeline' and key = 'admit_now.pass_lines_per_call';
    perform public.svc_admit_now_pass_v1('acceptance', '[{"id": 1}, {"id": 2}]'); raise exception '(A) too many lines';
  exception when sqlstate '22023' then null; end;

  -- (B)
  l := public.svc_admit_now_waiting_v1(p_field => 'entry_wording')->'lines';
  select count(*) into v_n from jsonb_array_elements(l) e where (e->>'course_id')::uuid = any (v_ids) and length(e #>> '{value,text}') > 20 and e->>'fingerprint' ~ '^[0-9a-f]{64}$' and e->>'url' like 'http%' and e->>'quote' = e #>> '{value,text}' and e->>'proposed_by' = 's2394 maker';
  if v_n <> 3 or jsonb_array_length(public.svc_admit_now_waiting_v1(p_state => 'nothing')->'lines') <> 0 then raise exception '(B) % whole lines of 3', v_n; end if;
  select jsonb_agg(e order by array_position(v_ids, (e->>'course_id')::uuid)) into l from jsonb_array_elements(l) e where (e->>'course_id')::uuid = any (v_ids);

  -- (C)
  r := public.svc_admit_now_pass_v1('Acceptance', jsonb_build_array(
    jsonb_build_object('id', l #> '{0,id}', 'fingerprint', l #> '{0,fingerprint}', 'answer', 'pass'),
    jsonb_build_object('id', l #> '{1,id}', 'fingerprint', l #> '{1,fingerprint}', 'answer', 'HOLD', 'reason', 'a condition further down is missing'),
    jsonb_build_object('id', l #> '{2,id}', 'fingerprint', l #> '{0,fingerprint}', 'answer', 'PASS'),
    jsonb_build_object('id', -1, 'fingerprint', l #> '{2,fingerprint}', 'answer', 'PASS'),
    jsonb_build_object('id', l #> '{2,id}', 'fingerprint', l #> '{2,fingerprint}', 'answer', 'HOLD'),
    jsonb_build_object('id', l #> '{2,id}', 'fingerprint', l #> '{2,fingerprint}', 'answer', 'maybe')));
  if r->>'passed' <> '1' or r->>'held' <> '1' or r->>'refused' <> '4' or (select string_agg(a->>'why', ',' order by n) from jsonb_array_elements(r->'answers') with ordinality t(a, n)) <> 'ANOTHER_VALUE,UNKNOWN_LINE,HOLD_NEEDS_ITS_REASON,ANSWER_PASS_OR_HOLD' then raise exception '(C) %', r; end if;
  update pipeline.platform_toolset_settings set value = '["acceptance", "s2394 maker"]' where toolset_key = 'pipeline' and key = 'admit_now.pass_reviewers';
  if public.svc_admit_now_pass_v1('s2394 maker', jsonb_build_array(jsonb_build_object('id', l #> '{2,id}', 'fingerprint', l #> '{2,fingerprint}', 'answer', 'PASS'))) #>> '{answers,0,why}' <> 'OWN_PROPOSAL' then raise exception '(C) a lane passes its own value'; end if;
  if (select string_agg(w.state, ',' order by array_position(v_ids, w.course_id)) from pipeline.admit_now_waiting_values w where w.course_id = any (v_ids)) <> 'passed,held,waiting' then raise exception '(C) a refused answer moved a line'; end if;
  if not exists (select 1 from pipeline.admin_control_events e where e.id = (r->>'receipt')::bigint and jsonb_array_length(e.detail->'answers') = 6) then raise exception '(C) no whole receipt'; end if;
  if exists (select 1 from catalogue.course_entry_requirements q where q.course_id = any (v_ids) and q.status = 'active') then raise exception '(C) an answer wrote a value'; end if;

  -- (D) the answer on the second course is changed to PASS, then the run
  r := public.svc_admit_now_pass_v1('acceptance', jsonb_build_array(jsonb_build_object('id', l #> '{1,id}', 'fingerprint', l #> '{1,fingerprint}', 'answer', 'PASS', 'reason', 'read again, complete')));
  if r->>'passed' <> '1' then raise exception '(D) an answer can''t be changed: %', r; end if;
  r := security.admit_now_named_step_v1(v_unit, 'entry_wording', null);
  if r #>> '{counts,filled}' <> '2' or r #>> '{counts,held,WAITS_FOR_PASS}' <> '1' or (select count(*) from catalogue.course_entry_requirements q where q.course_id = any (v_ids) and q.status = 'active' and q.kind = 'prior_qualification') <> 2 then raise exception '(D) %', r; end if;
  if public.svc_admit_now_pass_v1('acceptance', jsonb_build_array(jsonb_build_object('id', l #> '{0,id}', 'fingerprint', l #> '{0,fingerprint}', 'answer', 'HOLD', 'reason', 'too late for this'))) #>> '{answers,0,why}' <> 'ALREADY_WRITTEN' then raise exception '(D) a written value is answered again'; end if;

  -- (E)
  for i in 1 .. 2 loop
    select c.stable_key into v_key from catalogue.courses c where c.id = v_ids[i]; v_note := regexp_replace(btrim(l #>> array[(i - 1)::text, 'value', 'text']), '\s+', ' ', 'g');
    if regexp_replace(btrim(coalesce(public.website_v3_course(v_key) #>> '{item,entry,requirements_note}', '')), '\s+', ' ', 'g') <> v_note then raise exception '(E) Website v3 does not show the passed text at %', v_names[i]; end if;
    if regexp_replace(btrim(coalesce(public.zoho_v3_course(v_key, null) #>> '{item,entry,requirements_note}', '')), '\s+', ' ', 'g') <> v_note then raise exception '(E) Zoho v3 does not show the passed text at %', v_names[i]; end if;
  end loop;
  raise exception 'CF-DBTEST-PASSED s2394: % (%): 3 proposed, 2 passed, written and live on both feeds, 1 waits; 5 wrong answers refused by name', array_to_string(v_names, ', '), array_to_string(v_cc, ',');
end $t$;
