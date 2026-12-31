-- Guards: CF-247 s2321 Admit-ReplaceChangedEnglishAndEntry (UPDATE-CYCLE-V743.md section 7, test lines 5, 7 and 8), the entry wording half. Run after its own migration, then rolled back.
-- The courses with a live clause are picked at run time; an older clause is made inside the test from the live one. The three courses of (F) are the ones S1-UniAdmit named with their old rows
-- (30 Dec 2026, 19:24, section 4). The container is not called: their readings are made from their own stored page text ("invented" below).
--   (B) line 7: an unchanged page writes nothing: no row, no receipt;
--   (C) line 5: a preview writes nothing; then the old clause is out and the new one in, one step, two receipts; both feeds show the new one; again: unchanged. The new one taken down and the old
--       one put back by the existing routes: the clause that was taken down is not written again;
--   (D) line 8: a feed that shows something else leaves the old clause live, byte for byte, without a receipt;
--   (E) held by name: the same copy, a lock, a country row;
--   (F) the three: without a reading, asked for once by name and nothing written; read: held, because the page still prints the old sentences outside the clause; with the old rows named: old rows
--       out and the clause in, each with its receipt, and both feeds show it.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_say text[] := '{}'; r jsonb; d jsonb; x record; y record; v_ids uuid[]; v_old uuid[]; v_c uuid; v_row uuid; v_was jsonb; v_ev bigint; v_key text; v_def text; v_copy uuid; v_doc uuid; v_new uuid; v_out bigint;
  v_txt text; v_at int; v_end int; v_p uuid; v_code text := coalesce(security.reader_build_image_code_v1(), security.reader_build_intended_v1()->>'build');
