-- Guards: CF-247 s2395 FieldWaits-ForPass part 3, the swap of a live entry text (S2-Acceptance, 2 January 2027 17:49; DELIVERY-CONTRACT.md section 5, engine test 1). Run after s2393, s2394 and s2395, then rolled back.
-- Three courses with a live clause, at three universities of two countries, are picked at run time; an older wording, read from an older copy of the same page, is made live inside the test. One of them has a page that did not change.
--   (A) the empty list: the swap works as before and proposes nothing;
--   (B) named: a preview proposes nothing; the swap leaves the old text live, byte for byte and without a receipt, and proposes the new one; both feeds still show the old one; asked again, no line is added;
--   (C) the page that did not change stays UNCHANGED and proposes nothing;
--   (D) refused: the old text stays. A PASS for other words does not count;
--   (E) passed: old out, new in, two receipts, the line holds its receipt, Website v3 shows exactly the passed text.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  x record; y record; v_ids uuid[] := '{}'; v_pr uuid[] := '{}'; v_cc text[] := '{}'; v_names text[] := '{}'; v_same uuid; r jsonb; v_was jsonb; v_ev bigint; v_doc uuid; v_line pipeline.admit_now_waiting_values; v_feed text; i integer;
  c_old constant text := 'An older wording of the clause, before the page changed.'; c_why constant text := 'rolled-back test s2395';
