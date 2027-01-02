-- CF-247 s2397 CaseTest-PolicySource (engine test 6; named by COORD-S1 2 Jan 2027 06:45 and 16:45; Platform Admin 2 Jan 2027 17:18; author lane S2-Build-2).
-- Generic engine: no university, country, course, address, score or date. A setting is switched on only after its test cases pass. Two kinds of right setting had no way to pass:
--   1. A university whose every course page prints the value has no course page that must stay empty. Now one of its own pages that is no course's page (a scholarship, fees or entry page) may be the page that must stay
--      empty, when its signed text prints something of the field's kind (a month with a year, an amount, the name of an English test), so that the test can fail. A page of a course is judged as before.
--   2. An English setting that takes its score from the university's policy page found no score on the course's own page and was refused. Now such a case is proved from the setting itself: one rule names the course
--      exactly, its level gives the expected scores, and the sentence stands, in order and with these numbers, on the signed text of the policy copy the setting names and on the newest copy of that address; the copy is the
--      university's own, open, with the stated bytes, the year of reporting and a printed audience sentence. A course page that prints a score of its own is never helped by the policy.
-- The writers are not changed: a policy score is still written only on the reader's own signed answer (security.admit_now_english_policy_proofs_v1). At the merge no case is recorded, so nothing live changes.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job.
-- Replaces: security.mapping_case_verdict_v1 (md5 dbac6671), by exact replacements, each found once
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2397-casetest-policy-source-contract.spec.mjs; rolled-back database test supabase/tests/s2397_casetest_policy_source.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

create or replace function security.case_empty_page_in_scope_v1(p_provider uuid, p_field text, p_evidence uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare e record; v_text text; v_months text; v_ok boolean;
begin
  select x.source_url, x.content_hash, x.valid_to, x.storage_path, x.entity_id, x.metadata, x.id into e from pipeline.evidence_artifacts x where x.id = p_evidence;
  if e.source_url is null or e.storage_path is null or e.valid_to <= now() or security.provider_page_host_v1(p_provider, e.source_url) is distinct from 'own'
     or pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) is distinct from p_provider then return false; end if;
  select s.txt into v_text from security.signed_page_text_v1(p_evidence, e.content_hash) s;
  if v_text is null then return false; end if;
  -- the page prints something the field could be mistaken for; a page with nothing of the kind proves nothing
  if p_field = 'intakes' then
    select string_agg(to_char(make_date(2000, m, 1), 'FMMonth'), '|') into v_months from generate_series(1, 12) m;
    v_ok := v_text ~* ('\m(' || v_months || ')\M[^0-9]{0,3}([0-9]{1,2}[^0-9]{1,3})?[0-9]{4}\M');
  elsif p_field = 'fees' then v_ok := v_text ~ '[0-9]{1,3}[, ][0-9]{3}';
  elsif p_field = 'english' then v_ok := exists (select 1 from ref.english_tests t where t.status = 'active' and length(btrim(t.name)) >= 3 and strpos(lower(v_text), lower(btrim(split_part(t.name, ' ', 1)))) > 0);
  end if;
  if not coalesce(v_ok, false) then return false; end if;  -- also entry: it has its own registered sources
  -- no course's page: no binding of this copy or address, no active official link, no course its text proves
  if exists (select 1 from pipeline.coverage_course_pages g where g.evidence_id = p_evidence)
     or exists (select 1 from pipeline.coverage_course_pages g where g.provider_id = p_provider and split_part(g.url, '#', 1) = split_part(e.source_url, '#', 1))
     or exists (select 1 from catalogue.course_links l join catalogue.courses c on c.id = l.course_id and c.provider_id = p_provider
                 where l.status = 'active' and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, e.source_url))
     or exists (select 1 from security.course_identity_v2(p_provider, p_evidence)) then return false; end if;
  return true;
