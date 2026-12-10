-- CF-247 PR B "Scholarship award read on the reader container". APPROVED BY NAME: Platform Admin, 10 Dec 2026 10:42 AEDT (RULE 0), relayed in
-- COORD-20261210-1045-BUILD. Generic engine work: no university, scholarship, amount, word list or prompt wording is written here (RULE 0.5, 0.7).
-- Design: admin docs/platform/globaled-pim/v7.2/SCHOLARSHIP-AWARD-READ-CONTAINER.md.
--
-- 1. Route scholarship_award_v1: the job settings carry the award lane, built from data only: the model is the governed route's first model
--    (security.ai_route_v1('scholarship_extraction')), the prompt is the active governed scholarship prompt (pipeline.scholarship_ai_prompts; the
--    shadow registry is left as it is, s553) with its SHA-256, and the sizes are G2 settings. Each dispatched chunk carries only its own items' stored page
--    text (the latest page_text_v1 reading on the evidence's own sha). The reader-burst Worker sends each item to the model gateway lane
--    /v1/scholarship-award, which accepts the model and prompt only as the gateway's own pinned model and a prompt matching its SHA-256.
-- 2. Each answer is checked here against the stored text, the reader rules (all.scholarship_* patterns; no word in code) and the university's
--    own award rules (its active scholarships mapping, scholarships.rules: amount_regex, component_label_regex, currency), and recorded through
--    the governed path: one pipeline.scholarship_ai_queue row and public.svc_scholarship_ai_record. The chain, confirmation, Layer 4 and admission
--    rules are unchanged. A rule not yet set proves nothing (held, never a wrong value).
-- 3. pipeline.reader_jobs.reader_jobs_route_check gains the route by the Platform Admin's paste file (admin docs/paste/
--    PASTE-20261210-scholarship-award-route.sql): an applied migration never drops a constraint. Until then a submission is held by that check.
-- Guards: each live body is md5-checked first (read 10 Dec 2026 11:58 AEDT, after PR D s1881). G1: no new job (results are recorded by a trigger). G3: no consumer
-- object. No spend here (the gateway's daily cap and per-call reservation apply). Nothing is dropped or deleted.
-- live md5 before: public.svc_ondemand_submit_v1 d4ee47ea789137fe063fc423fce383ce; security.reader_job_open_v2 37091dd60dfcf40132a76cf25d5fd1e8;
--   pipeline.reader_route_domains_v1 e23b9b62bda2caf7ee71456d4eb20bcb.
-- Replaces: public.svc_ondemand_submit_v1, security.reader_job_open_v2, pipeline.reader_route_domains_v1 (each accepts the new route; in place, each
--   change found once)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces and the trigger

-- G2: the award lane's sizes
insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values
 ('pipeline', 'scholarship.award_page_chars', 'Scholarship award read: characters of stored page text sent',
  'The stored page text of each scholarship page sent to the model gateway is cut to this many characters (the linked eligibility page the same).',
  'number', to_jsonb(14000), 1000, 60000, 'characters', 'Scholarships', 'security.scholarship_award_item_v1', 3701, 'CF-247 PR B (Platform Admin approval 10 Dec 2026 10:42)'),
 ('pipeline', 'scholarship.award_max_tokens', 'Scholarship award read: answer limit',
  'The longest answer the model may give for one scholarship award read.', 'number', to_jsonb(3000), 500, 6000, 'tokens', 'Scholarships',
  'security.scholarship_award_lane_v1', 3702, 'CF-247 PR B (Platform Admin approval 10 Dec 2026 10:42)'),
 ('pipeline', 'scholarship.award_cap_usd', 'Scholarship award read: ceiling per read',
  'A read whose priced ceiling is above this is refused by the gateway before any call (the gateway''s daily cap applies as well).', 'number',
  to_jsonb(0.02), 0.001, 1, 'USD', 'Scholarships', 'security.scholarship_award_lane_v1', 3703, 'CF-247 PR B (Platform Admin approval 10 Dec 2026 10:42)'),
 ('pipeline', 'scholarship.award_items_per_job', 'Scholarship award read: pages per reader job',
  'Each reader job of the award route carries at most this many pages (each with its stored text in the job settings).', 'number',
  to_jsonb(100), 1, 500, 'pages', 'Scholarships', 'public.svc_ondemand_submit_v1', 3704, 'CF-247 PR B (Platform Admin approval 10 Dec 2026 10:42)')
on conflict (toolset_key, key) do nothing;

-- RULE 0.5 and 0.7: the words that prove who an award is for and a full-tuition value are reader rules (keys only; COORD sets the values)
insert into pipeline.reader_rule_keys(field, rule_key, label, help, value_kind, min_items, unit, used_by, shown, sort, change_ref)
values
 ('all', 'scholarship_international_patterns', 'Scholarship: words that name international students',
  'A scholarship answer proves "international" or "both" only when its audience quote is printed on the page and matches one of these.',
  'regex_list', 0, 'patterns', 'security.scholarship_award_checks_v1', true, 610, 'CF-247 PR B'),
 ('all', 'scholarship_domestic_patterns', 'Scholarship: words that name domestic students',
  'A scholarship answer proves "domestic" only when its audience quote is printed on the page and matches one of these.',
  'regex_list', 0, 'patterns', 'security.scholarship_award_checks_v1', true, 611, 'CF-247 PR B'),
 ('all', 'scholarship_audience_negation_patterns', 'Scholarship: wording that excludes international students',
  'An audience quote that matches one of these never proves "international" or "both".',
  'regex_list', 0, 'patterns', 'security.scholarship_award_checks_v1', true, 612, 'CF-247 PR B'),
 ('all', 'scholarship_full_tuition_patterns', 'Scholarship: wording of a full-tuition value',
  'A "full_tuition" value is proven only when its quote is printed on the page and matches one of these.',
  'regex_list', 0, 'patterns', 'security.scholarship_award_checks_v1', true, 613, 'CF-247 PR B')
on conflict (field, rule_key) do nothing;

-- the award lane: model and prompt from data, sizes from settings; refused with a fixed reason when the registry and the active prompt disagree
create or replace function security.scholarship_award_lane_v1()
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
declare
  v_route jsonb := security.ai_route_v1('scholarship_extraction');
  v_model text := v_route->'models'->0->>'model_identifier';
  v_code text := v_route->'models'->0->>'code';
  v_active record;
begin
  -- the governed scholarship prompt (pipeline.scholarship_ai_prompts, the active version; a new wording is a new version there), never code
  select p.version, p.text into v_active from pipeline.scholarship_ai_prompts p where p.active order by p.version desc limit 1;
  if v_model is null or v_code is null then return jsonb_build_object('refused', 'AWARD_MODEL_NOT_ROUTED'); end if;
  if nullif(btrim(v_active.text), '') is null then return jsonb_build_object('refused', 'AWARD_PROMPT_NOT_ACTIVE'); end if;
  return jsonb_build_object('model', v_model, 'model_code', v_code, 'prompt', v_active.text,
    'prompt_sha256', encode(sha256(convert_to(v_active.text, 'UTF8')), 'hex'),
    'prompt_version', 'scholarship_ai_prompts:' || v_active.version, 'prompt_number', v_active.version,
    'max_tokens', security.pipeline_num_v1('scholarship.award_max_tokens', 3000)::int,
    'cap_usd', security.pipeline_num_v1('scholarship.award_cap_usd', 0.02));
end $fn$;
comment on function security.scholarship_award_lane_v1() is
  'CF-247 PR B: the scholarship award lane of a reader job (route scholarship_award_v1): the governed route''s first model and the active governed scholarship prompt (pipeline.scholarship_ai_prompts) with its SHA-256, and the G2 sizes.';
revoke all on function security.scholarship_award_lane_v1() from public;

-- one item's stored inputs: the scholarship's own stored page text (the latest page_text_v1 reading on the evidence's own sha) and its context
create or replace function security.scholarship_award_item_v1(p_evidence uuid)
returns jsonb language sql stable security definer set search_path = '' as $fn$
  select coalesce((
    select case
      when s.id is null then jsonb_build_object('refused', 'AWARD_NOT_A_SCHOLARSHIP_PAGE')
      when t.txt is null then jsonb_build_object('refused', 'AWARD_PAGE_TEXT_MISSING')
      else jsonb_build_object('scholarship_id', s.id, 'provider_id', s.provider_id,
        'provider', coalesce(p.display_name, btrim(split_part(p.canonical_name, ';', 1))), 'country', c.iso_alpha2,
        'currency', c.default_currency_code, 'scholarship', s.name,
        'parts', jsonb_build_array(jsonb_build_object('id', 'page', 'url', e.source_url, 'title', left(coalesce(t.title, ''), 300),
          'h1', left(coalesce(t.h1, ''), 300), 'text', left(t.txt, security.pipeline_num_v1('scholarship.award_page_chars', 14000)::int)))) end
      from pipeline.evidence_artifacts e
      left join scholarship.scholarships s on s.id = e.entity_id and e.evidence_type = 'scholarship_page'
      left join catalogue.providers p on p.id = s.provider_id
      left join ref.countries c on c.id = p.country_id
      left join lateral (select r.output->>'text' txt, r.output->>'title' title, r.output->'headings'->0->>'text' h1 from pipeline.reader_job_results r
                          where r.evidence_id = e.id and r.evidence_sha256 = e.content_hash and r.route = 'page_text_v1' and r.status = 'ok'
                            and nullif(btrim(r.output->>'text'), '') is not null order by r.recorded_at desc limit 1) t on true
     where e.id = p_evidence), jsonb_build_object('refused', 'AWARD_EVIDENCE_NOT_FOUND'))
$fn$;
comment on function security.scholarship_award_item_v1(uuid) is
  'CF-247 PR B: one scholarship page''s stored text and context for the award read (route scholarship_award_v1), or the reason it cannot be read.';
revoke all on function security.scholarship_award_item_v1(uuid) from public;

create or replace function security.scholarship_award_settings_v1(p_ids uuid[])
returns jsonb language sql stable security definer set search_path = '' as $fn$
  select jsonb_build_object('award_by_evidence', coalesce(jsonb_object_agg(x.id::text, security.scholarship_award_item_v1(x.id)), '{}'::jsonb))
    from (select distinct unnest(p_ids) id) x
$fn$;
comment on function security.scholarship_award_settings_v1(uuid[]) is
  'CF-247 PR B: the per-item stored inputs of one dispatched chunk of the award route (only that chunk''s pages travel with it).';
revoke all on function security.scholarship_award_settings_v1(uuid[]) from public;

-- the checks: every quote printed on the stored text; the word tests are reader rules (no word list here)
create or replace function security.scholarship_award_checks_v1(p_answer jsonb, p_text text, p_provider uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
declare
  v_flat text := lower(regexp_replace(normalize(coalesce(p_text, ''), NFKD), '[^a-zA-Z0-9]+', '', 'g'));
  v_intl text := security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'all', 'scholarship_international_patterns', null), 'alternation');
  v_dom text := security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'all', 'scholarship_domestic_patterns', null), 'alternation');
  v_neg text := security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'all', 'scholarship_audience_negation_patterns', null), 'alternation');
  v_full text := security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'all', 'scholarship_full_tuition_patterns', null), 'alternation');
  v_max text := security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'all', 'scholarship_maximum_patterns', null), 'alternation');
  -- the university's own award rules: the structured entries of its active scholarships mapping (scholarships.rules; the observer's keys, PR-C C9)
  v_map jsonb := security.d74_active_mapping_v1(p_provider, 'scholarships') #> '{scholarships,rules}';
  v jsonb := coalesce(p_answer->'value', '{}'::jsonb);
  v_kind text := coalesce(v->>'kind', 'not_stated');
  v_aud text := coalesce(p_answer->>'audience', 'not_stated');
  aq text := coalesce(p_answer->>'audience_quote', '');
  vq text := coalesce(v->>'quote', '');
  v_value_ok boolean;
  v_courses jsonb;
