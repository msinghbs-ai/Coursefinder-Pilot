-- CF-247 s2373 English-PolicyColumnByHeading (named by COORD-S1 release 662 section 7; author lane S2-Build-2). Database, and one reader container operation (english_policy_table). Generic engine: no university, course, test,
-- score or phrase is written here.
--   Some policy pages print their tests as the columns of one table: the heading names a test, the rows name courses, and a row names no test. A quote of the row is refused (QUOTE_NAMES_NO_TEST), and a quote from the heading
--   down names every test (QUOTE_NAMES_ANOTHER_TEST). The page text joins the cells of a row, so a column cannot be proved on it.
--   Now the quote that the switched-on English block gives for a test may also be {"heading": "<whole text of the column's heading cell>", "row": "<whole text of the cell that names the courses>"}. Such a reading is asked of
--   the container with the stored page's own file (as official_link_identity is, s2253): it reads the real cells, and holds by name every doubt. All other checks stay: the block's score must equal the one read, the
--   year and the audience stand in the copy's words, the passage stands on the signed page text, the newest copy says the same.
--   Every other quote is asked, answered and proved exactly as before (the digests of its readings do not change).
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting, rule value or schedule. No value is written by this file. Nothing calls it by itself. Spend: none.
-- Replaces: security.english_policy_readings_v1, untether_english_policy_ref_v1, untether_english_policy_answer_v1, untether_english_policy_requests_v1 and the lists untether_op_version_v1, _field_v1, _cases_v1, _shape_v1,
--   _reads_rows_v1 and _copy_file_v1, each by exact replacements found once in its live definition (md5 checked before)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2373-english-policy-column-contract.spec.mjs; rolled-back database test supabase/tests/s2373_english_policy_column.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

