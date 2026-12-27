-- CF-247 s2212 Layer4-DelegatedDecision, scholarships part (COORD-S1 release 289 §1, 27 Dec 2026 11:04 AEDT; release 263 §1; name approved by COORD-S1
-- under the Platform Admin's 26 Dec 2026 22:44 delegation, recorded in V743-DECISION-AUTHORITY.md). Generic engine; no university, scholarship, course,
-- address, rate, country or quote in this file.
-- The scholarship deciding functions (public.admin_scholarship_links_decide, public.admin_scholarship_edit) need a signed-in person, and COORD-S1 does not
-- sign in as the Platform Admin. This adds the delegated route for three scholarship decisions, with release 263 §1's contract:
--   * security.delegated_scholarship_decide_v1(kind, items, reason, delegation): kind
--       scope          all, filter or none, recorded in pipeline.scholarship_scope_decisions (decided_by null, never the Platform Admin's id) with the
--                      reason and the evidence, then the existing apply (security.scholarship_scope_apply_v1), exactly as the screen does;
--       country_limit  the scholarship's countries (scholarship.scholarships.nationalities, codes of ref.nationality_terms), only with a verbatim quote
--                      found on the named stored copy that prints every country by a name or term held for its code (release 293 §2 (a)); the field is then held by a lock with no person (set_by null) so the nationality reader does not
--                      overwrite it; a lock set by a person refuses the item;
--       course_tier    one of the award's own stored tiers (scholarship.award_tiers, a percentage tier) assigned to one mapped course, only with that
--                      course's quote: the quote names the course (its exact title or its CRICOS code; not a longer title of another course of
--                      the university, release 293 §2 (b)) and prints the tier's rate and no other stored rate of the award (release 293 §2 (c)); then the course's
--                      saving is worked out again (scholarship.refresh_course_financial_calculation).
--     Contract for every kind: the actor is stored as "COORD-S1 (delegated)" with the delegation named by the caller, never as the Platform Admin; a rule
--     number 1 to 5, a stored evidence copy (open, with its file and sha-256, on the university's own site) and a reason on every item; a quote is checked
--     on the newest page_text_v1 reading of the same bytes (whitespace read as one space); one call decides items of one kind at one university, at most
--     layer4.delegated_decision_max items, each item checked and written on its own (a refused item writes nothing and is named); a person's manual lock
--     refuses the item; the write fence is honoured (an item it holds is refused, named); one receipt an item (admin_control_events, area scholarships,
--     action delegated_decision) with the state before and after, and its reverse;
--   * security.delegated_scholarship_reverse_v1(receipt, reason, delegation): puts back the state the receipt holds (decision row, candidates and mappings;
--     countries and their lock; tier assignment), refuses a receipt already reversed or one a later delegated decision on the same scholarship and kind
--     has overtaken, and writes its own receipt (action delegated_decision_reverse);
--   * a G2 switch layer4.delegated_decision_on (default 1) turns the route and its reverse off at once; layer4.delegated_decision_max limits items a call.
-- 2. scholarship.refresh_course_financial_calculation (live md5 a8c4695e), one exact replacement found exactly once: where an award has several stored
--    rates (two or more tiers with a percentage or an amount) and none is assigned to the course, no saving is worked out from it; the row is
--    award_not_structured with the reason named. One amount is never worked out from another. Rows already calculated change only when they are worked
--    out again (no row is refreshed by this file).
-- Service only. G3 untouched (no consumer object; the routes write the rows the consumers already read, through the existing writers). Nothing dropped or
-- deleted by this file. Two new settings; no table or job. No temporary objects created here. Spend: none. First use is COORD-S1's, after S1-Acceptance.
-- Replaces: scholarship.refresh_course_financial_calculation body (md5 a8c4695e; same signature)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2212-layer4-delegated-scholarship-decisions-contract.spec.mjs; rolled-back database test supabase/tests/s2212_layer4_delegated_scholarship_decisions.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new definitions

do $pre$
begin
  if md5(pg_get_functiondef('scholarship.refresh_course_financial_calculation(uuid)'::regprocedure)) <> 'a8c4695e999067a55dccc2aad4fba1da' then
    raise exception 's2212 pre-check: the live savings calculation is not the body this replaces'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'layer4.delegated_decision_on', 'Layer 4 delegated decisions (COORD-S1): on',
        '1: COORD-S1 may record Layer 4 decisions on the delegated route (stored as "COORD-S1 (delegated)", never as the Platform Admin), and reverse them. 0: the route and its reverse refuse at once. Changed by the Platform Admin or COORD-S1, with a reason.',
        'number', '1'::jsonb, 0, 1, 'switch', 3997, 'CF-247 s2212 Layer4-DelegatedDecision (COORD-S1 release 263 §1, release 289 §1)',
        'Governance', 'security.delegated_scholarship_decide_v1, security.delegated_scholarship_reverse_v1 (s2212)')
on conflict (toolset_key, key) do nothing;
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'layer4.delegated_decision_max', 'Layer 4 delegated decisions: most items in one call',
        'One call on the delegated route decides at most this many items (of one kind, at one university); each item is still checked on its own.',
        'number', '20'::jsonb, 1, 200, 'items', 3998, 'CF-247 s2212 Layer4-DelegatedDecision (COORD-S1 release 263 §1, release 289 §1)',
        'Governance', 'security.delegated_scholarship_decide_v1 (s2212)')
