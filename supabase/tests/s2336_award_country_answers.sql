-- Guards: CF-247 s2336 Awards-CountryListByDecision (COORD-S1 release 559 section 2). Rolled back. The awards are rows held today, named by the first part of their id; every quote is read from the award's own stored copy
-- inside this transaction, not typed here.
--   (A) list: the decision that an earlier receipt recorded and the website never showed is made again; the website then shows exactly these countries; the reverse puts row, reading and lock back byte for byte;
--       the earlier receipt (of before this change) is then reversed as it always was;
--   (B) no_limit: the website answers "unrestricted" with an empty list, the read criteria are set aside, and neither reader writes over it; reversed exactly;
--   (C) not_stated without a quote: "unknown", and the receipt lists the countries the copy prints; reversed exactly;
--   (D) round_over: the award is gone from the website and from Zoho; reversed, it shows again;
--   (E) refused by name, nothing written; a preview tells the outcome and writes nothing.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  dg constant text := 's2336 rolled-back test'; t0 timestamptz := clock_timestamp(); r jsonb; v jsonb; v_old pipeline.admin_control_events; a_list uuid; a_free uuid; a_few uuid; a_later uuid; ev uuid; q text; tx text; rec bigint; v_out text := '';
  snap jsonb; n integer; x record; v_codes jsonb; v_item jsonb;
