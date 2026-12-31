-- Guards: CF-247 s2337 EntryClause-OfferingFromPage (COORD-S1 release 554 section 4). Rolled back. The courses are read from what is held today; two are named by their register code, as the release names them.
--   (A) no rule: the writer holds the courses of the page family as INTERNATIONAL_OFFERING_NOT_PROVEN, as today;
--   (B) the university's own words set as its rule: the same courses are taken; two are written through Admit now, both feeds show the text, the row names the words;
--   (C) 059611G, whose page answers "No", stays held; so does a course whose page also prints not_offered words; a pattern that is not valid opens nothing;
--   (D) 113073K, held as online only by a help sentence, is taken; a course that our own record holds as online stays held, and so does one whose signed delivery row says online.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  t0 timestamptz := clock_timestamp(); v_no uuid; v_pid uuid; v_uts uuid; z record; r jsonb; v jsonb; v_held uuid[] := '{}'; v_ev uuid[] := '{}'; n integer := 0; v_words text; v_job uuid; v_rule jsonb; v_out text;
  c_rule constant jsonb := '["available to international students[[:space:]]+yes\\y"]';
begin
  select i.course_id into v_no from catalogue.course_identifiers i join catalogue.courses c on c.id = i.course_id and c.lifecycle_status = 'active' where i.identifier = '059611G' limit 1;
  select i.course_id into v_uts from catalogue.course_identifiers i join catalogue.courses c on c.id = i.course_id and c.lifecycle_status = 'active' where i.identifier = '113073K' limit 1;
  select c.provider_id into v_pid from catalogue.courses c where c.id = v_no;
  if v_no is null or v_uts is null then raise exception 's2337 fixture: a named course is not held'; end if;
  if security.reader_rule_v1(v_pid, 'aer', 'international_offer_patterns', null) is not null then raise exception 's2337 fixture: the rule is set already'; end if;

  -- (A)
  for z in select x.* from security.admit_now_entry_clause_proofs_v1((select array_agg(k.course_id) from (select g.course_id from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id and c.lifecycle_status = 'active'
              where c.provider_id = v_pid and g.status = 'bound' and not exists (select 1 from catalogue.course_entry_requirements q where q.course_id = c.id and q.status = 'active')
                and exists (select 1 from pipeline.reader_job_results t where t.evidence_id = g.evidence_id and t.route = 'page_text_v1' and t.status = 'ok' and t.output->>'text' ~* (c_rule->>0)) order by g.course_id limit 12) k)) x where x.reason = 'ROW_VERIFIED' loop
    v := security.course_entry_clause_submit_v1(z.course_id, z.evidence_id, z.start_at, z.clause_length, z.clause, 's2337 rolled-back test', true);
    if v->>'why' = 'INTERNATIONAL_OFFERING_NOT_PROVEN' then v_held := v_held || z.course_id; v_ev := v_ev || z.evidence_id; end if;
  end loop;
  if cardinality(v_held) < 3 then raise exception 's2337 (A): only % courses are held for the offering', cardinality(v_held); end if;

  -- (B)
  perform security.reader_rule_set_v1('provider', v_pid, 'aer', 'international_offer_patterns', c_rule, 's2337 rolled-back test');
  for z in select x.* from security.admit_now_entry_clause_proofs_v1(v_held) x loop
    v := security.course_entry_clause_submit_v1(z.course_id, z.evidence_id, z.start_at, z.clause_length, z.clause, 's2337 rolled-back test', true);
    if v->>'outcome' is distinct from 'write' or lower(v->>'offer_words') is distinct from 'available to international students yes' then raise exception 's2337 (B) %: %', z.course_id, v; end if;
    n := n + 1;
  end loop;
  r := security.admit_now_entry_clause_v1(v_held[1:2], 's2337 rolled-back test');
  if (r->>'admitted')::int <> 2 or exists (select 1 from jsonb_array_elements(r->'rows') x where x->>'consumer_v2' <> 'matched' or x->>'consumer_v3' <> 'matched') then raise exception 's2337 (B) written: %', r; end if;
  if (select count(*) from catalogue.course_entry_requirements q where q.course_id = any (v_held[1:2]) and q.status = 'active' and q.provenance->>'offer_words' is not null and q.audience = 'international') <> 2 then raise exception 's2337 (B): the rows do not name the words'; end if;

  -- (C)
  if (select security.page_offer_words_v1(v_pid, g.evidence_id) from pipeline.coverage_course_pages g where g.course_id = v_no and g.status = 'bound' limit 1) is not null then raise exception 's2337 (C): a page that answers no is taken as offered'; end if;
  select x.* into z from security.admit_now_entry_clause_proofs_v1(array[v_no]) x;
  if z.reason = 'ROW_VERIFIED' and security.course_entry_clause_submit_v1(v_no, z.evidence_id, z.start_at, z.clause_length, z.clause, 's2337 rolled-back test', true)->>'outcome' = 'write' then raise exception 's2337 (C): 059611G is taken'; end if;
  v_out := z.reason;
  v_rule := security.reader_rule_v1(v_pid, 'all', 'audience_patterns', '[]'::jsonb);
  perform security.reader_rule_set_v1('provider', v_pid, 'all', 'audience_patterns', v_rule || '["not_offered=for information on inter"]'::jsonb, 's2337 rolled-back test');
  if security.page_offer_words_v1(v_pid, v_ev[3]) is not null then raise exception 's2337 (C): not_offered words do not close the page'; end if;
  perform security.reader_rule_set_v1('provider', v_pid, 'all', 'audience_patterns', v_rule, 's2337 rolled-back test');
  if security.page_offer_words_v1(v_pid, v_ev[3]) is null then raise exception 's2337 (C): the words do not come back'; end if;
  update pipeline.reader_rules x set value = '["available to (international"]' where x.provider_id = v_pid and x.field = 'aer' and x.rule_key = 'international_offer_patterns' and x.state = 'active';
  if security.page_offer_words_v1(v_pid, v_ev[3]) is not null then raise exception 's2337 (C): a pattern that is not valid opens a page'; end if;

  -- (D)
  select x.* into z from security.admit_now_entry_clause_proofs_v1(array[v_uts]) x;
  if z.reason is distinct from 'ROW_VERIFIED' then raise exception 's2337 fixture: 113073K is %', z.reason; end if;
  v := security.course_entry_clause_submit_v1(v_uts, z.evidence_id, z.start_at, z.clause_length, z.clause, 's2337 rolled-back test', true);
  if v->>'outcome' is distinct from 'write' or (v->>'online_only')::boolean then raise exception 's2337 (D) 113073K: %', v; end if;
  -- a signed delivery row that says online, on the same copy
  update pipeline.reader_job_results t set output = jsonb_set(t.output, '{d74_proof}', coalesce(t.output->'d74_proof', '{}'::jsonb) || jsonb_build_object('rows', coalesce(t.output#>'{d74_proof,rows}', '[]'::jsonb)
         || '[{"field": "delivery", "value": "online", "quote": "x", "checks": {"quote_on_page": true}}]'::jsonb))
   where t.evidence_id = z.evidence_id and t.route = 'fields_v1' and t.status = 'ok';
  get diagnostics n = row_count;
  v := security.course_entry_clause_submit_v1(v_uts, z.evidence_id, z.start_at, z.clause_length, z.clause, 's2337 rolled-back test', true);
  if n = 0 or v->>'why' is distinct from 'OFFERING_ONLINE_ONLY' then raise exception 's2337 (D) signed row (% readings): %', n, v; end if;
  if not security.course_online_only_v1((select c.id from catalogue.courses c where c.delivery_mode = 'online' and c.lifecycle_status = 'active' order by c.id limit 1), '{}') or security.course_online_only_v1(v_uts, '{}') then raise exception 's2337 (D): our own record'; end if;
  raise exception 'CF-DBTEST-PASSED s2337: % courses held before, all taken by the page''s own words, 2 written and shown by both feeds; the page that answers no: %; not_offered words and a wrong pattern open nothing; online only by a signed row or our record (% s)',
    cardinality(v_held), v_out, round(extract(epoch from clock_timestamp() - t0));
end $t$;