on conflict (toolset_key, key) do nothing;

-- a quote checked on the stored copy: the newest page_text_v1 reading of the same bytes holds it (whitespace read as one space); null when it does
create or replace function security.delegated_quote_problem_v1(p_evidence uuid, p_quote text, p_provider uuid)
returns text
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare ev pipeline.evidence_artifacts; v_text text; v_q text := btrim(regexp_replace(coalesce(p_quote, ''), '\s+', ' ', 'g'));
begin
  select * into ev from pipeline.evidence_artifacts e where e.id = p_evidence;
  if ev.id is null or ev.valid_to is not null or coalesce(ev.storage_path, '') = '' or coalesce(ev.content_hash, '') !~ '^[0-9a-f]{64}$' then
    return 'COPY_NOT_HELD'; end if;
  if security.provider_page_host_v1(p_provider, ev.source_url) is distinct from 'own' then return 'COPY_NOT_OWN_SITE'; end if;
  if p_quote is null then return null; end if;  -- no quote asked of this item
  if length(v_q) < 8 then return 'QUOTE_TOO_SHORT'; end if;  -- fixed: a quote shorter than a few words proves nothing
  select r.output ->> 'text' into v_text from pipeline.reader_job_results r
   where r.evidence_id = ev.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = ev.content_hash
   order by r.recorded_at desc limit 1;
  if v_text is null then return 'COPY_NOT_READ'; end if;
  if position(v_q in regexp_replace(v_text, '\s+', ' ', 'g')) = 0 then return 'QUOTE_NOT_ON_COPY'; end if;
  return null;
end $function$;
comment on function security.delegated_quote_problem_v1(uuid, text, uuid) is 'CF-247 s2212: the problem with a delegated decision''s stored copy and quote (held, own site, quote on the newest page_text_v1 reading of the same bytes), or null.';
revoke all on function security.delegated_quote_problem_v1(uuid, text, uuid) from public, anon, authenticated;