begin
  select e.* into v_old from pipeline.admin_control_events e where e.area = 'scholarships' and e.action = 'delegated_decision' and e.detail->>'kind' = 'country_limit' and not (e.detail->'before' ? 'answer_v')
     and not exists (select 1 from pipeline.admin_control_events z where z.action = 'delegated_decision_reverse' and z.detail->>'reverses' = e.id::text) order by e.id limit 1;
  if v_old.id is null then raise exception 's2336 fixture: no earlier decision on countries stands'; end if;
  a_list := (v_old.detail->>'scholarship_id')::uuid;
  select s.id into a_free from scholarship.scholarships s where s.id::text like 'e8a05dc5-%' and s.publication_status = 'published';
  select s.id into a_few from scholarship.scholarships s where s.id::text like '89490a02-%' and s.publication_status = 'published';
  select s.id into a_later from scholarship.scholarships s where s.id::text like '85ba7de3-%' and s.publication_status = 'published' and s.application_close_date > current_date + 1;
  if a_free is null or a_few is null or a_later is null then raise exception 's2336 fixture: an award of the test is not shown today'; end if;

  -- (A)
  select jsonb_build_object('s', to_jsonb(s) - 'updated_at', 'r', (select to_jsonb(z) from scholarship.nationality_readings z where z.scholarship_id = s.id), 'l', (select to_jsonb(l) - 'set_at' from pipeline.manual_locks l where l.entity = 'scholarship' and l.entity_id = s.id and l.field = 'nationalities'))
    into snap from scholarship.scholarships s where s.id = a_list;
  if snap#>'{r,codes}' is not distinct from snap#>'{s,nationalities}' then raise exception 's2336 fixture: the website already shows the earlier decision'; end if;
  v_item := (v_old.detail->'item') || jsonb_build_object('answer', 'list');
  r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(v_item || '{"preview": true}'), dg, dg);
  if r#>>'{items,0,outcome}' is distinct from 'would_decide' or r#>>'{items,0,after,shown,website}' is distinct from 'restricted' or (r->>'decided')::int <> 0 then raise exception 's2336 (A) preview: %', r; end if;
  if (select to_jsonb(z) from scholarship.nationality_readings z where z.scholarship_id = a_list) is distinct from snap->'r' then raise exception 's2336 (A): the preview wrote'; end if;
  r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(v_item), dg, dg);
  rec := (r#>>'{items,0,receipt}')::bigint; if rec is null then raise exception 's2336 (A): %', r; end if;
  select jsonb_agg(c order by c) into v_codes from jsonb_array_elements_text(v_item->'countries') c;
  v := public.website_v3_scholarship((select s.stable_key from scholarship.scholarships s where s.id = a_list))->'item';
  if v->'citizenship_eligibility' is distinct from v_codes or v->'eligible_countries_list' is distinct from v_codes or v->>'nationality_eligibility_status' is distinct from 'restricted' then raise exception 's2336 (A): the website shows % %', v->'citizenship_eligibility', v->>'nationality_eligibility_status'; end if;
  select jsonb_build_object('keyword', s.name, 'provider_ids', jsonb_build_array(p.stable_key), 'nationality_codes', jsonb_build_array(v_codes->>0)) into tx from scholarship.scholarships s join catalogue.providers p on p.id = s.provider_id where s.id = a_list;
  if position(v->>'scholarship_id' in public.website_v2_scholarships(tx::jsonb, 1, 50)::text) = 0 then raise exception 's2336 (A): the search by country does not find the award'; end if;
  perform security.delegated_scholarship_reverse_v1(rec, dg, dg);
  if (select jsonb_build_object('s', to_jsonb(s) - 'updated_at', 'r', (select to_jsonb(z) from scholarship.nationality_readings z where z.scholarship_id = s.id), 'l', (select to_jsonb(l) - 'set_at' from pipeline.manual_locks l where l.entity = 'scholarship' and l.entity_id = s.id and l.field = 'nationalities'))
        from scholarship.scholarships s where s.id = a_list) is distinct from snap then raise exception 's2336 (A): the reverse is not exact'; end if;
  -- a decision on the same award stands after it, although reversed: the route refuses the older receipt, as before this change; that row is moved out of the way inside this test
  update pipeline.admin_control_events e set detail = e.detail || '{"kind": "country_limit, reversed in the test"}' where e.id = rec;
  r := security.delegated_scholarship_reverse_v1(v_old.id, dg, dg);
  if (select to_jsonb(s.nationalities) from scholarship.scholarships s where s.id = a_list) is distinct from coalesce(nullif(v_old.detail#>'{before,nationalities}', 'null'::jsonb), '[]'::jsonb)
     or (select to_jsonb(z) from scholarship.nationality_readings z where z.scholarship_id = a_list) is distinct from snap->'r' then raise exception 's2336 (A): the earlier receipt is not reversed as before: %', r; end if;
  v_out := 'A list: ' || jsonb_array_length(v_codes) || ' countries on the website, before ' || coalesce(jsonb_array_length(snap#>'{r,codes}'), 0) || '; reversed exactly, the earlier receipt too | ';

  -- (B)
  select s.evidence_id, btrim(substr(regexp_replace(z.output->>'text', '\s+', ' ', 'g'), 300, 90)) into ev, q from scholarship.scholarships s join pipeline.reader_job_results z on z.evidence_id = s.evidence_id and z.route = 'page_text_v1' and z.status = 'ok' where s.id = a_free order by z.recorded_at desc limit 1;
  select jsonb_build_object('s', to_jsonb(s) - 'updated_at', 'r', (select to_jsonb(z) from scholarship.nationality_readings z where z.scholarship_id = s.id), 'c', (select jsonb_agg(to_jsonb(c) order by c.id) from scholarship.criteria c where c.scholarship_id = s.id)) into snap from scholarship.scholarships s where s.id = a_free;
  r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(jsonb_build_object('scholarship_id', a_free, 'answer', 'no_limit', 'rule', 1, 'evidence_id', ev, 'quote', q)), dg, dg);
  rec := (r#>>'{items,0,receipt}')::bigint; if rec is null then raise exception 's2336 (B): %', r; end if;
  v := public.website_v3_scholarship((select s.stable_key from scholarship.scholarships s where s.id = a_free))->'item'; n := (r#>>'{items,0,after,criteria_set_aside}')::int;
  if v->>'nationality_eligibility_status' is distinct from 'unrestricted' or v->'citizenship_eligibility' is distinct from '[]'::jsonb or n = 0 then raise exception 's2336 (B): the website shows %, % criteria set aside', v->>'nationality_eligibility_status', n; end if;
  update scholarship.nationality_readings z set read_at = '-infinity' where z.scholarship_id = a_free;  -- the next one the reader would take
  perform security.scholarship_nationality_read_v1(); perform security.scholarship_criteria_apply_v1(a_free);
  if (select z.reader_version from scholarship.nationality_readings z where z.scholarship_id = a_free) is distinct from 'delegated-decision-v1'
     or exists (select 1 from scholarship.criteria c where c.scholarship_id = a_free and c.status = 'active' and c.criterion_type = 'nationality') then raise exception 's2336 (B): a reader wrote over the decision'; end if;
  perform security.delegated_scholarship_reverse_v1(rec, dg, dg);
  if (select jsonb_build_object('s', to_jsonb(s) - 'updated_at', 'r', (select to_jsonb(z) from scholarship.nationality_readings z where z.scholarship_id = s.id)) from scholarship.scholarships s where s.id = a_free) is distinct from snap - 'c'
     or exists (select 1 from jsonb_array_elements(snap->'c') o join scholarship.criteria c on c.id = (o->>'id')::uuid where o->>'criterion_type' = 'nationality' and to_jsonb(c) is distinct from o)
     or exists (select 1 from pipeline.manual_locks l where l.entity = 'scholarship' and l.entity_id = a_free and l.field = 'nationalities') then raise exception 's2336 (B): the reverse is not exact'; end if;
  v_out := v_out || 'B no_limit: unrestricted, ' || n || ' criteria set aside, both readers leave it; reversed exactly | ';

  -- (C)
  r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(jsonb_build_object('scholarship_id', a_free, 'answer', 'not_stated', 'rule', 1, 'evidence_id', ev)), dg, dg);
  rec := (r#>>'{items,0,receipt}')::bigint; if rec is null then raise exception 's2336 (C): %', r; end if;
  v := public.website_v3_scholarship((select s.stable_key from scholarship.scholarships s where s.id = a_free))->'item';
  if v->>'nationality_eligibility_status' is distinct from 'unknown' or v->'citizenship_eligibility' is distinct from '[]'::jsonb or not (r#>'{items,0,after,printed}' ? 'US') then raise exception 's2336 (C): % %', v->>'nationality_eligibility_status', r#>'{items,0,after}'; end if;
  perform security.delegated_scholarship_reverse_v1(rec, dg, dg);
  if (select to_jsonb(z) from scholarship.nationality_readings z where z.scholarship_id = a_free) is distinct from snap->'r' then raise exception 's2336 (C): the reverse is not exact'; end if;
  v_out := v_out || 'C not_stated: unknown | ';

  -- (D)
  select s.evidence_id, btrim(substr(regexp_replace(z.output->>'text', '\s+', ' ', 'g'), 300, 90)) into ev, q from scholarship.scholarships s join pipeline.reader_job_results z on z.evidence_id = s.evidence_id and z.route = 'page_text_v1' and z.status = 'ok' where s.id = a_few order by z.recorded_at desc limit 1;
  r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(jsonb_build_object('scholarship_id', a_few, 'answer', 'round_over', 'rule', 1, 'evidence_id', ev, 'quote', q)), dg, dg);
  rec := (r#>>'{items,0,receipt}')::bigint; if rec is null or r#>'{items,0,after,shown}' is distinct from '{"zoho": "gone", "website": "gone"}'::jsonb then raise exception 's2336 (D): %', r; end if;
  r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(jsonb_build_object('scholarship_id', a_few, 'answer', 'round_over', 'rule', 1, 'evidence_id', ev, 'quote', q)), dg, dg);
  if r#>>'{items,0,reason}' is distinct from 'REFUSED: NOT_SHOWN' then raise exception 's2336 (D) again: %', r; end if;
  perform security.delegated_scholarship_reverse_v1(rec, dg, dg);
  if jsonb_typeof(public.website_v3_scholarship((select s.stable_key from scholarship.scholarships s where s.id = a_few))->'item') is distinct from 'object' then raise exception 's2336 (D): the award does not show again'; end if;
  v_out := v_out || 'D round_over: gone from both feeds, back again | ';

  -- (E)
  select md5(string_agg(to_jsonb(z)::text, '|' order by z.scholarship_id)) into tx from scholarship.nationality_readings z;
  for x in select * from (values
      ('answer', v_item || '{"answer": "perhaps"}', 'INVALID_INPUT: answer is'),
      ('no list', v_item - 'countries', 'INVALID_INPUT: give the list'),
      ('list with another answer', v_item || '{"answer": "no_limit"}', 'INVALID_INPUT: the answer no_limit takes no list'),
      ('no quote', v_item - 'quote', 'INVALID_INPUT: a country limit needs'),
      ('a country the quote does not print', jsonb_set(v_item, '{countries}', (v_item->'countries') || '["IN"]'), 'REFUSED: QUOTE_DOES_NOT_NAME_COUNTRY IN'),
      ('a country left out by mistake', jsonb_set(v_item, '{countries}', (v_item->'countries') - 'KE'), 'REFUSED: QUOTE_PRINTS_MORE_COUNTRIES KE'),
      ('a quote not on the copy', v_item || jsonb_build_object('quote', (v_item->>'quote') || ' and nobody else at all'), 'REFUSED: QUOTE_NOT_ON_COPY'),
      ('a round that is still to close', jsonb_build_object('scholarship_id', a_later, 'answer', 'round_over', 'rule', 1, 'evidence_id', (select s.evidence_id from scholarship.scholarships s where s.id = a_later),
          'quote', (select btrim(substr(regexp_replace(z.output->>'text', '\s+', ' ', 'g'), 300, 90)) from scholarship.scholarships s join pipeline.reader_job_results z on z.evidence_id = s.evidence_id and z.route = 'page_text_v1' and z.status = 'ok' where s.id = a_later order by z.recorded_at desc limit 1)), 'REFUSED: CLOSING_DATE_AHEAD')) c(what, item, says) loop
    r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(x.item), dg, dg);
    if coalesce(r#>>'{items,0,reason}', '') not like x.says || '%' then raise exception 's2336 (E) %: %', x.what, r; end if;
  end loop;
  r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(jsonb_set(v_item, '{countries}', (v_item->'countries') - 'KE') || '{"left_out": ["KE"], "preview": true}'), dg, dg);
  if r#>>'{items,0,outcome}' is distinct from 'would_decide' then raise exception 's2336 (E) left_out: %', r; end if;
  -- countries the page was read as leaving out
  update scholarship.criteria c set value_json = c.value_json || '{"excluded": ["AU"]}' where c.scholarship_id = a_free and c.status = 'active' and c.criterion_type = 'nationality';
  select s.evidence_id into ev from scholarship.scholarships s where s.id = a_free;
  r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(jsonb_build_object('scholarship_id', a_free, 'answer', 'not_stated', 'rule', 1, 'evidence_id', ev)), dg, dg);
  if coalesce(r#>>'{items,0,reason}', '') not like 'REFUSED: EXCEPTIONS_ON_RECORD AU%' then raise exception 's2336 (E) exceptions: %', r; end if;
  -- a newer copy with other bytes, unread
  insert into pipeline.evidence_artifacts select (jsonb_populate_record(null::pipeline.evidence_artifacts, to_jsonb(e) || jsonb_build_object('id', gen_random_uuid(), 'content_hash', encode(sha256('s2336'::bytea), 'hex'), 'captured_at', now()))).* from pipeline.evidence_artifacts e where e.id = ev;
  r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(jsonb_build_object('scholarship_id', a_free, 'answer', 'not_stated', 'rule', 1, 'evidence_id', ev)), dg, dg);
  if coalesce(r#>>'{items,0,reason}', '') is distinct from 'REFUSED: NEWER_COPY_HELD' then raise exception 's2336 (E) newer copy: %', r; end if;
  -- a person's value
  insert into pipeline.manual_locks (entity, entity_id, field, mode, set_by) select 'scholarship', a_few, 'nationalities', 'value', u.id from auth.users u order by u.id limit 1;
  select s.evidence_id into ev from scholarship.scholarships s where s.id = a_few;
  r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(jsonb_build_object('scholarship_id', a_few, 'answer', 'not_stated', 'rule', 1, 'evidence_id', ev)), dg, dg);
  if coalesce(r#>>'{items,0,reason}', '') not like 'REFUSED: MANUAL_LOCK (the countries%' then raise exception 's2336 (E) a person''s value: %', r; end if;
  if (select md5(string_agg(to_jsonb(z)::text, '|' order by z.scholarship_id)) from scholarship.nationality_readings z) is distinct from tx then raise exception 's2336 (E): a refused item wrote'; end if;
  raise exception 'CF-DBTEST-PASSED s2336: %E 11 refused by name, a country named in left_out goes on, nothing written (% s)', v_out, round(extract(epoch from clock_timestamp() - t0));
end $t$;
