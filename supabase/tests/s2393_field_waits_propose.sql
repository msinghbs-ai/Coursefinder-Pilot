-- Guards: CF-247 s2393 FieldWaits-ForPass part 1 (DELIVERY-CONTRACT.md section 5, engine test 1). Run after its own migration, then rolled back.
-- Universities and courses are picked at run time: three universities of two countries whose live entry text was written by the engine and is proved again today once it is taken off (here only), one course more at
-- the first of them, and one course without a page, which gives nothing. Delivery: one course whose page proves its way of study. No value of this test is kept.
--   (A) with the empty list the step writes as today: each proved text goes live, and no line is proposed;
--   (B) with the field named: nothing is written, no feed shows a text, each proved value stands as one line with its fingerprint and proof, counted as WAITS_FOR_PASS; the course without a page keeps its own reason; asked
--       again, the same lines stand and none is added;
--   (C) one value passed, one refused: only the passed one is written, its receipt stands on its line, and Website v3 shows it; the refused one is HELD_BY_REVIEWER; the third still waits;
--   (D) a PASS for another wording of the same course does not count, by one character;
--   (E) a live value that is not the passed one undoes the write;
--   (F) a written value that is taken off waits for a new PASS;
--   (G) delivery waits and is written the same way; a field the engine cannot propose is closed by name.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  x record; y record; v_ids uuid[] := '{}'; v_cc text[] := '{}'; v_names text[] := '{}'; v_none uuid; v_del uuid; v_was text; v_unit uuid; r jsonb; d jsonb; v_n integer; v_line pipeline.admit_now_waiting_values; v_feed text; v_say text;
  c_list constant text := 'admit_now.pass_first_fields';
