-- Guards: CF-247 s2314 EntryResolve-CountryNotAvailable (COORD-S1 release 503 section 5). Run after its own migration, then rolled back. Courses and countries are picked at run time from the
-- accepted Layer 4 decisions that name a country.
--   (A) every such course and country answers not_available on Website v3 and Zoho v3 with the university's words, their page and no entry row; the frozen v2 answers as before;
--       The note is the whole printed row: a stored quote that stops in the middle is completed from the stored reading of the same bytes, never handed on cut;
--   (B) nothing else changes: without the added step the function is the one before, byte for byte; the same courses for other countries, and other courses, never answer not_available;
--   (C) words for some study levels close only a course of one of them, words without a level close the course;
--       a decision put back through its own route, and a decision that is not accepted, stop counting at once; one accepted again counts again;
--   (D) an override row does not hide the decision; an unknown country is still refused; no one new may call the function.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's answer limit
do $t$
declare v_t0 timestamptz := clock_timestamp(); x record; f text; a jsonb; r jsonb; v2 text; v_n int := 0; v_other int := 0; v_src text; v_i int; v_j int; v_item bigint; v_ev bigint; v_course uuid; v_cc text; v_country uuid; v_code text; v_level text; v_cut int := 0;
begin
  -- (A)
  for x in select s.*, n.iso_alpha2 cc, k.stable_key from pipeline.course_not_international_statements s join pipeline.course_not_international_items i on i.id = s.item_id and i.status = 'accepted'
             join ref.countries n on n.id = s.country_id join catalogue.courses k on k.id = s.course_id where s.scope = 'country' order by s.id loop
    foreach f in array array['website', 'zoho'] loop
      execute format('select public.%s_v3_course($1, $2)', f) into a using x.stable_key, x.cc;
      r := jsonb_path_query_first(a, '$.**.resolution');
      if r->>'outcome' is distinct from 'not_available' or r->>'rule' is distinct from 'country_not_available' or r->>'words' is distinct from x.words or strpos(r->>'note', x.words) = 0 or r->>'note' ~ '^[|]|[|]$'
         or (x.quote ~ '^[|]' and (length(r->>'note') < length(btrim(x.quote, '| ')) or strpos(r->>'note', btrim(x.quote, '| ')) <> 1)) or r->>'source_url' is distinct from x.source_url
         or r->'rows' is distinct from '[]'::jsonb or r->>'country' is distinct from x.cc then raise exception '(A) % % %: %', f, x.stable_key, x.cc, r; end if;
      v_n := v_n + 1;
    end loop;
    v2 := jsonb_path_query_first(public.website_v2_course(x.stable_key, x.cc), '$.**.resolution')->>'outcome';
    if v2 is null or v2 = 'not_available' or v2 is distinct from security.entry_resolve_v1(x.course_id, x.cc)->>'outcome' then raise exception '(A) v2 changed for % %: %', x.stable_key, x.cc, v2; end if;
  end loop;
  if v_n = 0 then raise exception 's2314 setup: no accepted decision names a country'; end if;

  -- (B)
  select prosrc into v_src from pg_proc where oid = 'security.entry_resolve_v3(uuid,text)'::regprocedure;
  v_i := strpos(v_src, '  -- 0 (CF-247 s2314'); v_j := strpos(v_src, '  -- 1 an explicit course override');
  if v_i = 0 or v_j <= v_i or md5(replace(left(v_src, v_i - 1) || substr(v_src, v_j), ' v_closed jsonb;', '')) <> '3b36503f2534becdeeabec01465bc7d3' then raise exception '(B) more than the one step changed'; end if;
  for x in select q.id, n.iso_alpha2 cc from (select distinct s.course_id id from pipeline.course_not_international_statements s where s.scope = 'country' union select id from (select c.id from catalogue.courses c where c.lifecycle_status = 'active' order by md5(c.id::text) limit 60) z) q
             cross join (select iso_alpha2, id from ref.countries where iso_alpha2 in ('IN', 'NP', 'VN', 'CN')) n
            where not exists (select 1 from pipeline.course_not_international_statements s join pipeline.course_not_international_items i on i.id = s.item_id and i.status = 'accepted' where s.course_id = q.id and s.country_id = n.id) loop
    r := security.entry_resolve_v3(x.id, x.cc); v_other := v_other + 1;
    if coalesce(r->>'outcome', '') not in ('minimum_published', 'case_by_case', 'contact_provider') then raise exception '(B) % %: %', x.id, x.cc, r; end if;
  end loop;

  -- (A) the row itself: whole, cut and completed, cut with no stored reading, and words that are no table row
  select s.quote, s.evidence_id, s.content_hash into x from pipeline.course_not_international_statements s join pipeline.course_not_international_items i on i.id = s.item_id and i.status = 'accepted'
   where s.scope = 'country' and s.quote ~ '^[|]' and s.quote !~ '[|]\s*$' order by s.id limit 1;
  if x.quote is not null then
    v_cut := 1;
    if length(security.course_not_international_row_v1(x.evidence_id, x.content_hash, x.quote)) <= length(x.quote) or security.course_not_international_row_v1(x.evidence_id, repeat('0', 64), x.quote) is not null then
      raise exception '(A) a cut row is not completed, or is completed from other bytes'; end if;
  end if;
  if security.course_not_international_row_v1(gen_random_uuid(), repeat('0', 64), '| A | B |') <> '| A | B |' or security.course_not_international_row_v1(gen_random_uuid(), repeat('0', 64), '| A | B') is not null
     or security.course_not_international_row_v1(gen_random_uuid(), repeat('0', 64), 'A sentence cut in the mid') is not null then raise exception '(A) the row of an invented quote'; end if;

  -- (C) one delegated decision is put back through its own route
  select i.id, i.event_id, i.course_id, s.country_id, n.iso_alpha2, k.stable_key into v_item, v_ev, v_course, v_country, v_cc, v_code from pipeline.course_not_international_items i join pipeline.course_not_international_statements s on s.item_id = i.id and s.scope = 'country'
    join ref.countries n on n.id = s.country_id join catalogue.courses k on k.id = i.course_id join pipeline.admin_control_events e on e.id = i.event_id and e.action = 'delegated_decision' where i.status = 'accepted' order by i.id, s.id limit 1;
  if v_item is null then raise exception 's2314 setup: no delegated country decision'; end if;
  -- the statement's levels: another level, this level beside another, none, an empty list
  select upper(l.short_code) into v_level from catalogue.courses k join ref.study_levels l on l.id = k.study_level_id where k.id = v_course;
  for x in select * from (values (array['ZZ'], false), (array['ZZ', v_level], true), (null::text[], true), ('{}'::text[], true)) z(codes, want) loop
    update pipeline.course_not_international_statements set level_codes = x.codes where item_id = v_item;
    if (security.entry_resolve_v3(v_course, v_cc)->>'outcome' = 'not_available') is distinct from x.want then raise exception '(C) levels % on a course of level %: %', x.codes, v_level, security.entry_resolve_v3(v_course, v_cc)->>'outcome'; end if;
  end loop;
  perform security.delegated_not_international_reverse_v1(v_ev, 'rolled-back test s2314', 'rolled-back test s2314');
  if jsonb_path_query_first(public.website_v3_course(v_code, v_cc), '$.**.resolution')->>'outcome' = 'not_available' or security.entry_resolve_v3(v_course, v_cc)->>'outcome' = 'not_available' then raise exception '(C) a decision put back still answers'; end if;
  foreach f in array array['rejected', 'released', 'superseded', 'accepted'] loop
    update pipeline.course_not_international_items set status = f where id = v_item;
    if (security.entry_resolve_v3(v_course, v_cc)->>'outcome' = 'not_available') is distinct from (f = 'accepted') then raise exception '(C) status % answers %', f, security.entry_resolve_v3(v_course, v_cc); end if;
  end loop;

  -- (D)
  insert into catalogue.course_entry_requirements (course_id, kind, audience, country_id, description, quote, evidence_id, as_at, status, min_entry_score, min_entry_score_basis)
    select v_course, 'override', 'international', v_country, 'rolled-back test', 'rolled-back test', s.evidence_id, current_date, 'active', 70, 'rolled-back test' from pipeline.course_not_international_statements s where s.item_id = v_item limit 1;
  if security.entry_resolve_v1(v_course, v_cc)->>'outcome' <> 'minimum_published' or security.entry_resolve_v3(v_course, v_cc)->>'outcome' <> 'not_available' then raise exception '(D) an override row hides the decision'; end if;
  begin perform security.entry_resolve_v3(v_course, 'ZZ'); raise exception '(D) an unknown country was answered'; exception when sqlstate '22023' then null; end;
  if has_function_privilege('anon', 'security.entry_resolve_v3(uuid,text)', 'execute') or has_function_privilege('authenticated', 'security.entry_resolve_v3(uuid,text)', 'execute')
     or has_function_privilege('service_role', 'security.course_not_international_row_v1(uuid,text,text)', 'execute') then raise exception '(D) open to a signed-in or anonymous caller'; end if;
  raise exception 'CF-DBTEST-PASSED s2314: % feed answers say not_available with the words and the whole row (a cut one completed: %); % other course and country pairs unchanged in kind; % s', v_n, v_cut, v_other, round(extract(epoch from clock_timestamp() - v_t0)::numeric, 1);
end $t$;