begin
  v_value_ok := security.scholarship_award_on_v1(vq, v_flat) and case v_kind
      when 'percentage' then jsonb_typeof(v->'percentage') = 'number' and security.scholarship_award_number_in_v1((v->>'percentage')::numeric, vq)
      when 'fixed_amount' then jsonb_typeof(v->'amount') = 'number' and security.scholarship_award_number_in_v1((v->>'amount')::numeric, vq)
      when 'tiers' then jsonb_typeof(v->'tiers') = 'array' and jsonb_array_length(v->'tiers') > 0
        and not exists (select from jsonb_array_elements(v->'tiers') t
                         where not exists (select from (values (t->'percentage'), (t->'amount')) n(x) where jsonb_typeof(n.x) = 'number')
                            or exists (select from (values (t->'percentage'), (t->'amount')) n(x)
                                        where jsonb_typeof(n.x) = 'number' and not security.scholarship_award_number_in_v1((n.x #>> '{}')::numeric, coalesce(p_text, ''))))
      else false end;
  select coalesce(jsonb_agg(c), '[]'::jsonb) into v_courses from jsonb_array_elements_text(case when jsonb_typeof(p_answer->'courses') = 'array' then p_answer->'courses' else '[]'::jsonb end) c
   where length(lower(regexp_replace(normalize(c, NFKD), '[^a-zA-Z0-9]+', '', 'g'))) >= 6
     and position(lower(regexp_replace(normalize(c, NFKD), '[^a-zA-Z0-9]+', '', 'g')) in v_flat) > 0;
  return jsonb_build_object(
    'contract', 'scholarship-award-v1',
    'name', coalesce(p_answer->>'name', '') <> '' and (position(lower(regexp_replace(normalize(p_answer->>'name', NFKD), '[^a-zA-Z0-9]+', '', 'g')) in v_flat) > 0
                                                      or security.scholarship_award_on_v1(p_answer->>'name_quote', v_flat)),
    'audience', v_aud <> 'not_stated' and security.scholarship_award_on_v1(aq, v_flat) and case
        when v_aud in ('international', 'both') then v_intl is not null and aq ~* v_intl and (v_neg is null or aq !~* v_neg)
        when v_aud = 'domestic' then v_dom is not null and aq ~* v_dom
        else false end,
    'offered', coalesce(p_answer->>'offered', 'not_stated') <> 'not_stated' and security.scholarship_award_on_v1(p_answer->>'offered_quote', v_flat),
    'value', case when v_kind = 'full_tuition' then security.scholarship_award_on_v1(vq, v_flat) and v_full is not null and vq ~* v_full else v_value_ok end,
    'value_is_maximum', v_kind in ('fixed_amount', 'percentage') and v_value_ok and v_max is not null and vq ~* v_max,
    'levels', jsonb_typeof(p_answer->'levels') = 'array' and jsonb_array_length(p_answer->'levels') > 0 and security.scholarship_award_on_v1(p_answer->>'levels_quote', v_flat),
    'courses_found', v_courses,
    'dates', (coalesce(p_answer->>'open_date', '') <> '' or coalesce(p_answer->>'close_date', '') <> '') and security.scholarship_award_on_v1(p_answer->>'dates_quote', v_flat),
    'value_mapping_rule', v_kind = 'fixed_amount' and v_value_ok and exists (
        select from jsonb_array_elements(case when jsonb_typeof(v_map) = 'array' then v_map else '[]'::jsonb end) r
         where nullif(r->>'amount_regex', '') is not null and nullif(r->>'currency', '') is not null
           and (nullif(r->>'component_label_regex', '') is null or vq ~* (r->>'component_label_regex'))
           and replace((regexp_match(vq, r->>'amount_regex', 'i'))[1], ',', '') ~ '^[0-9]+(\.[0-9]+)?$'
           and replace((regexp_match(vq, r->>'amount_regex', 'i'))[1], ',', '')::numeric = (v->>'amount')::numeric),
    'rules_set', jsonb_build_object('international', v_intl is not null, 'domestic', v_dom is not null, 'negation', v_neg is not null,
                                    'full_tuition', v_full is not null, 'maximum', v_max is not null,
                                    'mapping_rules', (select count(*) from jsonb_array_elements(case when jsonb_typeof(v_map) = 'array' then v_map else '[]'::jsonb end) r
                                                       where nullif(r->>'amount_regex', '') is not null)));
exception when invalid_regular_expression then
  return jsonb_build_object('contract', 'scholarship-award-v1', 'name', false, 'audience', false, 'offered', false, 'value', false, 'value_is_maximum', false,
                            'levels', false, 'courses_found', '[]'::jsonb, 'dates', false, 'value_mapping_rule', false, 'rule_error', 'invalid_regular_expression');
end $fn$;
comment on function security.scholarship_award_checks_v1(jsonb, text, uuid) is
  'CF-247 PR B: the checks of one scholarship award answer against its stored page text; every word test is a reader rule (all.scholarship_*), and a rule not set proves nothing.';
revoke all on function security.scholarship_award_checks_v1(jsonb, text, uuid) from public;

-- a quote is on the page when each of its parts ("..." may join parts) of at least 6 letters and digits is in the page's letters and digits
create or replace function security.scholarship_award_on_v1(p_quote text, p_flat text)
returns boolean language sql immutable set search_path = '' as $fn$
  select coalesce(bool_and(position(x in p_flat) > 0), false) and count(*) > 0
    from (select lower(regexp_replace(normalize(q, NFKD), '[^a-zA-Z0-9]+', '', 'g')) x
            from regexp_split_to_table(coalesce(p_quote, ''), '\s*(?:\.\.\.|…)\s*') q) y
   where length(x) >= 6  -- fixed: the same 6-character minimum as the edge checker
$fn$;
revoke all on function security.scholarship_award_on_v1(text, text) from public;

-- a number is in a quote when its digits are printed there as a whole number (thousands separators ignored)
create or replace function security.scholarship_award_number_in_v1(p_n numeric, p_quote text)
returns boolean language sql immutable set search_path = '' as $fn$
  select p_n is not null and exists (
    select from (values (trim(trailing '.' from trim(trailing '0' from p_n::text))), (round(p_n)::text)) d(s)
     where regexp_replace(regexp_replace(coalesce(p_quote, ''), '(\d),(?=\d{3}\M)', '\1', 'g'), '\s', '', 'g') ~ ('(^|[^0-9.])' || replace(d.s, '.', '\.') || '([^0-9]|$)'))
$fn$;
revoke all on function security.scholarship_award_number_in_v1(numeric, text) from public;

-- a result of the award route is recorded through the governed path (one queue row, then public.svc_scholarship_ai_record); never fails the result
create or replace function security.scholarship_award_record_v1(p_evidence uuid, p_status text, p_output jsonb, p_error text)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  v_item jsonb := security.scholarship_award_item_v1(p_evidence);
  v_lane jsonb := security.scholarship_award_lane_v1();
  v_queue bigint;
  v_answer jsonb := p_output->'answer';
  v_checks jsonb;
  v_text text;
  v_verdict text;
  e record;
begin
  if v_item ? 'refused' or v_lane ? 'refused' then return jsonb_build_object('ok', false, 'reason', coalesce(v_item->>'refused', v_lane->>'refused')); end if;
  select a.id, a.source_url, a.storage_path, a.content_hash into e from pipeline.evidence_artifacts a where a.id = p_evidence;
  insert into pipeline.scholarship_ai_queue(model_code, prompt_version, run_kind, scholarship_id, provider_id, url, state, attempts, storage_path, step)
  values (v_lane->>'model_code', (v_lane->>'prompt_number')::int, 'reread', (v_item->>'scholarship_id')::uuid, (v_item->>'provider_id')::uuid, e.source_url,
          'leased', 1, e.storage_path, 1)
  returning id into v_queue;
  -- the answer contract (the version 3 answer's required top-level keys, as the gateway's strict schema asks): an answer missing one is a failed read,
  -- never applied, so a partial answer can never change an admitted award
  if p_status = 'ok' and jsonb_typeof(v_answer) = 'object' and not (v_answer ?& array['is_scholarship', 'single_scholarship', 'name', 'name_quote', 'audience',
      'audience_quote', 'offered', 'offered_quote', 'value', 'levels', 'levels_quote', 'courses', 'open_date', 'close_date', 'dates_quote']) then
    p_status := 'failed'; p_error := 'AWARD_ANSWER_INCOMPLETE';
  end if;
  if p_status <> 'ok' or jsonb_typeof(v_answer) <> 'object' then
    return public.svc_scholarship_ai_record(v_queue, null, null, null, coalesce((p_output->>'cost')::numeric, 0), null, null, null,
      left('scholarship_award_v1: ' || coalesce(p_error, 'no answer'), 400), e.storage_path, e.content_hash, e.source_url, null, false);
  end if;
  v_text := concat_ws(' ', v_item->'parts'->0->>'title', v_item->'parts'->0->>'h1', v_item->'parts'->0->>'text');
  v_checks := security.scholarship_award_checks_v1(v_answer, v_text, (v_item->>'provider_id')::uuid)
              || jsonb_build_object('lane', p_output->>'lane', 'prompt_sha256', p_output->>'prompt_sha256', 'reader', 'scholarship_award_v1');
  v_verdict := case when not coalesce((v_answer->>'is_scholarship')::boolean, false) then 'not_scholarship'
                    when not coalesce((v_answer->>'single_scholarship')::boolean, false) then 'listing'
                    when not coalesce((v_checks->>'name')::boolean, false) then 'unproven' else 'scholarship' end;
  return public.svc_scholarship_ai_record(v_queue, v_answer, v_checks, v_verdict, coalesce((p_output->>'cost')::numeric, 0),
    nullif(p_output->>'tokens_in', '')::int, nullif(p_output->>'tokens_out', '')::int, null, null, e.storage_path, e.content_hash, e.source_url, null, false);
end $fn$;
comment on function security.scholarship_award_record_v1(uuid, text, jsonb, text) is
  'CF-247 PR B: records one scholarship award read through the governed path (scholarship_ai_queue row, then public.svc_scholarship_ai_record) with checks from reader rules.';
revoke all on function security.scholarship_award_record_v1(uuid, text, jsonb, text) from public;

create or replace function security.scholarship_award_result_tg()
returns trigger language plpgsql security definer set search_path = '' as $fn$
declare r jsonb;
begin
  if new.route = 'scholarship_award_v1' then
    begin
      r := security.scholarship_award_record_v1(new.evidence_id, new.status, new.output, new.error);
    exception when others then
      insert into pipeline.admin_control_events(area, action, target, detail)
      values ('scholarships', 'scholarship_award_record_failed', 'evidence:' || new.evidence_id,
              jsonb_build_object('job_id', new.job_id, 'error', left(sqlerrm, 300), 'reverse', 'none needed: nothing was recorded'));
    end;
  end if;
  return new;
end $fn$;
comment on function security.scholarship_award_result_tg() is
  'CF-247 PR B: records each scholarship_award_v1 result as it arrives (no scheduled job); a failure is logged and never fails the result.';
create trigger scholarship_award_result_tg after insert on pipeline.reader_job_results
  for each row when (new.route = 'scholarship_award_v1') execute function security.scholarship_award_result_tg();

-- the existing routes accept scholarship_award_v1 (each change found exactly once, on the md5-checked live body)
do $do$
declare
  v_def text; v_n int;
  edits jsonb := jsonb_build_array(
    jsonb_build_object('fn', 'public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])', 'md5', 'd4ee47ea789137fe063fc423fce383ce', 'pairs', jsonb_build_array(
      jsonb_build_array('''description_summary_v1'', ''page_text_v1'') then raise exception', '''description_summary_v1'', ''page_text_v1'', ''scholarship_award_v1'') then raise exception'),
      jsonb_build_array('  v_ver := coalesce(nullif(btrim(p_reader_version), ''''), replace(p_route, ''_'', ''-''))',
        '  -- CF-247 PR B: the award lane (model from the governed route, prompt the active governed scholarship prompt); each chunk carries only its own pages'' text
  if p_route = ''scholarship_award_v1'' then
    if security.scholarship_award_lane_v1() ? ''refused'' then
      raise exception ''INVALID_INPUT: %'', security.scholarship_award_lane_v1()->>''refused'' using errcode = ''22023'';
    end if;
    v_settings := v_settings || jsonb_build_object(''award'', security.scholarship_award_lane_v1());
  end if;
  v_ver := coalesce(nullif(btrim(p_reader_version), ''''), replace(p_route, ''_'', ''-''))'),
      jsonb_build_array('v_max := security.pipeline_num_v1(''cloudflare_reader.job_items_max'', 2000)::int;',
        'v_max := case when p_route = ''scholarship_award_v1'' then security.pipeline_num_v1(''scholarship.award_items_per_job'', 100)::int
                else security.pipeline_num_v1(''cloudflare_reader.job_items_max'', 2000)::int end;  -- CF-247 PR B'),
      jsonb_build_array('''settings'', v_settings, ''reader_version'', v_ver, ''requested_by'', ''ondemand-submit''',
        '''settings'', case when p_route = ''scholarship_award_v1'' then v_settings || security.scholarship_award_settings_v1(v_chunk) else v_settings end, ''reader_version'', v_ver, ''requested_by'', ''ondemand-submit''')
    )),
    jsonb_build_object('fn', 'security.reader_job_open_v2(uuid,text,integer,text,text,text,text)', 'md5', '37091dd60dfcf40132a76cf25d5fd1e8', 'pairs', jsonb_build_array(
      jsonb_build_array('''description_summary_v1'', ''page_text_v1'') then ''HELD:UNKNOWN_ROUTE''', '''description_summary_v1'', ''page_text_v1'', ''scholarship_award_v1'') then ''HELD:UNKNOWN_ROUTE'''))),
    jsonb_build_object('fn', 'pipeline.reader_route_domains_v1(text,text)', 'md5', 'e23b9b62bda2caf7ee71456d4eb20bcb', 'pairs', jsonb_build_array(
      jsonb_build_array('    when ''description_summary_v1'' then array[''descriptions'']', '    when ''description_summary_v1'' then array[''descriptions'']
    when ''scholarship_award_v1'' then array[''scholarships'']  -- CF-247 PR B'))));
  ed jsonb; pr jsonb;
begin
  for ed in select * from jsonb_array_elements(edits) loop
    if (select md5(prosrc) from pg_proc where oid = (ed->>'fn')::regprocedure) <> ed->>'md5' then
      raise exception 'PR B: % is not the expected live body', ed->>'fn';
    end if;
    v_def := pg_get_functiondef((ed->>'fn')::regprocedure);
    for pr in select * from jsonb_array_elements(ed->'pairs') loop
      v_n := (length(v_def) - length(replace(v_def, pr->>0, ''))) / length(pr->>0);
      if v_n <> 1 then raise exception 'PR B: an edit of % is found % times, not once', ed->>'fn', v_n; end if;
      v_def := replace(v_def, pr->>0, pr->>1);
    end loop;
    execute v_def;
    if position('scholarship_award_v1' in (select prosrc from pg_proc where oid = (ed->>'fn')::regprocedure)) = 0 then
      raise exception 'PR B: % did not take the route', ed->>'fn';
    end if;
  end loop;
end
$do$;