end $$;
comment on function security.case_empty_page_in_scope_v1(uuid, text, uuid) is
  'CF-247 s2397: whether a university''s own page that is no course''s page may be a test case that must stay empty: it prints something of the field''s kind, so the test can fail.';
revoke all on function security.case_empty_page_in_scope_v1(uuid, text, uuid) from public, anon, authenticated;
grant execute on function security.case_empty_page_in_scope_v1(uuid, text, uuid) to service_role;

-- {"ok": true, ...} or {"ok": false, "why": ...}; null when the version holds no English policy block
create or replace function security.case_english_policy_proof_v1(p_provider uuid, p_version integer, p_evidence uuid, p_expected jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare b jsonb; v_course uuid; v_rule jsonb; v_lvl jsonb; v_t jsonb; v_s jsonb; v_q jsonb; x record; n record; v_text text; v_newer text; v_all text; v_at int; v_from int; piece text; v_why text; v_last text := 'the setting names no policy copy for this level';
        v_year int := security.d74_reporting_year_v1(); v_num constant text := '[0-9]+(?:[.][0-9]+)?';
begin
  select v.mapping->'english' into b from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider and v.version = p_version;
  if b->>'contract' is distinct from 'english_policy_v1' then return null; end if;
  select case when count(distinct g.course_id) = 1 then (array_agg(g.course_id))[1] end into v_course from pipeline.coverage_course_pages g where g.evidence_id = p_evidence and g.status = 'bound';
  if v_course is null then select case when count(*) = 1 then (array_agg(i.course_id))[1] end into v_course from security.course_identity_v2(p_provider, p_evidence) i; end if;
  if v_course is null then return jsonb_build_object('ok', false, 'why', 'the page is not one course''s page'); end if;
  v_rule := security.english_policy_rule_v1(b, v_course);
  if v_rule ? 'reason' then return jsonb_build_object('ok', false, 'why', v_rule->>'reason'); end if;
  v_lvl := b->'levels'->(v_rule->>'level'); v_t := v_lvl->'IELTS';
  if jsonb_typeof(v_t) is distinct from 'object' then return jsonb_build_object('ok', false, 'why', 'the level gives no score of the test the case expects'); end if;
  v_s := security.engine_english_bands_v1(jsonb_build_object('test', 'IELTS', 'overall', v_t->'overall', 'min_each', v_t->'min_each', 'bands', coalesce(v_t->'bands', '{}'::jsonb)));
  if v_s is null or jsonb_typeof(v_s->'overall') is distinct from 'number' or (select count(*) from jsonb_each(v_s->'bands') k where jsonb_typeof(k.value) = 'number') <> 4 then  -- fixed: the four parts of every test
    return jsonb_build_object('ok', false, 'why', 'the level does not give an overall score and the four parts'); end if;
  if (v_s->>'overall')::numeric is distinct from (p_expected->>'overall')::numeric then return jsonb_build_object('ok', false, 'why', 'the level''s overall differs'); end if;
  if (select min(k.value::text::numeric) from jsonb_each(v_s->'bands') k) is distinct from (p_expected->>'minimum_band')::numeric then return jsonb_build_object('ok', false, 'why', 'the level''s minimum band differs'); end if;
  if p_expected ? 'components' and not (v_s->'bands') @> (p_expected->'components') then return jsonb_build_object('ok', false, 'why', 'the level''s components differ'); end if;
  v_q := coalesce(v_t->'quote', nullif(v_rule->'quote', 'null'::jsonb), v_lvl->'quote');
  if jsonb_typeof(v_q) = 'string' then v_q := to_jsonb(regexp_split_to_array(v_q #>> '{}', '[[:space:]]*([.]{3}|…)[[:space:]]*')); end if;
  if jsonb_typeof(v_q) is distinct from 'array' or v_q = '[]'::jsonb then return jsonb_build_object('ok', false, 'why', 'the setting gives no sentence for this score (a table column is proved by the reader alone)'); end if;
  select string_agg(q, ' ' order by o) into v_all from jsonb_array_elements_text(v_q) with ordinality z(q, o);
  if exists (select 1 from (select v_s->>'overall' v union select k.value from jsonb_each_text(v_s->'bands') k) y
              where not exists (select 1 from regexp_matches(v_all, v_num, 'g') m where m[1]::numeric = y.v::numeric)) then
    return jsonb_build_object('ok', false, 'why', 'the sentence does not print these numbers'); end if;
  for x in select d.value en, a.id, a.source_url, a.content_hash, a.captured_at, a.storage_path, a.valid_to, a.entity_id, a.metadata
             from jsonb_array_elements(case when jsonb_typeof(b->'evidence') = 'array' then b->'evidence' else '[]'::jsonb end) with ordinality d(value, ord)
             left join pipeline.evidence_artifacts a on a.id = case when pg_input_is_valid(d.value->>'id', 'uuid') then (d.value->>'id')::uuid end
            where coalesce(v_t->>'evidence_id', v_lvl->>'evidence_id', d.value->>'id') = d.value->>'id' order by d.ord loop
    v_why := case
      when x.id is null or pipeline.evidence_provider_v1(x.entity_id, x.metadata, x.id) is distinct from p_provider then 'the policy copy is not this university''s'
      when x.storage_path is null or x.valid_to <= now() then 'the policy copy is not open'
      when x.en->>'sha256' is distinct from x.content_hash then 'the policy copy has other bytes than the setting states'
      when security.provider_page_host_v1(p_provider, x.source_url) is distinct from 'own' or security.d74_domestic_course_url_v2(p_provider, x.source_url) then 'the policy page is not the university''s own international page'
      when x.en->>'year' is distinct from v_year::text or not x.en ? 'year_quote' or jsonb_typeof(x.en->'years_aside') is distinct from 'array' then 'the setting does not state the policy''s year'
      when not x.en ? 'audience_quote' or jsonb_typeof(x.en->'other_audience_quotes') is distinct from 'array' then 'the setting does not state for whom the policy is' end;
    if v_why is null then
      select regexp_replace(s.txt, '\s+', ' ', 'g') into v_text from security.signed_page_text_v1(x.id, x.content_hash) s;
      if v_text is null then v_why := 'the policy copy has no signed text';
      elsif nullif(btrim(x.en->>'audience_quote'), '') is not null and strpos(v_text, btrim(regexp_replace(x.en->>'audience_quote', '\s+', ' ', 'g'))) = 0 then v_why := 'the audience sentence is not on the policy copy';
      elsif nullif(btrim(x.en->>'year_quote'), '') is not null and strpos(v_text, btrim(regexp_replace(x.en->>'year_quote', '\s+', ' ', 'g'))) = 0 then v_why := 'the year sentence is not on the policy copy'; end if;
    end if;
    if v_why is null then
      -- the newest stored copy of the address, when it holds other bytes, must print the sentence too
      v_newer := null;
      with u as materialized (select a.id, a.content_hash, a.captured_at, a.entity_id, a.metadata from pipeline.evidence_artifacts a
                               where lower(a.source_url) = lower(x.source_url) and a.storage_path is not null and a.captured_at > x.captured_at)  -- the address first: it has an index
      select u.id, u.content_hash into n from u where pipeline.evidence_provider_v1(u.entity_id, u.metadata, u.id) = p_provider order by u.captured_at desc, u.id limit 1;
      if n.id is not null and n.content_hash is distinct from x.content_hash then
        select regexp_replace(s.txt, '\s+', ' ', 'g') into v_newer from security.signed_page_text_v1(n.id, n.content_hash) s;
        if v_newer is null then v_why := 'the newest copy of the policy page is not read'; end if;
      end if;
    end if;
    if v_why is null then
      foreach v_text in array array_remove(array[v_text, v_newer], null) loop
        v_from := 1;
        for piece in select btrim(regexp_replace(q, '\s+', ' ', 'g')) from jsonb_array_elements_text(v_q) with ordinality z(q, o) order by o loop
          v_at := strpos(substr(v_text, v_from), piece);
          if piece = '' or v_at = 0 then v_why := 'the sentence is not on the policy copy, or no longer on its newest copy'; exit; end if;
          v_from := v_from + v_at - 1 + length(piece);
        end loop;
        exit when v_why is not null;
      end loop;
    end if;
    if v_why is null then
      return jsonb_build_object('ok', true, 'course_id', v_course, 'rule', v_rule->>'rule_id', 'level', v_rule->>'level', 'policy_evidence', x.id, 'newest_copy', n.id, 'quote', left(v_all, 700));  -- fixed: display width
    end if;
    v_last := v_why;
  end loop;
  return jsonb_build_object('ok', false, 'why', v_last);
end $$;
comment on function security.case_english_policy_proof_v1(uuid, integer, uuid, jsonb) is
  'CF-247 s2397: whether an English policy setting gives a course the expected score from the sentence printed on the university''s own policy copy. For test cases only; a score is written on the reader''s signed answer.';
revoke all on function security.case_english_policy_proof_v1(uuid, integer, uuid, jsonb) from public, anon, authenticated;
grant execute on function security.case_english_policy_proof_v1(uuid, integer, uuid, jsonb) to service_role;

do $edit$
declare
  fn constant regprocedure := 'security.mapping_case_verdict_v1(uuid,integer,text,uuid,uuid)'::regprocedure;
  a text[] := array[
    $a$v_list jsonb; v_checks jsonb;$a$,
    $a$  elsif not security.case_evidence_in_scope_v1(p_provider, m, c.evidence_id) then$a$,
    $a$      elsif pr is null then why := 'no English proof row';$a$,
    $a$then jsonb_build_object('year_proof', v_list) else '{}'::jsonb end;  -- CF-247 s2338$a$];
  b text[] := array[
    $b$v_list jsonb; v_checks jsonb; v_pol jsonb;$b$,
    $b$  -- CF-247 s2397: or, for a case that must stay empty, an own page that is no course's page
  elsif not (security.case_evidence_in_scope_v1(p_provider, m, c.evidence_id) or (c.must_be_empty and security.case_empty_page_in_scope_v1(p_provider, m, c.evidence_id))) then$b$,
    $b$      elsif pr is null then
        -- CF-247 s2397: the page prints no score (the reader's explicit empty answer): a policy setting is proved from its own sentence
        if o -> 'ielts' = 'null'::jsonb then v_pol := security.case_english_policy_proof_v1(p_provider, p_version, c.evidence_id, c.expected); end if;
        ok := coalesce(v_pol -> 'ok' = 'true'::jsonb, false);
        why := case when not ok then 'no English proof row' || coalesce('; the policy: ' || (v_pol ->> 'why'), '') end;$b$,
    $b$then jsonb_build_object('year_proof', v_list) else '{}'::jsonb end  -- CF-247 s2338
         || case when ok and v_pol is not null then jsonb_build_object('policy_proof', v_pol) else '{}'::jsonb end;  -- CF-247 s2397$b$];
  d text; n text; i int;
begin
  d := pg_get_functiondef(fn);
  if md5(d) is distinct from 'dbac6671d7ed80c8e51b7978dcfa27ac' then raise exception 's2397 pre-flight: % is not the definition this change reads', fn; end if;
  n := d;
  for i in 1 .. array_length(a, 1) loop
    if (length(n) - length(replace(n, a[i], ''))) / length(a[i]) <> 1 then raise exception 's2397: place % is not found exactly once', i; end if;
    n := replace(n, a[i], b[i]);
  end loop;
  execute n;
  n := pg_get_functiondef(fn);
  for i in reverse array_length(a, 1) .. 1 loop n := replace(n, b[i], a[i]); end loop;
  if n is distinct from d then raise exception 's2397 read-back: more than the four places changed'; end if;
end $edit$;
