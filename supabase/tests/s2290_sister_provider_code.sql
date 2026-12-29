-- Guards: CF-247 s2290 Identity-CampusBlockOwnCode (COORD-S1 releases 471 section 1, 478 section 5). Run after its migration in one transaction, then rolled back.
--   (A) with no value nothing is proved and the page check answers as before; (B) with the sister provider named: 077776D on c111e7f3 and 0101340 on 938d1266 are proved, their page check passes with the
--   new rule, 0101340's automatic refusal is disproved or is the item's own question, and the delegated route accepts 0101340's waiting item and replaces 077776D's link, each put back; (C) every value
--   writer's identity answer is unchanged for both copies (hold); (D) refused: the same page when the rule names another provider, a page with a second code of a provider that is not named, a page with a
--   code no provider has; (E) the pages at every university whose own rule would name the provider printed beside it: listed for S1-Acceptance, none bound here.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare c record; u uuid; r jsonb; v jsonb; v_s0 jsonb; v_out text := ''; v_id0 text; v_ok boolean; v_other record; n int := 0; m int := 0; v_dlg text := 'rolled-back proof of s2290'; v_chk text[] := '{}'; v_codes text; v_ev uuid;
begin
  select x.provider_id into u from catalogue.courses x where x.course_code = '077776D' and x.lifecycle_status = 'active';
  -- (A)
  for c in select x.id, x.course_code, e.id ev, e.source_url url from (values ('077776D', 'c111e7f3'), ('0101340', '938d1266')) z(code, ev) join catalogue.courses x on x.course_code = z.code and x.lifecycle_status = 'active' join pipeline.evidence_artifacts e on e.id::text like z.ev || '%' loop
    if security.course_page_sister_identity_v1(u, c.ev) is not null then raise exception 's2290 (A): % is proved with no value set', c.course_code; end if;
    v_chk := v_chk || (security.course_page_check_v1(c.id, c.url, null, null)->>'rule');
  end loop;
  if v_chk <> array['shared_page', 'shared_page'] then raise exception 's2290 (A): the page checks answer %', v_chk; end if;
  select string_agg(o::text, '|') into v_id0 from pipeline.evidence_artifacts e cross join lateral security.course_identity_outcome_v2(u, e.id) o where e.id::text like 'c111e7f3%' or e.id::text like '938d1266%';
  -- (D) another provider named
  select pr.registration_code code into v_other from catalogue.provider_registrations pr where pr.status = 'active' and lower(pr.registration_scheme) = 'cricos' and pr.provider_id <> u and pr.registration_code <> '02475D' order by pr.registration_code limit 1;
  perform security.reader_rule_set_v1('provider', u, 'all', 'sister_provider_codes', jsonb_build_array(v_other.code), 's2290 rolled-back proof');
  if exists (select 1 from pipeline.evidence_artifacts e where (e.id::text like 'c111e7f3%' or e.id::text like '938d1266%') and security.course_page_sister_identity_v1(u, e.id) is not null) then raise exception 's2290 (D): another provider''s name proves the page'; end if;
  -- (B)
  perform security.reader_rule_set_v1('provider', u, 'all', 'sister_provider_codes', '["02475D"]'::jsonb, 's2290 rolled-back proof');
  for c in select x.id, x.course_code, e.id ev, e.source_url url, z.act, z.item from (values ('077776D', 'c111e7f3', 'replace', null), ('0101340', '938d1266', 'accept', '5d0ae876')) z(code, ev, act, item)
             join catalogue.courses x on x.course_code = z.code and x.lifecycle_status = 'active' join pipeline.evidence_artifacts e on e.id::text like z.ev || '%' loop
    v := security.course_page_sister_identity_v1(u, c.ev);
    if v->>'course_id' is distinct from c.id::text or v->>'own_code' is distinct from c.course_code or jsonb_array_length(v->'sister') <> 1 then raise exception 's2290 (B): % on % gives %', c.course_code, c.ev, v; end if;
    r := security.course_page_check_v1(c.id, c.url, null, null);
    if r->>'verdict' is distinct from 'pass' or r->>'rule' is distinct from 'shared_with_sister_provider' then raise exception 's2290 (B): the page check of % answers %', c.course_code, r; end if;
    v_s0 := security.delegated_course_link_state_v1(c.id);
    r := security.delegated_course_link_decide_v1(c.act, jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('item_id', (select i.id from pipeline.layer4_review_items i where i.id::text like c.item || '%'), 'course_id', c.id, 'rule', 2, 'evidence_id', c.ev,
           'quote', (select substring(t.output->>'text' from 'CRICOS: [^\n|]*' || c.course_code || '[^\n|]*') from pipeline.reader_job_results t where t.evidence_id = c.ev and t.route = 'page_text_v1' and t.status = 'ok' order by t.recorded_at desc limit 1)))), 's2290 proof', v_dlg);
    if (r->>'decided')::int <> 1 then raise exception 's2290 (B): % % answers %', c.act, c.course_code, r; end if;
    if not exists (select 1 from catalogue.course_links l where l.course_id = c.id and l.link_type = 'official_course' and l.status = 'active' and l.url = c.url and l.evidence_id = c.ev) then raise exception 's2290 (B): % is not on its page', c.course_code; end if;
    r := security.delegated_course_link_reverse_v1((r#>>'{items,0,receipt}')::bigint, 's2290 reverse', v_dlg);
    if exists (select 1 from jsonb_array_elements(v_s0->'links') b where not exists (select 1 from jsonb_array_elements(r#>'{after,state,links}') a where a = b)) then raise exception 's2290 (B): % is not put back', c.course_code; end if;
    v_out := v_out || ' ' || c.course_code || ' (' || c.act || ', beside ' || (v#>>'{sister,0,code}') || ')';
  end loop;
  -- (C)
  if (select string_agg(o::text, '|') from pipeline.evidence_artifacts e cross join lateral security.course_identity_outcome_v2(u, e.id) o where e.id::text like 'c111e7f3%' or e.id::text like '938d1266%') is distinct from v_id0 then raise exception 's2290 (C): a value writer''s identity answer changed'; end if;
  if exists (select 1 from pipeline.evidence_artifacts e cross join lateral security.course_identity_v2(u, e.id) o where e.id::text like 'c111e7f3%' or e.id::text like '938d1266%') then raise exception 's2290 (C): a value writer takes the shared page'; end if;
  -- (D) the reading is changed inside this transaction: a second code no provider has, then one of a provider that is not named
  select e.id into v_ev from pipeline.evidence_artifacts e where e.id::text like 'c111e7f3%';
  foreach v_codes in array array['999999X', (select x.course_code from catalogue.courses x where x.lifecycle_status = 'active' and x.course_code ~ '^[0-9]{6}[A-Z]$' and x.provider_id not in (select y.provider_id from catalogue.courses y where y.course_code in ('077776D', '093392J')) order by x.course_code limit 1)] loop
    update pipeline.reader_job_results t set output = jsonb_set(t.output, '{codes}', (t.output->'codes') || jsonb_build_array(jsonb_build_object('code', v_codes, 'kind', 'cricos', 'quote', 's2290'))) where t.evidence_id = v_ev and t.route = 'page_text_v1' and t.status = 'ok';
    if security.course_page_sister_identity_v1(u, v_ev) is not null then raise exception 's2290 (D): a page that prints % beside is proved', v_codes; end if;
    update pipeline.reader_job_results t set output = jsonb_set(t.output, '{codes}', (select jsonb_agg(x) from jsonb_array_elements(t.output->'codes') x where x->>'quote' <> 's2290')) where t.evidence_id = v_ev and t.route = 'page_text_v1' and t.status = 'ok';
  end loop;
  if security.course_page_sister_identity_v1(u, v_ev) is null then raise exception 's2290 (D): the page does not come back'; end if;
  -- (E) the bound pages of this university the value would prove, and those it would not
  select count(*) filter (where x.v->>'course_id' = x.course_id::text), count(*) filter (where x.v is not null and x.v->>'course_id' <> x.course_id::text) into n, m
    from (select g.course_id, security.course_page_sister_identity_v1(u, g.evidence_id) v from pipeline.coverage_course_pages g join catalogue.courses k on k.id = g.course_id and k.provider_id = u and k.lifecycle_status = 'active' where g.evidence_id is not null) x;
  raise exception 'CF-DBTEST-PASSED s2290: proved, checked, decided and put back:%; no value: nothing changes; value writers still hold both copies; another provider''s name, an unknown code and a third provider''s code are refused; of this university''s bound pages % are proved for their own course, % for another', v_out, n, m;
end $t$;