begin
  -- (B)
  v_ids := array(select q.course_id from catalogue.course_entry_requirements q join catalogue.courses c on c.id = q.course_id and c.lifecycle_status = 'active' where q.status = 'active' and q.provenance->>'contract' = 's2226' order by length(q.description) desc, q.course_id limit 4);
  -- only those whose clause is read on today's settings
  v_ids := array(select (z.value->>'course_id')::uuid from jsonb_array_elements(security.admit_now_entry_replace_v1(v_ids, 'rolled-back test s2321')->'rows') z where z.value->>'outcome' <> 'NO_SIGNED_READING');
  if cardinality(v_ids) < 2 then raise exception 's2321 setup: % live clauses', cardinality(v_ids); end if;
  select max(id) into v_ev from pipeline.admin_control_events;
  select jsonb_agg(to_jsonb(q) order by q.id) into v_was from catalogue.course_entry_requirements q where q.course_id = any (v_ids);
  r := security.admit_now_entry_replace_v1(v_ids, 'rolled-back test s2321', false);
  if (r #>> '{counts,UNCHANGED}')::int is distinct from cardinality(v_ids) then raise exception '(B) unchanged pages: %', left(r::text, 1800); end if;
  if (select jsonb_agg(to_jsonb(q) order by q.id) from catalogue.course_entry_requirements q where q.course_id = any (v_ids)) is distinct from v_was or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and (e.detail->>'course_id')::uuid = any (v_ids)) then
    raise exception '(B) an unchanged course was written'; end if;
  v_say := v_say || format('%s live clauses unchanged, nothing written', cardinality(v_ids));

  -- (C) the live clause of one course becomes an older one, read from an older copy of the same page
  v_c := v_ids[1]; select c.stable_key, c.provider_id into v_key, v_p from catalogue.courses c where c.id = v_c;
  select q.id, q.evidence_id into v_row, v_copy from catalogue.course_entry_requirements q where q.course_id = v_c and q.status = 'active' and q.provenance->>'contract' = 's2226';
  insert into pipeline.evidence_artifacts select (jsonb_populate_record(a, jsonb_build_object('id', gen_random_uuid(), 'content_hash', repeat('b', 64), 'captured_at', a.captured_at - interval '30 days', 'evidence_group_key', null, 'capture_version', null))).*
    from pipeline.evidence_artifacts a where a.id = v_copy returning id into v_doc;
  update catalogue.course_entry_requirements q set evidence_id = v_doc, description = 'An older wording of the clause, before the page changed.', quote = 'An older wording of the clause, before the page changed.' where q.id = v_row;
  select jsonb_agg(to_jsonb(q) order by q.id) into v_was from catalogue.course_entry_requirements q where q.course_id = v_c;
  select max(id) into v_ev from pipeline.admin_control_events;
  r := security.admit_now_entry_replace_v1(array[v_c], 'rolled-back test s2321');
  if r->>'preview' <> 'true' or r #>> '{rows,0,outcome}' <> 'WOULD_REPLACE' then raise exception '(C) the preview: %', left(r::text, 1500); end if;

  -- (D)
  v_def := pg_get_functiondef('public.website_v3_course(text)'::regprocedure);
  execute regexp_replace(v_def, 'AS \$function\$.*\$function\$', $z$AS $function$ begin return '{"item":{"entry":{"requirements_note":"something else"}}}'::jsonb; end $function$$z$);
  r := security.admit_now_entry_replace_v1(array[v_c], 'rolled-back test s2321', false);
  if r #>> '{rows,0,outcome}' <> 'CONSUMER_MISMATCH' then raise exception '(D) the failed new clause: %', left(r::text, 1500); end if;
  execute v_def;
  if (select jsonb_agg(to_jsonb(q) order by q.id) from catalogue.course_entry_requirements q where q.course_id = v_c) is distinct from v_was or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.detail->>'course_id' = v_c::text) then
    raise exception '(D) the old wording did not stay as it was'; end if;

  -- (E)
  for x in select * from (values ('SAME_COPY_READ_DIFFERENTLY'), ('MANUAL_LOCK'), ('COUNTRY_ROWS_LIVE')) k(want) loop
    begin
      case x.want
        when 'SAME_COPY_READ_DIFFERENTLY' then update catalogue.course_entry_requirements q set evidence_id = v_copy where q.id = v_row;
        when 'MANUAL_LOCK' then insert into pipeline.manual_locks (entity, entity_id, field, mode) values ('course', v_c, 'entry_requirements', 'value');
        else insert into catalogue.course_entry_requirements (course_id, kind, audience, country_id, description, quote, source_url, evidence_id, as_at, status, provenance)
          select q.course_id, 'minimum_grade', q.audience, (select id from ref.countries order by id limit 1), q.description, q.quote, q.source_url, q.evidence_id, q.as_at, 'active', '{"route": "test"}'::jsonb from catalogue.course_entry_requirements q where q.id = v_row; end case;
      r := security.admit_now_entry_replace_v1(array[v_c], 'rolled-back test s2321', false);
      if r #>> '{rows,0,outcome}' <> x.want then raise exception '(E) %: %', x.want, left(r::text, 1500); end if;
      raise exception 's2321 undo this step' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; end;
  end loop;

  -- (C) for good
  r := security.admit_now_entry_replace_v1(array[v_c], 'rolled-back test s2321', false);
  v_new := (r #>> '{rows,0,row_id}')::uuid; v_out := (r #>> '{rows,0,receipts,old_out,0}')::bigint;
  if r #>> '{rows,0,outcome}' <> 'REPLACED' or jsonb_array_length(r #> '{rows,0,receipts,old_out}') <> 1 then raise exception '(C) the changed clause: %', left(r::text, 1500); end if;
  if (select q.status from catalogue.course_entry_requirements q where q.id = v_row) <> 'inactive' or (select array_agg(q.id) from catalogue.course_entry_requirements q where q.course_id = v_c and q.status = 'active' and q.provenance->>'contract' is distinct from 's2255') is distinct from array[v_new] then
    raise exception '(C) old out, new in'; end if;
  if not exists (select 1 from pipeline.admin_control_events e where e.id = v_out and e.action = 'course_entry_row_withdraw' and e.detail->'before' = v_was->0)
     or not exists (select 1 from pipeline.admin_control_events e where e.id = (r #>> '{rows,0,receipts,new_in}')::bigint and e.action = 'course_entry_clause_submit' and e.target = v_new::text)
     or (select count(*) from pipeline.admin_control_events e where e.id > v_ev and e.area = 'entry' and e.detail->>'course_id' = v_c::text) <> 2 then raise exception '(C) the two receipts: %', r #> '{rows,0,receipts}'; end if;
  foreach d in array array[public.website_v3_course(v_key), public.zoho_v3_course(v_key)] loop
    if regexp_replace(btrim(d #>> '{item,entry,requirements_note}'), '[[:space:]]+', ' ', 'g') is distinct from r #>> '{rows,0,clause}' then raise exception '(C) a feed: %', left((d #> '{item,entry}')::text, 800); end if;
  end loop;
  if security.admit_now_entry_replace_v1(array[v_c], 'rolled-back test s2321', false) #>> '{rows,0,outcome}' <> 'UNCHANGED' then raise exception '(C) a second run'; end if;
  perform security.course_entry_row_withdraw_v1(array[v_new], 'rolled-back test s2321', 'a person', v_copy);
  d := security.course_entry_row_restore_v1(array[v_out], 'rolled-back test s2321', 'a person');
  if d->>'restored' <> '1' then raise exception '(C) the old clause back: %', d; end if;
  r := security.admit_now_entry_replace_v1(array[v_c], 'rolled-back test s2321', false);
  if r #>> '{rows,0,outcome}' <> 'CLAUSE_WITHDRAWN_BEFORE' then raise exception '(C) after it was taken down: %', left(r::text, 1500); end if;
  v_say := v_say || 'one older clause replaced, two receipts, both feeds, put back'::text;

  -- (F)
  v_ids := array(select c.id from catalogue.courses c where c.course_code in ('116404E', '116406C', '116407B') and c.lifecycle_status = 'active' order by c.id);
  v_old := array(select q.id from catalogue.course_entry_requirements q where q.course_id = any (v_ids) and q.status = 'active' order by q.id); v_p := (select provider_id from catalogue.courses where id = v_ids[1]);
  delete from pipeline.untether_op_answers o where o.operation = 'entry_clause' and (o.answer #>> '{result,course}')::uuid = any (v_ids);  -- test only: rolled back; the test does not depend on what was read since
  select max(id) into v_ev from pipeline.admin_control_events;
  select jsonb_agg(to_jsonb(q) order by q.id) into v_was from catalogue.course_entry_requirements q where q.course_id = any (v_ids);
  r := security.admit_now_entry_replace_v1(v_ids, 'rolled-back test s2321', false);
  if (r #>> '{counts,READING_ASKED}')::int is distinct from 3 or jsonb_array_length(r->'asked') <> 1 then raise exception '(F) not read yet: %', left(r::text, 1500); end if;
  select convert_from(q.body, 'utf8')::jsonb into d from net.http_request_queue q where q.id = (r #>> '{asked,0,request}')::bigint;
  if (select array_agg(z::uuid order by z) from jsonb_array_elements_text(d->'subjects') z) is distinct from v_ids or d->>'operation' <> 'entry_clause' then raise exception '(F) the request: %', d; end if;
  for y in select q.value v from jsonb_array_elements(public.svc_untether_op_requests_v2('entry_clause', v_p, 100, v_ids)->'requests') q loop
    v_txt := y.v->>'text'; v_at := position(chr(10) || 'Academic entry requirements' || chr(10) in v_txt); v_end := 0;
    if v_at > 0 then v_at := v_at + length('Academic entry requirements') + 1; v_end := v_at + position(chr(10) || 'English' in substr(v_txt, v_at + 1)) - 1; end if;
    d := public.svc_untether_op_answer_store_v1('entry_clause', (y.v->>'evidence_id')::uuid, y.v->'ref', jsonb_build_object('ok', true, 'op', 'entry_clause', 'build', v_code, 'signature', repeat('a', 64), 'unbacked_values', '[]'::jsonb,
           'evidence_sha256', y.v #>> '{ref,copy}', 'request', jsonb_build_object('evidence_id', y.v->>'evidence_id'))
           || case when v_end <= v_at then jsonb_build_object('result', jsonb_build_object('hold', 'NO_START_HEADING', 'course', y.v #> '{input,course}'), 'spans', '[]'::jsonb)
                   else jsonb_build_object('result', jsonb_build_object('hold', null, 'span', 's1', 'course', y.v #> '{input,course}', 'lines', 1), 'spans', jsonb_build_array(jsonb_build_object('id', 's1', 'start', v_at, 'end', v_end, 'text', substr(v_txt, v_at + 1, v_end - v_at)))) end, 's2321 test');
    if d->>'stored' <> 'true' then raise exception 's2321 setup: the invented reading: %', d; end if;
  end loop;
  r := security.admit_now_entry_replace_v1(v_ids, 'rolled-back test s2321', false);
  if (r #>> '{counts,STILL_PRINTED_OUTSIDE_CLAUSE}')::int is distinct from 3 then raise exception '(F) unnamed: %', (select jsonb_agg(jsonb_build_array(z.value->'outcome', z.value->'detail', left(z.value->>'clause', 40), (select jsonb_agg(jsonb_build_array(left(l.value->>'live', 20), l.value->'state', l.value->'guard')) from jsonb_array_elements(z.value->'live') l))) from jsonb_array_elements(r->'rows') z); end if;
  if (select jsonb_agg(to_jsonb(q) order by q.id) from catalogue.course_entry_requirements q where q.course_id = any (v_ids)) is distinct from v_was or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and (e.detail->>'course_id')::uuid = any (v_ids)) then raise exception '(F) written before the rows were named'; end if;
  r := security.admit_now_entry_replace_v1(v_ids, 'rolled-back test s2321', false, v_old);
  if (r->>'replaced')::int <> 3 then raise exception '(F) with the old rows named: %', (select jsonb_agg(jsonb_build_array(z.value->'outcome', z.value->'detail', left(z.value->>'clause', 40), (select jsonb_agg(jsonb_build_array(left(l.value->>'live', 20), l.value->'state', l.value->'guard')) from jsonb_array_elements(z.value->'live') l))) from jsonb_array_elements(r->'rows') z); end if;
  if exists (select 1 from catalogue.course_entry_requirements q where q.id = any (v_old) and q.status = 'active') or (select count(*) from pipeline.admin_control_events e where e.id > v_ev and e.action = 'course_entry_row_withdraw' and e.target::uuid = any (v_old)) <> cardinality(v_old) then raise exception '(F) the old rows'; end if;
  for x in select c.stable_key, z.value v from jsonb_array_elements(r->'rows') z join catalogue.courses c on c.id = (z.value->>'course_id')::uuid loop
    foreach d in array array[public.website_v3_course(x.stable_key), public.zoho_v3_course(x.stable_key)] loop
      if regexp_replace(btrim(d #>> '{item,entry,requirements_note}'), '[[:space:]]+', ' ', 'g') is distinct from x.v->>'clause' then raise exception '(F) a feed of %: %', x.stable_key, left((d #> '{item,entry}')::text, 800); end if;
    end loop;
  end loop;
  v_say := v_say || format('three named courses: asked, held, then %s old rows out and 3 clauses in: "%s"', cardinality(v_old), r #>> '{rows,0,clause}');
  raise exception 'CF-DBTEST-PASSED s2321 entry: %; % s', array_to_string(v_say, '; '), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
