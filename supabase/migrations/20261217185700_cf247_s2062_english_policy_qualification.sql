-- CF-247 s2062 Engine-EnglishPolicyQualification (#1 of the v7.4.3 engine plan; Platform Admin approval by name, 19 Dec 2026 12:34 AEDT, admin #3831).
-- English policy mappings could select courses only with one selector form per rule (study_levels alone, exact_titles alone, or default). A rule that
-- names levels plus listed titles, or listed titles minus exceptions, made every course ambiguous, so the module observed nothing and never qualified.
-- And a refused observation carried no reason, so the owner could not tell which rule or step stopped it.
--   * security.english_selector_proof_v1(selector, level_code, title): a selector is an object of study_levels (list), exact_titles (list, or text
--     separated by ;) and exclude_titles (list, or text). It applies when the level or a title matches and the title is not excluded. An unknown level
--     with no title match stays unknown (null), so a rule whose applicability cannot be proved still makes the case ambiguous, as before.
--     The three earlier forms give exactly the same answers. An object with any other key is not read (null), as before.
--   * security.english_observation_explain_v1(case, mapping, route, output): why an English case observed nothing, in the observation's own order
--     (route, page named by the mapping, page text, course level and title, the rule that is ambiguous or unprovable and its rule_id, no rule,
--     another rule chosen, level missing, test not in the level, quote not found or disagreeing). Reporting only.
--   * engine_module_qualify_v1 records that reason as 'why' on each English case observed as nothing. Nothing else changes: minimums, coverage,
--     agreement, out-of-route cases (s2059) and activation (never automatic) are unchanged.
-- Replaces: security.engine_module_observation_v1(pipeline.module_comparison_cases,jsonb,jsonb,text), security.engine_module_qualify_v1(uuid,integer,uuid,text,text) (guarded edits)
-- Retires: nothing
create or replace function security.english_selector_proof_v1(p_selector jsonb, p_level text, p_title text)
returns boolean language sql immutable set search_path to '' as $f$
  with s as (select
      case when p_selector ? 'study_levels' then p_selector->'study_levels' ? p_level end lv,
      case when jsonb_typeof(p_selector->'exact_titles') = 'array' then p_selector->'exact_titles' ? p_title
           when jsonb_typeof(p_selector->'exact_titles') = 'string' then p_title = any (regexp_split_to_array(p_selector->>'exact_titles', '[[:space:]]*;[[:space:]]*')) end ti,
      case when jsonb_typeof(p_selector->'exclude_titles') = 'array' then coalesce(p_selector->'exclude_titles' ? p_title, false)
           when jsonb_typeof(p_selector->'exclude_titles') = 'string' then coalesce(p_title = any (regexp_split_to_array(p_selector->>'exclude_titles', '[[:space:]]*;[[:space:]]*')), false)
           else false end ex)
  select case
    when jsonb_typeof(p_selector) is distinct from 'object' or p_selector = '{}'::jsonb
      or (p_selector - array['study_levels', 'exact_titles', 'exclude_titles']) <> '{}'::jsonb
      or not (p_selector ? 'study_levels' or p_selector ? 'exact_titles') then null
    when s.ex then false
    when s.ti is true then true
    when p_selector ? 'study_levels' then s.lv                -- true, false, or null when the level is unknown
    else s.ti end
  from s
$f$;
comment on function security.english_selector_proof_v1(jsonb, text, text) is
  'CF-247 s2062: whether an English policy rule applies to a course: study levels or listed titles, minus excluded titles; null when it cannot be proved.';

create or replace function security.english_observation_explain_v1(c pipeline.module_comparison_cases, p_mapping jsonb, p_route text, p_output jsonb)
returns text language plpgsql stable set search_path to '' as $f$
declare policy jsonb := p_mapping->'english'; rule jsonb; lvl jsonb; lv text; ti text; pr boolean; prec int; chosen int; chosen_id text;
begin
  if jsonb_typeof(p_output) is distinct from 'object' then return 'no_reading_for_this_page'; end if;
  if p_route = 'page_text_v1' and nullif(btrim(p_output->>'text'), '') is null then return 'page_text_empty'; end if;
  if p_route <> 'page_text_v1' then return 'course_page_reading_without_bound_identity_or_ielts_quote'; end if;
  if not exists (select from jsonb_array_elements(coalesce(policy->'evidence', '[]')) ev where ev->>'id' = c.evidence_id::text) then
    return 'page_not_named_in_mapping_english_evidence'; end if;
  select l.code, co.canonical_title into lv, ti from catalogue.courses co left join ref.study_levels l on l.id = co.study_level_id
   where co.id = (c.expected->>'course_id')::uuid and co.provider_id = c.provider_id;
  for rule in select value from jsonb_array_elements(coalesce(policy->'rules', '[]')) order by (value->>'precedence')::integer nulls last loop
    prec := coalesce((rule->>'precedence')::int, 2147483647);
    exit when chosen is not null and prec > chosen;
    pr := case when rule->'match' is null and rule->'default' = 'true'::jsonb then true else security.english_selector_proof_v1(rule->'match', lv, ti) end;
    if pr is false then continue; end if;
    if pr is null then return 'rule_unprovable:' || coalesce(rule->>'rule_id', '?') ||
      case when jsonb_typeof(rule->'match') = 'object' and ((rule->'match') - array['study_levels', 'exact_titles', 'exclude_titles']) <> '{}'::jsonb
           then ' (selector keys not read: ' || (select string_agg(k, ',' order by k) from jsonb_object_keys((rule->'match') - array['study_levels', 'exact_titles', 'exclude_titles']) k) || ')'
           when rule->'match' is null then ' (no selector and not the default rule)'
           when lv is null then ' (course level unknown)' else '' end; end if;
    if chosen is not null then return 'rules_tie:' || chosen_id || ',' || coalesce(rule->>'rule_id', '?'); end if;
    chosen := prec; chosen_id := coalesce(rule->>'rule_id', '?'); lvl := policy->'levels'->(rule->>'level');
  end loop;
  if chosen is null then return 'no_rule_applies'; end if;
  if chosen_id is distinct from c.expected->>'policy_rule' then return 'rule_chosen_differs:' || chosen_id || ' vs admitted ' || coalesce(c.expected->>'policy_rule', 'none'); end if;
  if lvl is null then return 'level_not_in_mapping'; end if;
  if jsonb_typeof(lvl->(c.expected->>'test')) is distinct from 'object' then return 'test_not_in_level:' || coalesce(c.expected->>'test', '?'); end if;
  return 'quote_not_found_or_scores_disagree';
end $f$;
comment on function security.english_observation_explain_v1(pipeline.module_comparison_cases, jsonb, text, jsonb) is
  'CF-247 s2062: why an English module case observed nothing (reporting only).';

do $g$
declare d text; n int;
  a1 text := $o$      if jsonb_typeof(selector)='object' and selector ? 'study_levels' and selector-array['study_levels']='{}' then proof:=selector->'study_levels' ? level_code;$o$;
  b1 text := $o$      if jsonb_typeof(selector)='object' and selector<>'{}'::jsonb and (selector-array['study_levels','exact_titles','exclude_titles'])='{}'::jsonb then
        proof:=security.english_selector_proof_v1(selector,level_code,title);  /* CF-247 s2062: levels or titles, minus exclusions */
      elsif jsonb_typeof(selector)='object' and selector ? 'study_levels' and selector-array['study_levels']='{}' then proof:=selector->'study_levels' ? level_code;$o$;
  a2 text := $o$details:=details||jsonb_build_object('case_id',c.id,'evidence',c.evidence_id,'receipt',c.receipt_id,'observed',observed,'comparison',verdict);$o$;
  b2 text := $o$details:=details||(jsonb_build_object('case_id',c.id,'evidence',c.evidence_id,'receipt',c.receipt_id,'observed',observed,'comparison',verdict)
      ||case when p_module='english' and coalesce(observed,'null'::jsonb)='null'::jsonb then jsonb_build_object('why',security.english_observation_explain_v1(c,m.mapping,j.route,output)) else '{}'::jsonb end);  /* CF-247 s2062: merged into the case's own element */$o$;
begin
  d := pg_get_functiondef('security.engine_module_observation_v1(pipeline.module_comparison_cases,jsonb,jsonb,text)'::regprocedure);
  if md5(d) <> 'b9117b2aa662fb2c96ce59bd123699e2' then raise exception 's2062: observation body changed (md5 %)', md5(d); end if;
  if (length(d) - length(replace(d, a1, ''))) / length(a1) <> 1 then raise exception 's2062: observation anchor'; end if;
  execute replace(d, a1, b1);
  d := pg_get_functiondef('security.engine_module_qualify_v1(uuid,integer,uuid,text,text)'::regprocedure);
  if md5(d) <> 'ce70b2cfa1fb0ba1ef612dfa59a2ee68' then raise exception 's2062: qualify body changed (md5 %)', md5(d); end if;
  if (length(d) - length(replace(d, a2, ''))) / length(a2) <> 1 then raise exception 's2062: qualify anchor'; end if;
  execute replace(d, a2, b2);
end $g$;