begin
  -- setup: one course at each of three universities, and a second one at the first; taken off here, then proved again
  for x in select z.* from (select k.iso_alpha2 cc, p.id, p.canonical_name nm, row_number() over (partition by k.iso_alpha2 order by count(*) desc) rn from catalogue.course_entry_requirements q join catalogue.courses c on c.id = q.course_id and c.lifecycle_status = 'active'
             join catalogue.providers p on p.id = c.provider_id and p.publication_status = 'published' join ref.countries k on k.id = p.country_id
            where q.status = 'active' and q.provenance->>'contract' = 's2226' and k.iso_alpha2 in ('AU', 'NZ', 'CA') group by 1, 2, 3) z where z.rn <= 8 order by (z.cc <> 'AU') desc, z.rn loop
    continue when cardinality(array_positions(v_cc, x.cc)) >= case when x.cc = 'AU' then 2 else 1 end or cardinality(v_ids) >= 4;
    v_n := 0;
    for y in select c.id, c.stable_key from catalogue.courses c where c.provider_id = x.id and c.lifecycle_status = 'active' and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id)
               and (select count(*) from catalogue.course_entry_requirements q where q.course_id = c.id and q.status = 'active') = 1 and exists (select 1 from catalogue.course_entry_requirements q where q.course_id = c.id and q.status = 'active' and q.provenance->>'contract' = 's2226')
              order by md5(c.id::text) limit 6 loop  -- fixed: the time limit
      begin
        update catalogue.course_entry_requirements q set status = 'inactive' where q.course_id = y.id and q.status = 'active';  -- test only: rolled back
        if security.admit_now_value_proved_v1('entry_wording', y.id)->>'reason' <> 'ROW_VERIFIED' then raise exception 's2393 not this one' using errcode = 'P0099'; end if;
        r := public.website_v3_course(y.stable_key); if r ? 'error' then raise exception 's2393 not this one' using errcode = 'P0099'; end if;
        v_ids := v_ids || y.id; v_n := v_n + 1;
      exception when sqlstate 'P0099' then null; end;
      exit when v_n >= case when v_names = '{}' then 2 else 1 end;
    end loop;
    if v_n > 0 then v_cc := v_cc || x.cc; v_names := v_names || x.nm; end if;
  end loop;
  if cardinality(v_ids) < 4 or cardinality(v_names) < 3 or (select count(distinct z) from unnest(v_cc) z) < 2 then raise exception 's2393 setup: % courses at %', cardinality(v_ids), v_names; end if;
  select c.id into v_none from catalogue.courses c where c.lifecycle_status = 'active' and not exists (select 1 from pipeline.coverage_course_pages g where g.course_id = c.id and g.status = 'bound')
     and not exists (select 1 from catalogue.course_entry_requirements q where q.course_id = c.id) limit 1;
  insert into pipeline.admit_now_units (provider_id, fields, course_ids, lane, state, courses) select c.provider_id, array['entry_wording'], v_ids || v_none, 's2393 test', 'running', 5 from catalogue.courses c where c.id = v_ids[1] returning id into v_unit;

  -- (A)
  update pipeline.platform_toolset_settings set value = '200' where toolset_key = 'pipeline' and key = 'admit_now.field_step_seconds';  -- test only
  begin
    r := security.admit_now_named_step_v1(v_unit, 'entry_wording', null);
    if (r #>> '{counts,filled}')::integer <> 4 or exists (select 1 from pipeline.admit_now_waiting_values) then raise exception '(A) the empty list changes the step: %', r; end if;
    raise exception 's2393 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;

  -- (B)
  update pipeline.platform_toolset_settings set value = '["entry_wording", "delivery"]' where toolset_key = 'pipeline' and key = c_list;  -- test only
  r := security.admit_now_named_step_v1(v_unit, 'entry_wording', null); d := r #> '{detail,entry_wording_outcomes}';
  if (r #>> '{counts,held,WAITS_FOR_PASS}')::integer <> 4 or (r #>> '{counts,filled}')::integer <> 0 or d->>v_none::text in ('ADMITTED', 'WAITS_FOR_PASS') then raise exception '(B) %', r; end if;
  if exists (select 1 from catalogue.course_entry_requirements q where q.course_id = any (v_ids) and q.status = 'active') then raise exception '(B) a text was written without a PASS'; end if;
  select count(*) into v_n from pipeline.admit_now_waiting_values w where w.course_id = any (v_ids) and w.state = 'waiting' and w.evidence_id is not null and w.evidence_sha256 ~ '^[0-9a-f]{64}$' and length(w.value->>'text') > 20 and w.proposed_by = 's2393 test';
  if v_n <> 4 then raise exception '(B) % whole lines of 4', v_n; end if;
  r := security.admit_now_named_step_v1(v_unit, 'entry_wording', null);
  if (select count(*) from pipeline.admit_now_waiting_values) <> 4 then raise exception '(B) asked again, lines are added'; end if;

  -- (C), (D): the answers are set by hand here; their route is part 2
  update pipeline.admit_now_waiting_values set state = 'passed', decided_by = 'test', decided_at = now() where course_id = v_ids[1];
  update pipeline.admit_now_waiting_values set state = 'held', decided_by = 'test', decided_at = now(), decision_reason = 'test' where course_id = v_ids[2];
  insert into pipeline.admit_now_waiting_values (provider_id, course_id, field, value, fingerprint, state, proposed_by, decided_by)
  select w.provider_id, w.course_id, w.field, jsonb_set(w.value, '{text}', to_jsonb((w.value->>'text') || '.')), encode(sha256(convert_to(jsonb_set(w.value, '{text}', to_jsonb((w.value->>'text') || '.'))::text, 'UTF8')), 'hex'), 'passed', 'test', 'test' from pipeline.admit_now_waiting_values w where w.course_id = v_ids[3];
  r := security.admit_now_named_step_v1(v_unit, 'entry_wording', null); d := r #> '{detail,entry_wording_outcomes}';
  if d->>v_ids[1]::text <> 'ADMITTED' or d->>v_ids[2]::text <> 'HELD_BY_REVIEWER' or d->>v_ids[3]::text <> 'WAITS_FOR_PASS' or d->>v_ids[4]::text <> 'WAITS_FOR_PASS' then raise exception '(C/D) %', r; end if;
  select * into v_line from pipeline.admit_now_waiting_values w where w.course_id = v_ids[1];
  if v_line.state <> 'written' or v_line.receipt_id is distinct from (r #>> '{receipt_ids,0}')::bigint or not exists (select 1 from pipeline.admin_control_events e where e.id = v_line.receipt_id and e.detail->>'course_id' = v_ids[1]::text) then raise exception '(C) the line does not hold its receipt: %', to_jsonb(v_line); end if;
  if (select array_agg(q.course_id) from catalogue.course_entry_requirements q where q.course_id = any (v_ids) and q.status = 'active' and q.kind = 'prior_qualification' and q.description = v_line.value->>'text') is distinct from array[v_ids[1]] then raise exception '(C) another text is live'; end if;
  select public.website_v3_course(c.stable_key) #>> '{item,entry,requirements_note}' into v_feed from catalogue.courses c where c.id = v_ids[1];
  if regexp_replace(btrim(coalesce(v_feed, '')), '\s+', ' ', 'g') <> regexp_replace(btrim(v_line.value->>'text'), '\s+', ' ', 'g') then raise exception '(C) Website v3 shows %', left(v_feed, 120); end if;

  -- (E)
  begin
    update pipeline.admit_now_waiting_values set state = 'passed', value = jsonb_build_object('text', 'another text') where id = v_line.id;
    perform security.admit_now_pass_done_v1('entry_wording', v_ids[1], 1);
    raise exception '(E) a value that was not passed stands';
  exception when others then if sqlerrm not like 'WRITTEN_WITHOUT_ITS_PASS%' then raise; end if; end;

  -- (F)
  update catalogue.course_entry_requirements q set status = 'inactive' where q.course_id = v_ids[1] and q.status = 'active';
  r := security.admit_now_named_step_v1(v_unit, 'entry_wording', null);
  if r #>> array['detail', 'entry_wording_outcomes', v_ids[1]::text] <> 'WAITS_FOR_PASS' or (select w.state from pipeline.admit_now_waiting_values w where w.id = v_line.id) <> 'waiting' then raise exception '(F) a value that was taken off comes back: %', r; end if;

  -- (G)
  for x in select c.id, c.delivery_mode from catalogue.courses c where c.lifecycle_status = 'active' and nullif(btrim(c.delivery_mode), '') is not null
              and c.provider_id in (select q.provider_id from pipeline.reader_rules q where q.rule_key = 'delivery_patterns' and q.state = 'active') and exists (select 1 from pipeline.coverage_course_pages g where g.course_id = c.id and g.status = 'bound') order by md5(c.id::text) limit 60 loop  -- fixed: the time limit
    begin
      update catalogue.courses set delivery_mode = null where id = x.id;  -- test only: rolled back
      if (select p.reason from security.admit_now_delivery_proofs_v1(array[x.id]) p) <> 'ROW_VERIFIED' then raise exception 's2393 not this one' using errcode = 'P0099'; end if;
      v_del := x.id; exit;
    exception when sqlstate 'P0099' then null; end;
  end loop;
  if v_del is not null then
    update pipeline.admit_now_units set course_ids = array[v_del], detail = '{}' where id = v_unit;
    r := security.admit_now_named_step_v1(v_unit, 'delivery', null);
    if r #>> '{counts,held,WAITS_FOR_PASS}' <> '1' or (select c.delivery_mode from catalogue.courses c where c.id = v_del) is not null then raise exception '(G) delivery does not wait: %', r; end if;
    update pipeline.admit_now_waiting_values set state = 'passed', decided_by = 'test' where course_id = v_del and field = 'delivery';
    r := security.admit_now_named_step_v1(v_unit, 'delivery', null); v_was := (select c.delivery_mode from catalogue.courses c where c.id = v_del);
    if not (r #>> '{counts,filled}' = '1' and v_was = (select w.value->>'delivery_mode' from pipeline.admit_now_waiting_values w where w.course_id = v_del and w.field = 'delivery' and w.state = 'written')
            or r #>> array['detail', 'delivery_outcomes', v_del::text] = 'CONSUMER_MISMATCH' and v_was is null and exists (select 1 from pipeline.admit_now_waiting_values w where w.course_id = v_del and w.field = 'delivery' and w.state = 'passed')) then raise exception '(G) delivery: %', r; end if;
    v_say := 'delivery waited, then: ' || (r #>> array['detail', 'delivery_outcomes', v_del::text]);
  else v_say := 'no course proves its way of study today'; end if;
  update pipeline.platform_toolset_settings set value = '["description"]' where toolset_key = 'pipeline' and key = c_list;
  if security.admit_now_pass_gate_v1('description', v_ids[1], 'test') is distinct from 'FIELD_CANNOT_WAIT' or security.admit_now_pass_gate_v1('entry_wording', v_ids[2], 'test') is not null then raise exception '(G) a field that cannot wait'; end if;

  raise exception 'CF-DBTEST-PASSED s2393: % (%): empty list writes 4; named: 0 written, 4 lines; 1 passed and live on Website v3, 1 refused, 2 wait, one of them with a PASS for other words; %', array_to_string(v_names, ', '), array_to_string(v_cc, ','), v_say;
end $t$;