begin
  for x in select z.* from (select k.iso_alpha2 cc, p.id, p.canonical_name nm, row_number() over (partition by k.iso_alpha2 order by count(*) desc) rn from catalogue.course_entry_requirements q join catalogue.courses c on c.id = q.course_id and c.lifecycle_status = 'active'
             join catalogue.providers p on p.id = c.provider_id and p.publication_status = 'published' join ref.countries k on k.id = p.country_id
            where q.status = 'active' and q.provenance->>'contract' = 's2226' group by 1, 2, 3) z where z.rn <= 8 order by (z.cc <> 'AU') desc, z.rn loop  -- fixed: the time limit
    continue when cardinality(v_ids) >= 3 or (x.cc = 'AU' and cardinality(array_positions(v_cc, 'AU')) >= 2) or (x.cc <> 'AU' and cardinality(v_cc) >= 1);
    for y in select c.id, c.stable_key, q.id qid, q.evidence_id from catalogue.courses c join catalogue.course_entry_requirements q on q.course_id = c.id and q.status = 'active' where c.provider_id = x.id and c.lifecycle_status = 'active' and q.provenance->>'contract' = 's2226'
               and (select count(*) from catalogue.course_entry_requirements o where o.course_id = c.id and o.status = 'active') = 1 and not exists (select 1 from pipeline.manual_locks l where l.entity_id in (c.id, x.id)) order by md5(c.id::text) limit 8 loop  -- fixed: the time limit
      continue when public.website_v3_course(y.stable_key) ? 'error' or security.admit_now_entry_replace_v1(array[y.id], c_why) #>> '{rows,0,outcome}' is distinct from 'UNCHANGED';
      if v_same is null and cardinality(v_ids) = 1 then v_same := y.id; continue; end if;
      insert into pipeline.evidence_artifacts select (jsonb_populate_record(a, jsonb_build_object('id', gen_random_uuid(), 'content_hash', encode(sha256(convert_to(y.id::text, 'UTF8')), 'hex'), 'captured_at', a.captured_at - interval '30 days', 'evidence_group_key', null, 'capture_version', null))).*
        from pipeline.evidence_artifacts a where a.id = y.evidence_id returning id into v_doc;
      update catalogue.course_entry_requirements q set evidence_id = v_doc, description = c_old, quote = c_old where q.id = y.qid;  -- test only: rolled back
      if security.admit_now_entry_replace_v1(array[y.id], c_why) #>> '{rows,0,outcome}' <> 'WOULD_REPLACE' then raise exception 's2395 setup: % is not replaceable', y.id; end if;
      v_ids := v_ids || y.id; v_cc := v_cc || x.cc; v_names := v_names || x.nm; exit;
    end loop;
  end loop;
  if cardinality(v_ids) < 3 or v_same is null or (select count(distinct z) from unnest(v_cc) z) < 2 then raise exception 's2395 setup: % courses at %, unchanged %', cardinality(v_ids), v_names, v_same; end if;

  -- (A)
  begin
    r := security.admit_now_entry_replace_v1(array[v_ids[1]], c_why, false);
    if r #>> '{rows,0,outcome}' <> 'REPLACED' or exists (select 1 from pipeline.admit_now_waiting_values) then raise exception '(A) %', left(r::text, 1200); end if;
    raise exception 's2395 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;

  -- (B), (C)
  update pipeline.platform_toolset_settings set value = '["entry_wording"]' where toolset_key = 'pipeline' and key = 'admit_now.pass_first_fields';  -- test only
  select jsonb_agg(to_jsonb(q) order by q.id) into v_was from catalogue.course_entry_requirements q where q.course_id = any (v_ids || v_same);
  select max(id) into v_ev from pipeline.admin_control_events;
  r := security.admit_now_entry_replace_v1(v_ids || v_same, c_why);
  if (r #>> '{counts,WOULD_REPLACE}')::integer <> 3 or exists (select 1 from pipeline.admit_now_waiting_values) then raise exception '(B) the preview: %', left(r::text, 1200); end if;
  for i in 1 .. 2 loop
    r := security.admit_now_entry_replace_v1(v_ids || v_same, c_why, false);
    if (r #>> '{counts,WAITS_FOR_PASS}')::integer is distinct from 3 or (r #>> '{counts,UNCHANGED}')::integer is distinct from 1 then raise exception '(B/C) %', left(r::text, 1200); end if;
  end loop;
  if (select jsonb_agg(to_jsonb(q) order by q.id) from catalogue.course_entry_requirements q where q.course_id = any (v_ids || v_same)) is distinct from v_was
     or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and (e.detail->>'course_id')::uuid = any (v_ids || v_same)) then raise exception '(B) a live text was touched without a PASS'; end if;
  if (select count(*) from pipeline.admit_now_waiting_values w where w.course_id = any (v_ids) and w.state = 'waiting' and length(w.value->>'text') > 20 and w.evidence_id is not null) <> 3 or (select count(*) from pipeline.admit_now_waiting_values) <> 3 then raise exception '(B) the lines'; end if;
  for i in 1 .. 3 loop
    select public.website_v3_course(c.stable_key) #>> '{item,entry,requirements_note}' into v_feed from catalogue.courses c where c.id = v_ids[i];
    if v_feed is distinct from c_old then raise exception '(B) Website v3 of % shows %', v_names[i], left(v_feed, 120); end if;
  end loop;

  -- (D)
  perform public.svc_admit_now_pass_v1('acceptance', (select jsonb_agg(jsonb_build_object('id', w.id, 'fingerprint', w.fingerprint, 'answer', case when w.course_id = v_ids[1] then 'PASS' else 'HOLD' end, 'reason', 'a later condition is missing')) from pipeline.admit_now_waiting_values w where w.course_id in (v_ids[1], v_ids[2])));
  insert into pipeline.admit_now_waiting_values (provider_id, course_id, field, value, fingerprint, state, proposed_by, decided_by)
  select w.provider_id, w.course_id, w.field, w.value || jsonb_build_object('text', (w.value->>'text') || '.'), encode(sha256(convert_to((w.value || jsonb_build_object('text', (w.value->>'text') || '.'))::text, 'UTF8')), 'hex'), 'passed', 'test', 'test' from pipeline.admit_now_waiting_values w where w.course_id = v_ids[3];
  r := security.admit_now_entry_replace_v1(array[v_ids[2], v_ids[3]], c_why, false);
  if (r #>> '{counts,HELD_BY_REVIEWER}')::integer is distinct from 1 or (r #>> '{counts,WAITS_FOR_PASS}')::integer is distinct from 1 then raise exception '(D) %', left(r::text, 1200); end if;
  if (select count(*) from catalogue.course_entry_requirements q where q.course_id in (v_ids[2], v_ids[3]) and q.status = 'active' and q.description = c_old) <> 2 then raise exception '(D) the old text is gone'; end if;

  -- (E)
  r := security.admit_now_entry_replace_v1(array[v_ids[1]], c_why, false);
  select * into v_line from pipeline.admit_now_waiting_values w where w.course_id = v_ids[1];
  if r #>> '{rows,0,outcome}' <> 'REPLACED' or jsonb_array_length(r #> '{rows,0,receipts,old_out}') <> 1 or v_line.state <> 'written' or v_line.receipt_id is distinct from (r #>> '{rows,0,receipts,new_in}')::bigint then raise exception '(E) % %', left(r::text, 1000), v_line.state; end if;
  if (select array_agg(q.description) from catalogue.course_entry_requirements q where q.course_id = v_ids[1] and q.status = 'active' and q.kind = 'prior_qualification') is distinct from array[v_line.value->>'text'] then raise exception '(E) another text is live'; end if;
  select public.website_v3_course(c.stable_key) #>> '{item,entry,requirements_note}' into v_feed from catalogue.courses c where c.id = v_ids[1];
  if regexp_replace(btrim(coalesce(v_feed, '')), '\s+', ' ', 'g') <> regexp_replace(btrim(v_line.value->>'text'), '\s+', ' ', 'g') then raise exception '(E) Website v3 shows %', left(v_feed, 120); end if;
  raise exception 'CF-DBTEST-PASSED s2395 swap: % (%): empty list swaps; named: 3 old texts stay live, 1 unchanged page proposes nothing, 1 refused, 1 with a PASS for other words waits, 1 passed and swapped with its receipts', array_to_string(v_names, ', '), array_to_string(v_cc, ',');
end $t$;
