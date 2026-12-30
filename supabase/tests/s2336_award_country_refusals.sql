-- Guards: CF-247 s2336 Awards-CountryListByDecision, what is refused (COORD-S1 release 559 section 2). Rolled back. The awards are rows held today, named by the first part of their id; quotes are read from their stored copies.
--   Eleven items refused by name, nothing written: a wrong answer, no list, a list with another answer, no quote, a country the quote does not print, a country the quote prints and the list does not hold, a quote that is not on
--   the copy, a round with its closing date ahead, countries the page was read as leaving out, a newer unread copy, a person's value. A country named in left_out goes on.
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

  v_item := (v_old.detail->'item') || '{"answer": "list"}';
  -- the newest copy of the later award's page
  select e.id, btrim(substr(regexp_replace(z.output->>'text', '\s+', ' ', 'g'), 300, 90)) into ev, q from scholarship.scholarships s join pipeline.evidence_artifacts e on lower(e.source_url) = lower(s.source_url) and e.storage_path is not null
    join pipeline.reader_job_results z on z.evidence_id = e.id and z.route = 'page_text_v1' and z.status = 'ok' and z.evidence_sha256 = e.content_hash where s.id = a_later order by e.captured_at desc, z.recorded_at desc limit 1;
  select md5(string_agg(to_jsonb(z)::text, '|' order by z.scholarship_id)) into tx from scholarship.nationality_readings z;
  for x in select * from (values
      ('answer', v_item || '{"answer": "perhaps"}', 'INVALID_INPUT: answer is'),
      ('no list', v_item - 'countries', 'INVALID_INPUT: give the list'),
      ('list with another answer', v_item || '{"answer": "no_limit"}', 'INVALID_INPUT: the answer no_limit takes no list'),
      ('no quote', v_item - 'quote', 'INVALID_INPUT: a country limit needs'),
      ('a country the quote does not print', jsonb_set(v_item, '{countries}', (v_item->'countries') || '["IN"]'), 'REFUSED: QUOTE_DOES_NOT_NAME_COUNTRY IN'),
      ('a country left out by mistake', jsonb_set(v_item, '{countries}', (v_item->'countries') - 'KE'), 'REFUSED: QUOTE_PRINTS_MORE_COUNTRIES KE'),
      ('a quote not on the copy', v_item || jsonb_build_object('quote', (v_item->>'quote') || ' and nobody else at all'), 'REFUSED: QUOTE_NOT_ON_COPY'),
      ('a round that is still to close', jsonb_build_object('scholarship_id', a_later, 'answer', 'round_over', 'rule', 1, 'evidence_id', ev, 'quote', q), 'REFUSED: CLOSING_DATE_AHEAD')) c(what, item, says) loop
    r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(x.item), dg, dg);
    if coalesce(r#>>'{items,0,reason}', '') not like x.says || '%' then raise exception 's2336 refusals %: %', x.what, r; end if;
  end loop;
  r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(jsonb_set(v_item, '{countries}', (v_item->'countries') - 'KE') || '{"left_out": ["KE"], "preview": true}'), dg, dg);
  if r#>>'{items,0,outcome}' is distinct from 'would_decide' then raise exception 's2336 refusals left_out: %', r; end if;
  -- countries the page was read as leaving out
  update scholarship.criteria c set value_json = c.value_json || '{"excluded": ["AU"]}' where c.scholarship_id = a_free and c.status = 'active' and c.criterion_type = 'nationality';
  select s.evidence_id into ev from scholarship.scholarships s where s.id = a_free;
  r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(jsonb_build_object('scholarship_id', a_free, 'answer', 'not_stated', 'rule', 1, 'evidence_id', ev)), dg, dg);
  if coalesce(r#>>'{items,0,reason}', '') not like 'REFUSED: EXCEPTIONS_ON_RECORD AU%' then raise exception 's2336 refusals exceptions: %', r; end if;
  -- a newer copy with other bytes, unread
  insert into pipeline.evidence_artifacts select (jsonb_populate_record(null::pipeline.evidence_artifacts, to_jsonb(e) || jsonb_build_object('id', gen_random_uuid(), 'evidence_group_key', 's2336 test', 'content_hash', encode(sha256('s2336'::bytea), 'hex'), 'captured_at', now()))).* from pipeline.evidence_artifacts e where e.id = ev;
  r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(jsonb_build_object('scholarship_id', a_free, 'answer', 'not_stated', 'rule', 1, 'evidence_id', ev)), dg, dg);
  if coalesce(r#>>'{items,0,reason}', '') is distinct from 'REFUSED: NEWER_COPY_HELD' then raise exception 's2336 refusals newer copy: %', r; end if;
  -- a person's value
  insert into pipeline.manual_locks (entity, entity_id, field, mode, set_by) select 'scholarship', a_few, 'nationalities', 'value', u.id from auth.users u order by u.id limit 1;
  select s.evidence_id into ev from scholarship.scholarships s where s.id = a_few;
  r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(jsonb_build_object('scholarship_id', a_few, 'answer', 'not_stated', 'rule', 1, 'evidence_id', ev)), dg, dg);
  if coalesce(r#>>'{items,0,reason}', '') not like 'REFUSED: MANUAL_LOCK (the countries%' then raise exception 's2336 refusals a person''s value: %', r; end if;
  if (select md5(string_agg(to_jsonb(z)::text, '|' order by z.scholarship_id)) from scholarship.nationality_readings z) is distinct from tx then raise exception 's2336 refusals: a refused item wrote'; end if;
  raise exception 'CF-DBTEST-PASSED s2336 refusals: 11 refused by name, a country named in left_out goes on, nothing written (% s)', round(extract(epoch from clock_timestamp() - t0));
end $t$;