create or replace function security.delegated_scholarship_decide_v1(p_kind text, p_items jsonb, p_reason text, p_delegation text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_actor constant text := 'COORD-S1 (delegated)';
  v_max int := greatest(1, security.pipeline_num_v1('layer4.delegated_decision_max', 20)::int);
  it jsonb; s scholarship.scholarships; v_out jsonb := '[]'::jsonb; v_provider uuid; v_rule int; v_ev uuid; v_quote text; v_problem text;
  v_before jsonb; v_after jsonb; v_res jsonb; v_receipt bigint; v_dec text; v_filter jsonb; v_codes text[]; v_lock pipeline.manual_locks;
  v_course uuid; v_tier scholarship.award_tiers; v_map scholarship.course_mappings; v_title text; v_code text; v_pct text; v_at int; v_n int;
  v_done int := 0; v_refused int := 0; v_missing text; v_bycode boolean; v_rates int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if security.pipeline_num_v1('layer4.delegated_decision_on', 1) < 1 then raise exception 'DELEGATED_ROUTE_OFF: the delegated decision route is switched off' using errcode = '22023'; end if;
  if p_kind is null or p_kind not in ('scope', 'country_limit', 'course_tier') then raise exception 'INVALID_INPUT: kind is scope, country_limit or course_tier' using errcode = '22023'; end if;
  if coalesce(btrim(p_reason), '') = '' or coalesce(btrim(p_delegation), '') = '' then raise exception 'INVALID_INPUT: give a reason and the delegation' using errcode = '22023'; end if;
  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) = 0 then raise exception 'INVALID_INPUT: give the items as a list' using errcode = '22023'; end if;
  if jsonb_array_length(p_items) > v_max then raise exception 'INVALID_INPUT: at most % items in one call (layer4.delegated_decision_max)', v_max using errcode = '22023'; end if;
  -- one university a call
  select min(x.provider_id::text)::uuid, count(distinct x.provider_id), count(*) filter (where x.id is null) into v_provider, v_n, v_at
    from jsonb_array_elements(p_items) e(j) left join scholarship.scholarships x on x.id::text = e.j->>'scholarship_id';
  if v_at > 0 then raise exception 'INVALID_INPUT: an item names no scholarship held' using errcode = '22023'; end if;
  if v_n <> 1 then raise exception 'INVALID_INPUT: one call decides items of one university' using errcode = '22023'; end if;

  for it in select j from jsonb_array_elements(p_items) e(j) loop
    begin
      select * into strict s from scholarship.scholarships x where x.id = (it->>'scholarship_id')::uuid for update;
      v_rule := case when coalesce(it->>'rule', '') ~ '^[1-5]$' then (it->>'rule')::int end;
      if v_rule is null then raise exception 'INVALID_INPUT: rule number 1 to 5' using errcode = '22023'; end if;
      v_ev := case when coalesce(it->>'evidence_id', '') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then (it->>'evidence_id')::uuid end;
      if v_ev is null then raise exception 'INVALID_INPUT: name the stored evidence copy' using errcode = '22023'; end if;
      v_quote := nullif(btrim(regexp_replace(coalesce(it->>'quote', ''), '\s+', ' ', 'g')), '');
      v_before := null; v_after := null; v_res := null;

      if p_kind = 'scope' then
        v_dec := it->>'decision'; v_filter := coalesce(it->'filter', '{}'::jsonb);
        if v_dec is null or v_dec not in ('all', 'filter', 'none') then raise exception 'INVALID_INPUT: decision is all, filter or none' using errcode = '22023'; end if;
        if v_dec = 'filter' and jsonb_array_length(coalesce(v_filter->'levels', '[]'::jsonb)) = 0 and jsonb_array_length(coalesce(v_filter->'fields', '[]'::jsonb)) = 0
           and nullif(btrim(coalesce(v_filter->>'title', '')), '') is null and jsonb_array_length(coalesce(v_filter->'courses', '[]'::jsonb)) = 0 then
          raise exception 'INVALID_INPUT: a filter names at least one study level, field, title word or course' using errcode = '22023'; end if;
        if v_dec in ('all', 'filter') and v_quote is null then raise exception 'INVALID_INPUT: an approval needs its verbatim quote' using errcode = '22023'; end if;
        v_problem := security.delegated_quote_problem_v1(v_ev, v_quote, s.provider_id);
        if v_problem is not null then raise exception 'REFUSED: %', v_problem using errcode = '22023'; end if;
        if exists (select 1 from pipeline.manual_locks l where l.entity = 'scholarship' and l.entity_id = s.id and l.field in ('scope', 'course_links', 'all')) then
          raise exception 'REFUSED: MANUAL_LOCK (the scholarship''s course links are held by a person)' using errcode = '22023'; end if;
        v_before := jsonb_build_object(
          'decision', (select to_jsonb(d) from pipeline.scholarship_scope_decisions d where d.scholarship_id = s.id),
          'candidates', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'status', c.status) order by c.id) from scholarship.course_mapping_candidates c where c.scholarship_id = s.id), '[]'::jsonb),
          'mappings', coalesce((select jsonb_agg(to_jsonb(m) order by m.id) from scholarship.course_mappings m where m.scholarship_id = s.id), '[]'::jsonb));
        insert into pipeline.scholarship_scope_decisions(scholarship_id, decision, filter, reason, decided_by, decided_at)
        values (s.id, v_dec, case when v_dec = 'filter' then v_filter else '{}'::jsonb end, left(v_actor || ': ' || btrim(p_reason), 1000), null, now())
        on conflict (scholarship_id) do update set decision = excluded.decision, filter = excluded.filter, reason = excluded.reason,
               decided_by = null, decided_at = now();
        v_res := security.scholarship_scope_apply_v1(s.id, null);
        v_after := jsonb_build_object('decision', (select to_jsonb(d) from pipeline.scholarship_scope_decisions d where d.scholarship_id = s.id), 'apply', v_res,
          'mappings', (select count(*) from scholarship.course_mappings m where m.scholarship_id = s.id));

      elsif p_kind = 'country_limit' then
        if jsonb_typeof(it->'countries') is distinct from 'array' or jsonb_array_length(it->'countries') = 0 then
          raise exception 'INVALID_INPUT: give the list of countries' using errcode = '22023'; end if;
        if exists (select 1 from jsonb_array_elements_text(it->'countries') c where not exists (select 1 from ref.nationality_terms t where t.code = upper(btrim(c)))) then
          raise exception 'INVALID_INPUT: a country code is not in ref.nationality_terms' using errcode = '22023'; end if;
        if v_quote is null then raise exception 'INVALID_INPUT: a country limit needs its verbatim quote' using errcode = '22023'; end if;
        v_problem := security.delegated_quote_problem_v1(v_ev, v_quote, s.provider_id);
        if v_problem is not null then raise exception 'REFUSED: %', v_problem using errcode = '22023'; end if;
        select * into v_lock from pipeline.manual_locks l where l.entity = 'scholarship' and l.entity_id = s.id and l.field = 'nationalities';
        if v_lock.entity is not null and v_lock.set_by is not null then raise exception 'REFUSED: MANUAL_LOCK (the countries are held by a person)' using errcode = '22023'; end if;
        if exists (select 1 from pipeline.manual_locks l where l.entity = 'scholarship' and l.entity_id = s.id and l.field = 'all') then
          raise exception 'REFUSED: MANUAL_LOCK (the scholarship is held by a person)' using errcode = '22023'; end if;
        v_codes := (select array_agg(distinct upper(btrim(c)) order by upper(btrim(c))) from jsonb_array_elements_text(it->'countries') c);
        -- release 293 §2 (a): the quote prints every country being recorded, by a name or term already held for its code (ref.nationality_terms
        -- names or demonyms, whole words); the item is refused naming each country it does not print
        select string_agg(u.c, ', ' order by u.c) into v_missing from unnest(v_codes) u(c)
         where not exists (select 1 from ref.nationality_terms t, regexp_split_to_table(coalesce(t.names, '') || '|' || coalesce(t.demonyms, ''), '\|') term
                            where t.code = u.c and btrim(term) <> ''
                              and lower(v_quote) ~ ('(^|[^[:alnum:]])' || regexp_replace(lower(btrim(term)), '([.^$*+?()\[\]{}|\\-])', '\\\1', 'g') || '($|[^[:alnum:]])'));
        if v_missing is not null then raise exception 'REFUSED: QUOTE_DOES_NOT_NAME_COUNTRY %', v_missing using errcode = '22023'; end if;
        v_before := jsonb_build_object('nationalities', to_jsonb(s.nationalities), 'lock', case when v_lock.entity is null then null else to_jsonb(v_lock) end);
        perform set_config('cf.manual_edit', 'on', true);  -- the field's own delegated lock (no person) is replaced, as the decision intends
        update scholarship.scholarships x set nationalities = v_codes, updated_at = now() where x.id = s.id;
        get diagnostics v_n = row_count;
        perform set_config('cf.manual_edit', '', true);
        if v_n <> 1 or (select x.nationalities from scholarship.scholarships x where x.id = s.id) is distinct from v_codes then
          raise exception 'REFUSED: WRITE_FENCED (another owner holds the scholarship now)' using errcode = '22023'; end if;
        perform security.manual_lock_set('scholarship', s.id, 'nationalities', 'value');  -- set_by is no person, so the nationality reader keeps it
        v_after := jsonb_build_object('nationalities', to_jsonb(v_codes));

      else  -- course_tier
        v_course := case when coalesce(it->>'course_id', '') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then (it->>'course_id')::uuid end;
        select * into v_tier from scholarship.award_tiers t where t.id::text = it->>'tier_id' and t.scholarship_id = s.id;
        if v_tier.id is null then raise exception 'INVALID_INPUT: the tier is not one of this award''s stored tiers' using errcode = '22023'; end if;
        if v_tier.percentage is null then raise exception 'INVALID_INPUT: only a tier with a stored percentage is assigned to a course' using errcode = '22023'; end if;
        select * into v_map from scholarship.course_mappings m where m.scholarship_id = s.id and m.course_id = v_course and m.mapping_state = 'mapped' for update;
        if v_map.id is null then raise exception 'INVALID_INPUT: the course is not mapped to this award' using errcode = '22023'; end if;
        if v_quote is null then raise exception 'INVALID_INPUT: a rate by course needs that course''s quote' using errcode = '22023'; end if;
        v_problem := security.delegated_quote_problem_v1(v_ev, v_quote, s.provider_id);
        if v_problem is not null then raise exception 'REFUSED: %', v_problem using errcode = '22023'; end if;
        -- the quote names this course (its exact title, not inside a longer word, or one of its CRICOS codes) and prints this tier's rate
        select lower(btrim(regexp_replace(c.canonical_title, '\s+', ' ', 'g'))) into v_title from catalogue.courses c where c.id = v_course;
        v_at := position(v_title in lower(v_quote));
        -- fixed: a title shorter than 8 characters names no course
        v_bycode := exists (select 1 from catalogue.course_registrations cr where cr.course_id = v_course and lower(cr.scheme) = 'cricos'
                             and v_quote ~ ('(^|[^0-9A-Za-z])' || upper(btrim(cr.registration_code)) || '($|[^0-9A-Za-z])'));
        if not ((length(coalesce(v_title, '')) >= 8 and v_at > 0 and substr(lower(v_quote), v_at + length(v_title), 1) !~ '[[:alnum:]]') or v_bycode) then
          raise exception 'REFUSED: QUOTE_DOES_NOT_NAME_THE_COURSE' using errcode = '22023'; end if;
        -- release 293 §2 (b): a longer title is not the shorter one. When another active course of the same university has a title that contains this
        -- one and the quote prints that longer title, the item is refused; a CRICOS code of this course in the quote still settles it
        if not v_bycode and exists (select 1 from catalogue.courses o
                                      where o.provider_id = s.provider_id and o.id <> v_course and o.lifecycle_status = 'active'
                                        and length(lower(btrim(regexp_replace(o.canonical_title, '\s+', ' ', 'g')))) > length(v_title)
                                        and position(v_title in lower(btrim(regexp_replace(o.canonical_title, '\s+', ' ', 'g')))) > 0
                                        and position(lower(btrim(regexp_replace(o.canonical_title, '\s+', ' ', 'g'))) in lower(v_quote)) > 0) then
          raise exception 'REFUSED: QUOTE_NAMES_A_LONGER_TITLE (another course of the university whose title contains this one)' using errcode = '22023'; end if;
        v_pct := trim_scale(v_tier.percentage)::text;
        if v_quote !~* ('(^|[^0-9.])' || replace(v_pct, '.', '\.') || '(\.0+)?\s*(%|per\s*cent)') then
          raise exception 'REFUSED: QUOTE_DOES_NOT_PRINT_THE_RATE' using errcode = '22023'; end if;
        -- release 293 §2 (c): a quote that prints more than one of the award's stored rates (percentages, or amounts with or without thousands
        -- separators) is refused: it does not say which rate is this course's
        select count(distinct coalesce(trim_scale(t.percentage)::text || '%', trim_scale(t.amount)::text)) into v_rates
          from scholarship.award_tiers t
         where t.scholarship_id = s.id
           and ((t.percentage is not null and v_quote ~* ('(^|[^0-9.])' || replace(trim_scale(t.percentage)::text, '.', '\.') || '(\.0+)?\s*(%|per\s*cent)'))
             or (t.percentage is null and t.amount is not null
                 and regexp_replace(regexp_replace(v_quote, '([0-9]),([0-9]{3})', '\1\2', 'g'), '([0-9]),([0-9]{3})', '\1\2', 'g')
                     ~ ('(^|[^0-9.])' || replace(trim_scale(t.amount)::text, '.', '\.') || '(\.0+)?($|[^0-9])')));
        if v_rates > 1 then raise exception 'REFUSED: QUOTE_PRINTS_SEVERAL_RATES (% of the award''s stored rates)', v_rates using errcode = '22023'; end if;
        if exists (select 1 from pipeline.manual_locks l where (l.entity = 'scholarship' and l.entity_id = s.id and l.field in ('tiers', 'all'))
                     or (l.entity = 'course' and l.entity_id = v_course and l.field in ('scholarships', 'all'))) then
          raise exception 'REFUSED: MANUAL_LOCK (the award''s rates or the course are held by a person)' using errcode = '22023'; end if;
        v_before := jsonb_build_object('assignment', (select to_jsonb(a) from scholarship.course_tier_assignments a where a.mapping_id = v_map.id),
          'calculation', (select jsonb_build_object('status', f.calculation_status, 'pct', f.award_percentage, 'saving', f.scholarship_saving_amount) from scholarship.course_financial_calculations f where f.mapping_id = v_map.id));
        insert into scholarship.course_tier_assignments (mapping_id, scholarship_id, course_id, tier_id, basis, evidence_id, change_ref)
        values (v_map.id, s.id, v_course, v_tier.id, 'tier_names_course', v_ev, 'CF-247 s2212 delegated')
        on conflict (mapping_id) do update set tier_id = excluded.tier_id, basis = excluded.basis, evidence_id = excluded.evidence_id,
               change_ref = excluded.change_ref, assigned_at = now();
        v_res := (select jsonb_build_object('status', r.calculation_status, 'pct', r.award_percentage, 'saving', r.scholarship_saving_amount, 'reason', r.calculation_reason)
                    from scholarship.refresh_course_financial_calculation(v_map.id) r);
        v_after := jsonb_build_object('assignment', (select to_jsonb(a) from scholarship.course_tier_assignments a where a.mapping_id = v_map.id), 'calculation', v_res);
      end if;

      insert into pipeline.admin_control_events (area, action, target, detail)
      values ('scholarships', 'delegated_decision', s.id::text,
              jsonb_build_object('kind', p_kind, 'scholarship_id', s.id, 'provider_id', s.provider_id, 'actor', v_actor, 'delegation', left(btrim(p_delegation), 500),
                                 'rule', v_rule, 'evidence_id', v_ev, 'quote', v_quote, 'reason', left(btrim(p_reason), 1000), 'item', it,
                                 'before', v_before, 'after', v_after, 'by', 'CF-247 s2212 Layer4-DelegatedDecision',
                                 'reverse', 'security.delegated_scholarship_reverse_v1(<this receipt>, reason, delegation)'))
      returning id into v_receipt;
      v_out := v_out || jsonb_build_object('scholarship_id', s.id, 'outcome', 'decided', 'receipt', v_receipt, 'after', v_after);
      v_done := v_done + 1;
    exception when sqlstate '22023' or no_data_found or invalid_text_representation then
      v_out := v_out || jsonb_build_object('scholarship_id', it->>'scholarship_id', 'outcome', 'refused', 'reason', sqlerrm);
      v_refused := v_refused + 1;
    end;
  end loop;
  return jsonb_build_object('kind', p_kind, 'actor', v_actor, 'decided', v_done, 'refused', v_refused, 'items', v_out);
