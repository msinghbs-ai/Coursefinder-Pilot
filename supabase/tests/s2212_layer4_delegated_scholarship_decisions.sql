-- Guards: CF-247 s2212 Layer4-DelegatedDecision, scholarships part (COORD-S1 release 289 §1 and §3; release 263 §1). Rolled back.
-- The cases are release 289 §3's scholarships, read live. Quotes for the route's mechanics are taken from each scholarship's own stored copy inside this
-- transaction (the first words of its page_text_v1 reading); the rate case uses the verbatim nursing sentence of copy 7b233667. Nothing is kept.
--   (A) course_tier, 891d08f5: the Bachelor of Nursing gets the stored 20% tier with the copy's nursing sentence; its saving is 20% of its fee; one
--       receipt; reversed, the assignment is gone and, with three stored rates and none assigned, no saving is worked out (award_not_structured, named);
--   (B) course_tier refused: a course the sentence does not name (QUOTE_DOES_NOT_NAME_THE_COURSE); the 30% tier with the 20% sentence
--       (QUOTE_DOES_NOT_PRINT_THE_RATE); a sentence not on the copy (QUOTE_NOT_ON_COPY);
--   (C) scope none, 22ccd6a7: decided as "COORD-S1 (delegated)", decided_by null; the sweep mappings go, the page-named ones stay; reversed, every
--       mapping is back and no decision row is left;
--   (D) scope filter, 836e047f (one page-named course): decided; reversed, the mappings are back;
--   (E) country_limit, 44cef6c2: countries set with the quote on its own copy that prints them (its country list: Singapore, Thailand, Vietnam),
--       held by a lock with no person; reversed, the countries and the lock are as before; a second reverse is refused (ALREADY_REVERSED);
--       release 293 §2 (a): the same quote with India added is refused, naming IN (QUOTE_DOES_NOT_NAME_COUNTRY); the old test's first 60 characters of
--       the page are refused too;
--   (H) release 293 §2 (b) and (c), on 891d08f5 with sentences added to its copy's reading inside this transaction: a quote printing the longer title
--       of another active course of the university ("Bachelor of Midwifery/Bachelor of Nursing", read live) does not pass for "Bachelor of Nursing"
--       (QUOTE_NAMES_A_LONGER_TITLE), unless it prints the course's own CRICOS code; a quote printing two of the award's stored rates is refused (QUOTE_PRINTS_SEVERAL_RATES);
--   (F) 17d4b481: a country limit without a quote is refused; scope none is decided;
--   (G) a person's lock refuses the item; a call naming two universities is refused; more items than layer4.delegated_decision_max are refused;
--       the switch at 0 refuses the route.
-- Ends with CF-DBTEST-PASSED and the outcomes. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects created by this file.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare
  dg constant text := 'Platform Admin 26 Dec 2026 22:44 (V743-DECISION-AUTHORITY.md); s2212 test';
  s_rate uuid; s_none uuid; s_filter uuid; s_country uuid; s_osh uuid; s_offshore uuid;
  t20 uuid; t30 uuid; c_nurs uuid; c_pre uuid; m_nurs uuid; ev_rate uuid; fee numeric;
  q_rate constant text := 'All new international students in the Bachelor of Nursing will receive a standard 20% scholarship for their first year';
  r jsonb; rc bigint; n0 int; n1 int; nat0 text[]; q text; ev uuid; v_out text := ''; q60 text; c_code text; pt tid; c_long text;