create function security.untether_english_policy_table_requests_v1(p_provider uuid)
 returns table(evidence_id uuid, intake_id uuid, printed text, keys jsonb, input jsonb, ref jsonb, today jsonb)
 language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2373: the column readings the switched-on block of one university still rests on, each once. No text: the stored page's own file is read (untether_op_copy_file_v1), and its bytes are what the reading is proved on
  with r as materialized (select * from security.english_policy_readings_v1(array(select c.id from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active')))
  select distinct on (x.ref ->> 'copy', x.ref ->> 'registration', x.ref ->> 'rules') x.evidence_id, p_provider, null::text, x.keys, x.input, x.ref, null::jsonb
    from r x where x.why is null and x.ref ->> 'kind' = 'english_policy_table' order by x.ref ->> 'copy', x.ref ->> 'registration', x.ref ->> 'rules', x.evidence_id, x.course_id
$function$;
comment on function security.untether_english_policy_table_requests_v1(uuid) is 'CF-247 s2373: the due readings of operation english_policy_table for one university: a score in a table column whose heading names the test. Read only.';
revoke all on function security.untether_english_policy_table_requests_v1(uuid) from public, anon, authenticated, service_role;

do $edit$
declare f record; r record; d text;
begin
  for f in select * from (values
      ('security.english_policy_readings_v1(uuid[])', 'f4c5677f83cff2d2923ebacecaaf400f'),
      ('security.untether_english_policy_answer_v1(jsonb)', '407617ce784c9f52513f67ed66c5a6e8'),
      ('security.untether_english_policy_ref_v1(jsonb,text,jsonb)', 'e0120bab6be1ff67ecf15e7855d8b8fe'),
      ('security.untether_english_policy_requests_v1(uuid)', '4f4880255284a5f33ab8a0edaf5581e2'),
      ('security.untether_op_cases_v1(text,uuid)', '79337368c03ae3317d7059c70369a719'),
      ('security.untether_op_copy_file_v1(text,uuid)', '2dca64c8dc3dfa6aea22b4e95786c8e4'),
      ('security.untether_op_field_v1(text)', 'fc63c8934cbbbf5213f5c76c7add55be'),
      ('security.untether_op_reads_rows_v1(text,jsonb)', '403998563da9cd40ccd589585a5976f7'),
      ('security.untether_op_shape_v1(text,jsonb)', 'bf6b8294c0d9a5238e634c61e268c5b4'),
      ('security.untether_op_version_v1(text)', '871de976358679ed1d470842f6f0f73f')) z(sig, live_md5) loop
    if md5(pg_get_functiondef(f.sig::regprocedure)) is distinct from f.live_md5 then raise exception 's2373 pre-flight: % is not the live definition this change reads', f.sig; end if;
  end loop;
  for r in select * from (values
      -- a column quote: two texts, on a stored page that is HTML
      (1, 'security.english_policy_readings_v1(uuid[])', $a$                  when jsonb_typeof(v_q) is distinct from 'array' or v_q = '[]'::jsonb then 'QUOTE_NOT_GIVEN' end;$a$,
       $b$                  when (jsonb_typeof(v_q) is distinct from 'array' or v_q = '[]'::jsonb) and not coalesce(jsonb_typeof(v_q) = 'object' and jsonb_typeof(v_q->'heading') = 'string' and jsonb_typeof(v_q->'row') = 'string' and btrim(v_q->>'heading') <> '' and btrim(v_q->>'row') <> '', false) then 'QUOTE_NOT_GIVEN' end;  -- CF-247 s2373: or a table column$b$),
      (2, 'security.english_policy_readings_v1(uuid[])', $a$      for e in select x.ord, x.value en, a.id, a.source_url, a.content_hash, a.captured_at,$a$, $b$      for e in select x.ord, x.value en, a.id, a.source_url, a.content_hash, a.captured_at, a.mime_type,$b$),
      (3, 'security.english_policy_readings_v1(uuid[])', $a$                           when not x.value ? 'audience_quote'$a$, $b$                           when jsonb_typeof(v_q) = 'object' and split_part(lower(coalesce(a.mime_type, '')), ';', 1) <> 'text/html' then 'POLICY_COPY_NOT_A_WEB_PAGE'
                           when not x.value ? 'audience_quote'$b$),
      (4, 'security.english_policy_readings_v1(uuid[])', $a$          input := jsonb_build_object('ask', 'score', 'test', t.code, 'tests', v_tests, 'quote', v_q, 'year', v_year,$a$,
       $b$          input := jsonb_build_object('ask', 'score', 'test', t.code, 'tests', v_tests, case when jsonb_typeof(v_q) = 'object' then 'table' else 'quote' end, case when jsonb_typeof(v_q) = 'object' then jsonb_build_object('heading', v_q->'heading', 'row', v_q->'row') else v_q end, 'year', v_year,$b$),
      -- a column is proved on the page's own bytes; its page text must have been read all the same
      (5, 'security.english_policy_readings_v1(uuid[])', $a$ref := security.untether_english_policy_ref_v1(v_keys, v_txt #>> array[e.id::text, 'd'], input);$a$,
       $b$ref := security.untether_english_policy_ref_v1(v_keys, case when input ? 'table' and v_txt #>> array[e.id::text, 'd'] is not null then e.content_hash else v_txt #>> array[e.id::text, 'd'] end, input);$b$),
      (6, 'security.english_policy_readings_v1(uuid[])', $a$ref := security.untether_english_policy_ref_v1(v_keys, v_txt #>> array[n.id::text, 'd'], input);$a$,
       $b$ref := security.untether_english_policy_ref_v1(v_keys, case when input ? 'table' and v_txt #>> array[n.id::text, 'd'] is not null then n.content_hash else v_txt #>> array[n.id::text, 'd'] end, input);$b$),
      (7, 'security.untether_english_policy_ref_v1(jsonb,text,jsonb)', $a$jsonb_build_object('kind', 'english_policy', $a$, $b$jsonb_build_object('kind', case when p_input ? 'table' then 'english_policy_table' else 'english_policy' end, $b$),
      (8, 'security.untether_english_policy_answer_v1(jsonb)', $a$where a.operation = 'english_policy' and$a$, $b$where a.operation = case when p_ref ->> 'kind' = 'english_policy_table' then 'english_policy_table' else 'english_policy' end and$b$),
      (9, 'security.untether_english_policy_requests_v1(uuid)', $a$from r x where x.ref is not null and x.why is null$a$, $b$from r x where x.ref is not null and x.why is null and x.ref ->> 'kind' = 'english_policy'$b$),
      (10, 'security.untether_op_version_v1(text)', $a$select case p_operation when $a$, $b$select case p_operation when 'english_policy_table' then 1 when $b$),
      (11, 'security.untether_op_field_v1(text)', $a$select case p_operation when $a$, $b$select case p_operation when 'english_policy_table' then 'english' when $b$),
      (12, 'security.untether_op_cases_v1(text,uuid)', $a$    when 'english_policy' then$a$, $b$    when 'english_policy_table' then return query select * from security.untether_english_policy_table_requests_v1(p_provider);
    when 'english_policy' then$b$),
      (13, 'security.untether_op_shape_v1(text,jsonb)', $a$when 'english_policy' then$a$, $b$when 'english_policy_table' then security.untether_english_policy_shape_v1(p_answer)
                          when 'english_policy' then$b$),
      (14, 'security.untether_op_reads_rows_v1(text,jsonb)', $a$when 'english_policy' then$a$, $b$when 'english_policy_table' then p_reading ? 'overall'
                                   when 'english_policy' then$b$),
      (15, 'security.untether_op_copy_file_v1(text,uuid)', $a$where p_operation = 'official_link_identity' and$a$, $b$where p_operation in ('official_link_identity', 'english_policy_table') and$b$)) z(n, sig, a, b) order by n loop
    d := pg_get_functiondef(r.sig::regprocedure);
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2373: place % in % is not found exactly once', r.n, r.sig; end if;
    execute replace(d, r.a, r.b);
    if position(r.b in pg_get_functiondef(r.sig::regprocedure)) = 0 then raise exception 's2373 read-back: place % in % is missing', r.n, r.sig; end if;
  end loop;
end $edit$;