end $function$;
comment on function security.delegated_scholarship_decide_v1(text, jsonb, text, text) is 'CF-247 s2212 Layer4-DelegatedDecision (release 263 §1, release 289 §1): COORD-S1''s delegated scholarship decisions (scope, country_limit, course_tier), stored as "COORD-S1 (delegated)", one receipt and one reverse an item. Service only.';
revoke all on function security.delegated_scholarship_decide_v1(text, jsonb, text, text) from public, anon, authenticated;
grant execute on function security.delegated_scholarship_decide_v1(text, jsonb, text, text) to service_role;

create or replace function security.delegated_scholarship_reverse_v1(p_receipt bigint, p_reason text, p_delegation text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_actor constant text := 'COORD-S1 (delegated)';
  r pipeline.admin_control_events; d jsonb; v_s uuid; v_kind text; v_id bigint; v_map uuid; v_res jsonb; m jsonb; v_n int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if security.pipeline_num_v1('layer4.delegated_decision_on', 1) < 1 then raise exception 'DELEGATED_ROUTE_OFF: the delegated decision route is switched off' using errcode = '22023'; end if;
  if coalesce(btrim(p_reason), '') = '' or coalesce(btrim(p_delegation), '') = '' then raise exception 'INVALID_INPUT: give a reason and the delegation' using errcode = '22023'; end if;
  select * into r from pipeline.admin_control_events e where e.id = p_receipt and e.area = 'scholarships' and e.action = 'delegated_decision';
  if r.id is null then raise exception 'INVALID_INPUT: no delegated decision receipt %', p_receipt using errcode = '22023'; end if;
  d := r.detail; v_s := (d->>'scholarship_id')::uuid; v_kind := d->>'kind';
  if exists (select 1 from pipeline.admin_control_events e where e.area = 'scholarships' and e.action = 'delegated_decision_reverse' and e.detail->>'reverses' = p_receipt::text) then
    raise exception 'REFUSED: ALREADY_REVERSED' using errcode = '22023'; end if;
  if exists (select 1 from pipeline.admin_control_events e where e.area = 'scholarships' and e.action = 'delegated_decision' and e.id > p_receipt
               and e.target = r.target and e.detail->>'kind' = v_kind
               and (v_kind <> 'course_tier' or e.detail#>>'{item,course_id}' = d#>>'{item,course_id}')) then
    raise exception 'REFUSED: STALE (a later delegated decision on the same scholarship and kind stands; reverse that one first)' using errcode = '22023'; end if;
  perform 1 from scholarship.scholarships x where x.id = v_s for update;

  if v_kind = 'scope' then
    if d#>'{before,decision}' is null or jsonb_typeof(d#>'{before,decision}') = 'null' then
      delete from pipeline.scholarship_scope_decisions x where x.scholarship_id = v_s;
    else
      insert into pipeline.scholarship_scope_decisions select (jsonb_populate_record(null::pipeline.scholarship_scope_decisions, d#>'{before,decision}')).*
      on conflict (scholarship_id) do update set decision = excluded.decision, filter = excluded.filter, reason = excluded.reason, decided_by = excluded.decided_by,
             decided_at = excluded.decided_at, accepted = excluded.accepted, rejected = excluded.rejected, last_applied_at = excluded.last_applied_at;
    end if;
    update scholarship.course_mapping_candidates c set status = b.status, updated_at = now()
      from jsonb_to_recordset(coalesce(d#>'{before,candidates}', '[]'::jsonb)) b(id uuid, status text)
     where c.id = b.id and c.status is distinct from b.status;
    -- mappings the decision added go; mappings it took away come back as they were (their savings are worked out again)
    delete from scholarship.course_mappings x where x.scholarship_id = v_s
       and not exists (select 1 from jsonb_array_elements(coalesce(d#>'{before,mappings}', '[]'::jsonb)) b where (b->>'id')::uuid = x.id)
       and not exists (select 1 from scholarship.course_tier_assignments a where a.mapping_id = x.id);
    for m in select b from jsonb_array_elements(coalesce(d#>'{before,mappings}', '[]'::jsonb)) b
              where not exists (select 1 from scholarship.course_mappings x where x.id = (b->>'id')::uuid) loop
      insert into scholarship.course_mappings select (jsonb_populate_record(null::scholarship.course_mappings, m)).* on conflict do nothing;
      get diagnostics v_n = row_count;
      if v_n = 1 then perform scholarship.refresh_course_financial_calculation((m->>'id')::uuid); end if;
    end loop;
    v_res := jsonb_build_object('decision', (select to_jsonb(x) from pipeline.scholarship_scope_decisions x where x.scholarship_id = v_s),
                                'mappings', (select count(*) from scholarship.course_mappings x where x.scholarship_id = v_s));
  elsif v_kind = 'country_limit' then
    perform set_config('cf.manual_edit', 'on', true);
    update scholarship.scholarships x set nationalities = coalesce((select array_agg(c order by c) from jsonb_array_elements_text(d#>'{before,nationalities}') c), '{}'::text[]),
           updated_at = now() where x.id = v_s;
    perform set_config('cf.manual_edit', '', true);
    if d#>'{before,lock}' is null or jsonb_typeof(d#>'{before,lock}') = 'null' then
      delete from pipeline.manual_locks l where l.entity = 'scholarship' and l.entity_id = v_s and l.field = 'nationalities' and l.set_by is null;
    else
      update pipeline.manual_locks l set mode = d#>>'{before,lock,mode}' where l.entity = 'scholarship' and l.entity_id = v_s and l.field = 'nationalities';
    end if;
    v_res := jsonb_build_object('nationalities', (select to_jsonb(x.nationalities) from scholarship.scholarships x where x.id = v_s));
  elsif v_kind = 'course_tier' then
    v_map := (d#>>'{after,assignment,mapping_id}')::uuid;
    if d#>'{before,assignment}' is null or jsonb_typeof(d#>'{before,assignment}') = 'null' then
      delete from scholarship.course_tier_assignments a where a.mapping_id = v_map;
    else
      update scholarship.course_tier_assignments a set tier_id = (d#>>'{before,assignment,tier_id}')::uuid, basis = d#>>'{before,assignment,basis}',
             evidence_id = (d#>>'{before,assignment,evidence_id}')::uuid, change_ref = d#>>'{before,assignment,change_ref}',
             assigned_at = (d#>>'{before,assignment,assigned_at}')::timestamptz
       where a.mapping_id = v_map;
    end if;
    v_res := (select jsonb_build_object('status', x.calculation_status, 'pct', x.award_percentage, 'saving', x.scholarship_saving_amount)
                from scholarship.refresh_course_financial_calculation(v_map) x);
  else
    raise exception 'INVALID_INPUT: the receipt names no known kind' using errcode = '22023';
  end if;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('scholarships', 'delegated_decision_reverse', r.target,
          jsonb_build_object('reverses', p_receipt::text, 'kind', v_kind, 'scholarship_id', v_s, 'actor', v_actor, 'delegation', left(btrim(p_delegation), 500),
                             'reason', left(btrim(p_reason), 1000), 'after', v_res, 'by', 'CF-247 s2212 Layer4-DelegatedDecision'))
  returning id into v_id;
  return jsonb_build_object('reversed', p_receipt, 'receipt', v_id, 'kind', v_kind, 'after', v_res);
end $function$;
comment on function security.delegated_scholarship_reverse_v1(bigint, text, text) is 'CF-247 s2212 Layer4-DelegatedDecision: reverses one delegated scholarship decision from its receipt (decision, candidates and mappings; countries and their lock; tier assignment); refuses one already reversed or overtaken. Service only.';
revoke all on function security.delegated_scholarship_reverse_v1(bigint, text, text) from public, anon, authenticated;
grant execute on function security.delegated_scholarship_reverse_v1(bigint, text, text) to service_role;

-- 2. no saving from an award with several rates when none is assigned to the course: one exact replacement in the live body, found exactly once
do $calc$
declare d text := pg_get_functiondef('scholarship.refresh_course_financial_calculation(uuid)'::regprocedure);
        o text := $o$  if v_pct is null or (v_tier.id is null and v_s.award_value_type is distinct from 'percentage') then$o$;
        n text := $n$  -- CF-247 s2212 (release 289 §1 (c)): an award with several stored rates and none assigned to this course gives no saving
  if v_tier.id is null and (select count(*) from scholarship.award_tiers x where x.scholarship_id = v_s.id and (x.percentage is not null or x.amount is not null)) > 1 then
    v_status:='award_not_structured'; v_reason:='The award has several rates and none is assigned to this course; no saving is worked out.';
  elsif v_pct is null or (v_tier.id is null and v_s.award_value_type is distinct from 'percentage') then$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2212: the percentage test is not found exactly once in the live calculation'; end if;
  execute replace(d, o, n);
end $calc$;

-- read-back
do $rb$
declare c text := pg_get_functiondef('scholarship.refresh_course_financial_calculation(uuid)'::regprocedure);
begin
  if position('The award has several rates and none is assigned to this course; no saving is worked out.' in c) = 0
     or position('elsif v_pct is null or (v_tier.id is null and v_s.award_value_type is distinct from ''percentage'') then' in c) = 0 then
    raise exception 's2212 read-back: the savings calculation is not the new body'; end if;
  if not exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'layer4.delegated_decision_on')
     or not exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'layer4.delegated_decision_max') then
    raise exception 's2212 read-back: a setting is missing'; end if;
  if to_regprocedure('security.delegated_scholarship_decide_v1(text,jsonb,text,text)') is null or to_regprocedure('security.delegated_scholarship_reverse_v1(bigint,text,text)') is null then
    raise exception 's2212 read-back: a route is missing'; end if;
  if has_function_privilege('authenticated', 'security.delegated_scholarship_decide_v1(text,jsonb,text,text)', 'execute') then
    raise exception 's2212 read-back: the route must be service only'; end if;
end $rb$;