begin
  select id into s_rate from scholarship.scholarships where id::text like '891d08f5%';
  select id into s_none from scholarship.scholarships where id::text like '22ccd6a7%';
  select id into s_filter from scholarship.scholarships where id::text like '836e047f%';
  select id into s_country from scholarship.scholarships where id::text like '44cef6c2%';
  select id into s_osh from scholarship.scholarships where id::text like '17d4b481%';
  select id into s_offshore from scholarship.scholarships where id::text like '8d4b6b58%';
  if s_rate is null or s_none is null or s_filter is null or s_country is null or s_osh is null then raise exception 's2212 fixture: a case scholarship is missing'; end if;
  select id into t20 from scholarship.award_tiers where scholarship_id = s_rate and percentage = 20;
  select id into t30 from scholarship.award_tiers where scholarship_id = s_rate and percentage = 30;
  select id into ev_rate from pipeline.evidence_artifacts where id::text like '7b233667%';
  select m.id, m.course_id into m_nurs, c_nurs from scholarship.course_mappings m join catalogue.courses c on c.id = m.course_id
   where m.scholarship_id = s_rate and c.canonical_title = 'Bachelor of Nursing';
  select m.course_id into c_pre from scholarship.course_mappings m join catalogue.courses c on c.id = m.course_id
   where m.scholarship_id = s_rate and c.canonical_title ilike 'Bachelor of Nursing (%';
  if t20 is null or t30 is null or ev_rate is null or m_nurs is null or c_pre is null then raise exception 's2212 fixture: the rate case is not as read on 27 Dec'; end if;

  -- (A)
  r := security.delegated_scholarship_decide_v1('course_tier', jsonb_build_array(jsonb_build_object('scholarship_id', s_rate, 'course_id', c_nurs, 'tier_id', t20,
         'rule', 2, 'evidence_id', ev_rate, 'quote', q_rate)), 's2212 test: the page gives nursing 20%', dg);
  if (r->>'decided')::int <> 1 then raise exception 's2212 (A): %', r; end if;
  rc := (r#>>'{items,0,receipt}')::bigint;
  select f.fee_amount into fee from scholarship.course_financial_calculations f where f.mapping_id = m_nurs;
  if not exists (select 1 from scholarship.course_tier_assignments a where a.mapping_id = m_nurs and a.tier_id = t20 and a.evidence_id = ev_rate)
     or (select f.award_percentage from scholarship.course_financial_calculations f where f.mapping_id = m_nurs) <> 20
     or (select f.calculation_status from scholarship.course_financial_calculations f where f.mapping_id = m_nurs) = 'calculated'
        and (select f.scholarship_saving_amount from scholarship.course_financial_calculations f where f.mapping_id = m_nurs) <> round(fee * 0.2, 2) then
    raise exception 's2212 (A): the 20%% tier or its saving is not as expected: %', r; end if;
  if not exists (select 1 from pipeline.admin_control_events e where e.id = rc and e.action = 'delegated_decision' and e.detail->>'actor' = 'COORD-S1 (delegated)'
                  and e.detail->>'delegation' = dg and e.actor is null) then raise exception 's2212 (A): the receipt is not as expected'; end if;
  v_out := v_out || 'A decided ' || coalesce(r#>>'{items,0,after,calculation,status}', '?') || ' ' || coalesce(r#>>'{items,0,after,calculation,saving}', '-') || '; ';
  r := security.delegated_scholarship_reverse_v1(rc, 's2212 test reverse', dg);
  if exists (select 1 from scholarship.course_tier_assignments a where a.mapping_id = m_nurs)
     or (select f.calculation_status from scholarship.course_financial_calculations f where f.mapping_id = m_nurs) <> 'award_not_structured'
     or (select f.calculation_reason from scholarship.course_financial_calculations f where f.mapping_id = m_nurs) <> 'The award has several rates and none is assigned to this course; no saving is worked out.' then
    raise exception 's2212 (A) reverse: %', r; end if;
  v_out := v_out || 'A reversed (no tier: award_not_structured); ';

  -- (B)
  r := security.delegated_scholarship_decide_v1('course_tier', jsonb_build_array(
         jsonb_build_object('scholarship_id', s_rate, 'course_id', c_pre, 'tier_id', t20, 'rule', 2, 'evidence_id', ev_rate, 'quote', q_rate),
         jsonb_build_object('scholarship_id', s_rate, 'course_id', c_nurs, 'tier_id', t30, 'rule', 2, 'evidence_id', ev_rate, 'quote', q_rate),
         jsonb_build_object('scholarship_id', s_rate, 'course_id', c_nurs, 'tier_id', t20, 'rule', 2, 'evidence_id', ev_rate, 'quote', q_rate || ' and a sentence that is not there')),
         's2212 test: refusals', dg);
  if (r->>'decided')::int <> 0 or (r->>'refused')::int <> 3 or r#>>'{items,0,reason}' not like '%QUOTE_DOES_NOT_NAME_THE_COURSE%'
     or r#>>'{items,1,reason}' not like '%QUOTE_DOES_NOT_PRINT_THE_RATE%' or r#>>'{items,2,reason}' not like '%QUOTE_NOT_ON_COPY%' then raise exception 's2212 (B): %', r; end if;
  if exists (select 1 from scholarship.course_tier_assignments a where a.scholarship_id = s_rate) then raise exception 's2212 (B): a refused item wrote'; end if;
  v_out := v_out || 'B 3 refused; ';

  -- (C)
  select count(*) into n0 from scholarship.course_mappings where scholarship_id = s_none;
  select e.id, left(btrim(regexp_replace(rr.output->>'text', '\s+', ' ', 'g')), 60) into ev, q from scholarship.scholarships s join pipeline.evidence_artifacts e on e.id = s.evidence_id
    join pipeline.reader_job_results rr on rr.evidence_id = e.id and rr.route = 'page_text_v1' and rr.status = 'ok' and rr.evidence_sha256 = e.content_hash
   where s.id = s_none order by rr.recorded_at desc limit 1;
  r := security.delegated_scholarship_decide_v1('scope', jsonb_build_array(jsonb_build_object('scholarship_id', s_none, 'decision', 'none', 'rule', 3, 'evidence_id', ev)), 's2212 test: none', dg);
  if (r->>'decided')::int <> 1 then raise exception 's2212 (C): %', r; end if;
  rc := (r#>>'{items,0,receipt}')::bigint;
  select count(*) into n1 from scholarship.course_mappings where scholarship_id = s_none;
  if exists (select 1 from scholarship.course_mappings where scholarship_id = s_none and mapping_basis = 'sweep_level_field_scope')
     or not exists (select 1 from pipeline.scholarship_scope_decisions d where d.scholarship_id = s_none and d.decision = 'none' and d.decided_by is null and d.reason like 'COORD-S1 (delegated): %') then
    raise exception 's2212 (C): not applied as the screen applies it: %', r; end if;
  r := security.delegated_scholarship_reverse_v1(rc, 's2212 test reverse', dg);
  if (select count(*) from scholarship.course_mappings where scholarship_id = s_none) <> n0 or exists (select 1 from pipeline.scholarship_scope_decisions d where d.scholarship_id = s_none) then
    raise exception 's2212 (C) reverse: %', r; end if;
  v_out := v_out || format('C none %s->%s mappings, reversed %s; ', n0, n1, n0);

  -- (D)
  select count(*) into n0 from scholarship.course_mappings where scholarship_id = s_filter;
  select e.id, left(btrim(regexp_replace(rr.output->>'text', '\s+', ' ', 'g')), 60) into ev, q from scholarship.scholarships s join pipeline.evidence_artifacts e on e.id = s.evidence_id
    join pipeline.reader_job_results rr on rr.evidence_id = e.id and rr.route = 'page_text_v1' and rr.status = 'ok' and rr.evidence_sha256 = e.content_hash
   where s.id = s_filter order by rr.recorded_at desc limit 1;
  r := security.delegated_scholarship_decide_v1('scope', jsonb_build_array(jsonb_build_object('scholarship_id', s_filter, 'decision', 'filter', 'rule', 3, 'evidence_id', ev, 'quote', q,
         'filter', jsonb_build_object('courses', (select jsonb_agg(m.course_id) from (select course_id from scholarship.course_mappings where scholarship_id = s_filter and mapping_basis = 'page_named_course' limit 1) m)))),
         's2212 test: filter', dg);
  if (r->>'decided')::int <> 1 then raise exception 's2212 (D): %', r; end if;
  rc := (r#>>'{items,0,receipt}')::bigint;
  select count(*) into n1 from scholarship.course_mappings where scholarship_id = s_filter;
  r := security.delegated_scholarship_reverse_v1(rc, 's2212 test reverse', dg);
  if (select count(*) from scholarship.course_mappings where scholarship_id = s_filter) <> n0 then raise exception 's2212 (D) reverse: %', r; end if;
  v_out := v_out || format('D filter %s->%s mappings, reversed %s; ', n0, n1, n0);

  -- (E)
  select nationalities into nat0 from scholarship.scholarships where id = s_country;
  select e.id, (regexp_match(regexp_replace(rr.output->>'text', '\s+', ' ', 'g'), 'Singapore Thailand Vietnam', 'i'))[1], left(btrim(regexp_replace(rr.output->>'text', '\s+', ' ', 'g')), 60)
    into ev, q, q60 from scholarship.scholarships s join pipeline.evidence_artifacts e on e.id = s.evidence_id
    join pipeline.reader_job_results rr on rr.evidence_id = e.id and rr.route = 'page_text_v1' and rr.status = 'ok' and rr.evidence_sha256 = e.content_hash
   where s.id = s_country order by rr.recorded_at desc limit 1;
  if q is null then raise exception 's2212 fixture: the country list of 44cef6c2 is not as read on 27 Dec'; end if;
  r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(
         jsonb_build_object('scholarship_id', s_country, 'countries', jsonb_build_array('in', 'SG'), 'rule', 4, 'evidence_id', ev, 'quote', q),
         jsonb_build_object('scholarship_id', s_country, 'countries', jsonb_build_array('NP', 'IN'), 'rule', 4, 'evidence_id', ev, 'quote', q60)), 's2212 test: countries not printed', dg);
  if (r->>'decided')::int <> 0 or (r->>'refused')::int <> 2 or r#>>'{items,0,reason}' not like '%QUOTE_DOES_NOT_NAME_COUNTRY IN%'
     or r#>>'{items,1,reason}' not like '%QUOTE_DOES_NOT_NAME_COUNTRY IN, NP%' then raise exception 's2212 (E) countries not printed: %', r; end if;
  if (select nationalities from scholarship.scholarships where id = s_country) is distinct from nat0 then raise exception 's2212 (E): a refused item wrote'; end if;
  r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(jsonb_build_object('scholarship_id', s_country, 'countries', jsonb_build_array('vn', 'SG', 'TH'),
         'rule', 4, 'evidence_id', ev, 'quote', q)), 's2212 test: countries', dg);
  if (r->>'decided')::int <> 1 or (select nationalities from scholarship.scholarships where id = s_country) <> array['SG', 'TH', 'VN']
     or not exists (select 1 from pipeline.manual_locks l where l.entity = 'scholarship' and l.entity_id = s_country and l.field = 'nationalities' and l.set_by is null) then
    raise exception 's2212 (E): %', r; end if;
  rc := (r#>>'{items,0,receipt}')::bigint;
  r := security.delegated_scholarship_reverse_v1(rc, 's2212 test reverse', dg);
  if (select nationalities from scholarship.scholarships where id = s_country) is distinct from coalesce(nat0, '{}'::text[])
     or exists (select 1 from pipeline.manual_locks l where l.entity = 'scholarship' and l.entity_id = s_country and l.field = 'nationalities') then
    raise exception 's2212 (E) reverse: %', r; end if;
  begin
    r := security.delegated_scholarship_reverse_v1(rc, 's2212 test reverse twice', dg);
    raise exception 's2212 (E): a second reverse was not refused';
  exception when sqlstate '22023' then if sqlerrm not like '%ALREADY_REVERSED%' then raise; end if;
  end;
  v_out := v_out || 'E unprinted countries refused (IN; IN, NP), printed countries set and reversed, second reverse refused; ';

  -- (H) release 293 §2 (b) and (c): two sentences added to the rate copy's reading, inside this transaction only
  select rr.ctid into pt from pipeline.reader_job_results rr join pipeline.evidence_artifacts e on e.id = rr.evidence_id
   where rr.evidence_id = ev_rate and rr.route = 'page_text_v1' and rr.status = 'ok' and rr.evidence_sha256 = e.content_hash order by rr.recorded_at desc limit 1;
  select upper(btrim(cr.registration_code)) into c_code from catalogue.course_registrations cr where cr.course_id = c_nurs and lower(cr.scheme) = 'cricos' limit 1;
  select o.canonical_title into c_long from catalogue.courses o join scholarship.scholarships x on x.provider_id = o.provider_id
   where x.id = s_rate and o.lifecycle_status = 'active' and o.id <> c_nurs and lower(o.canonical_title) like '%bachelor of nursing%' order by length(o.canonical_title) limit 1;
  if c_long is null then raise exception 's2212 fixture: no longer active title containing the nursing title (as read on 27 Dec)'; end if;
  update pipeline.reader_job_results set output = jsonb_set(output, '{text}', to_jsonb((output->>'text') ||
           ' Students in the ' || c_long || ' receive a standard 20% scholarship.' ||
           ' Students in the ' || c_long || ' course ' || coalesce(c_code, 'none') || ' receive a standard 20% scholarship.' ||
           ' Students in the Bachelor of Nursing receive a 20% or 30% scholarship.')) where ctid = pt;
  r := security.delegated_scholarship_decide_v1('course_tier', jsonb_build_array(
         jsonb_build_object('scholarship_id', s_rate, 'course_id', c_nurs, 'tier_id', t20, 'rule', 2, 'evidence_id', ev_rate,
                            'quote', 'Students in the ' || c_long || ' receive a standard 20% scholarship.'),
         jsonb_build_object('scholarship_id', s_rate, 'course_id', c_nurs, 'tier_id', t20, 'rule', 2, 'evidence_id', ev_rate,
                            'quote', 'Students in the Bachelor of Nursing receive a 20% or 30% scholarship.')), 's2212 test: longer title, several rates', dg);
  if (r->>'decided')::int <> 0 or (r->>'refused')::int <> 2 or r#>>'{items,0,reason}' not like '%QUOTE_NAMES_A_LONGER_TITLE%'
     or r#>>'{items,1,reason}' not like '%QUOTE_PRINTS_SEVERAL_RATES%' then raise exception 's2212 (H): %', r; end if;
  if exists (select 1 from scholarship.course_tier_assignments a where a.scholarship_id = s_rate) then raise exception 's2212 (H): a refused item wrote'; end if;
  if c_code is not null then  -- the course's own CRICOS code in the quote settles it
    r := security.delegated_scholarship_decide_v1('course_tier', jsonb_build_array(jsonb_build_object('scholarship_id', s_rate, 'course_id', c_nurs, 'tier_id', t20, 'rule', 2,
           'evidence_id', ev_rate, 'quote', 'Students in the ' || c_long || ' course ' || c_code || ' receive a standard 20% scholarship.')), 's2212 test: code settles', dg);
    if (r->>'decided')::int <> 1 then raise exception 's2212 (H) code settles: %', r; end if;
    r := security.delegated_scholarship_reverse_v1((r#>>'{items,0,receipt}')::bigint, 's2212 test reverse', dg);
  end if;
  v_out := v_out || 'H longer title refused, several rates refused, own code ' || case when c_code is null then 'not held' else 'settles (decided, reversed)' end || '; ';

  -- (F)
  select e.id into ev from scholarship.scholarships s join pipeline.evidence_artifacts e on e.id = s.evidence_id where s.id = s_osh;
  r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(jsonb_build_object('scholarship_id', s_osh, 'countries', jsonb_build_array('IN'), 'rule', 4, 'evidence_id', ev)), 's2212 test', dg);
  if (r->>'refused')::int <> 1 or r#>>'{items,0,reason}' not like '%verbatim quote%' then raise exception 's2212 (F): %', r; end if;
  r := security.delegated_scholarship_decide_v1('scope', jsonb_build_array(jsonb_build_object('scholarship_id', s_osh, 'decision', 'none', 'rule', 3, 'evidence_id', ev)), 's2212 test: none until its country limit', dg);
  if (r->>'decided')::int <> 1 then raise exception 's2212 (F): %', r; end if;
  v_out := v_out || 'F country limit without quote refused, none decided; ';

  -- (G)
  insert into pipeline.manual_locks (entity, entity_id, field, mode, set_by) values ('scholarship', s_country, 'nationalities', 'value', security.system_actor_id());
  r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(jsonb_build_object('scholarship_id', s_country, 'countries', jsonb_build_array('IN'), 'rule', 4,
         'evidence_id', (select evidence_id from scholarship.scholarships where id = s_country), 'quote', q)), 's2212 test', dg);
  if (r->>'refused')::int <> 1 or r#>>'{items,0,reason}' not like '%MANUAL_LOCK%' then raise exception 's2212 (G) lock: %', r; end if;
  begin
    r := security.delegated_scholarship_decide_v1('scope', jsonb_build_array(jsonb_build_object('scholarship_id', s_none, 'decision', 'none', 'rule', 3, 'evidence_id', ev),
           jsonb_build_object('scholarship_id', (select id from scholarship.scholarships where provider_id <> (select provider_id from scholarship.scholarships where id = s_none) limit 1),
                              'decision', 'none', 'rule', 3, 'evidence_id', ev)), 's2212 test', dg);
    raise exception 's2212 (G): two universities were not refused';
  exception when sqlstate '22023' then if sqlerrm not like '%one university%' then raise; end if;
  end;
  update pipeline.platform_toolset_settings set value = '1'::jsonb where toolset_key = 'pipeline' and key = 'layer4.delegated_decision_max';
  begin
    r := security.delegated_scholarship_decide_v1('scope', jsonb_build_array(jsonb_build_object('scholarship_id', s_none), jsonb_build_object('scholarship_id', s_none)), 's2212 test', dg);
    raise exception 's2212 (G): more items than the limit were not refused';
  exception when sqlstate '22023' then if sqlerrm not like '%at most 1 items%' then raise; end if;
  end;
  update pipeline.platform_toolset_settings set value = '0'::jsonb where toolset_key = 'pipeline' and key = 'layer4.delegated_decision_on';
  begin
    r := security.delegated_scholarship_decide_v1('scope', jsonb_build_array(jsonb_build_object('scholarship_id', s_none)), 's2212 test', dg);
    raise exception 's2212 (G): the switch at 0 did not refuse';
  exception when sqlstate '22023' then if sqlerrm not like 'DELEGATED_ROUTE_OFF%' then raise; end if;
  end;
  v_out := v_out || 'G person lock, two universities, limit and switch refused';

  raise exception 'CF-DBTEST-PASSED s2212: %', v_out;
end $t$;
