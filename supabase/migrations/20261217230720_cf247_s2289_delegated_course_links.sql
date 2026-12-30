-- CF-247 s2289 Layer4-DelegatedDecision, course links part (Platform Admin 28 Dec 2026 06:08; COORD-S1 releases 289 §2, 336, 340 §1, 377 §4, 379, 476 §3, 483 §4; author lane S1-Build-3; S1-Build numbers, merges and deploys).
-- Generic engine: no country, university, address, course or code.
--   The deciding function of a Layer 4 course link item needs a signed-in person. COORD-S1 holds the delegation and no login, so the items wait. This adds the link kind to the delegated route of
--   s2212, in the same frame: service role only, the switch layer4.delegated_decision_on, at most layer4.delegated_decision_max items of one university a call, the rule number, a stored copy and its
--   verbatim quote, a person's lock or claim refused, one receipt and one reverse each. Four actions:
--     keep     the item is refused and the course stays on its page: the newest stored copy at the course's present address prints the course's own register code and no other;
--     accept   the item's page becomes the course's page: its newest stored copy prints the own code and no other;
--     replace  a named copy, the newest at its address, prints the own code and no other: its page becomes the course's page and the item, if there is one, is settled with that page;
--     clear    the newest stored copy at the course's present address prints another active course's code and not the course's own: the link is set inactive, and no other page is chosen.
--   "The own code and no other" is the platform's one identity function (security.course_identity_outcome_v2, step 1). A shared page, a fee list and a guide print several codes and are refused.
--   accept and replace also refuse a page that a person refused or blocked, a standing automatic refusal other than the one the item itself asks about, a domestic address and a course under a binding hold, and use the reviewer's own writer.
--   A decision changes the item and the link only: no fee, start, score or other value.
--   Release 483 §4: the same frame takes the item "not open to international students" (s2292, pipeline.course_not_international_items): accept or reject, on the very words and stored copy the item
--   holds, with one receipt and one reverse. As for a person, it records the outcome only; no live value is written or taken down, and the live values the words contradict are listed on the receipt.
--   The decisions' actor is one fixed id, named in one register row (Settings, layer4.delegated_actor); it is no login and holds no role: the route stops if it ever is one.
-- Consumer API: untouched (G3). No table, job or schedule; one register row; no other setting. Nothing dropped or deleted. No temporary objects. Spend: none. No live link or item is changed here.
-- Replaces: nothing
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2289-delegated-course-links-contract.spec.mjs; rolled-back database test supabase/tests/s2289_delegated_course_links.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if to_regprocedure('security.page_refusal_disproof_v1(uuid,text)') is null or to_regprocedure('security.delegated_quote_problem_v1(uuid,text,uuid)') is null
     or (select md5(prosrc) from pg_proc where oid = 'security.layer4_course_link_apply_impl(uuid,uuid,jsonb,text)'::regprocedure) is distinct from '2997f537765cf548ddd0ec0262c8be4a' then
    raise exception 's2289 pre-flight: the reviewer''s link writer is not the one this route was read against, or s2212 or s2279 is not live'; end if;
  if to_regprocedure('security.course_not_international_conflicts_v1(bigint)') is null then raise exception 's2289 pre-flight: s2292 is not live'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, sort, reason, section, used_by, updated_at)
values ('pipeline', 'layer4.delegated_actor', 'COORD-S1 (delegated): the id its Layer 4 decisions carry',
  'The fixed id written as the actor of a Layer 4 decision that COORD-S1 takes under the Platform Admin''s delegation. It is not a login, cannot sign in and holds no role.',
  'text', to_jsonb(gen_random_uuid()::text), 1161, 'CF-247 s2289 (COORD-S1 release 377 section 4)', 'Layer 4', 'security.delegated_course_link_decide_v1', now())
on conflict (toolset_key, key) do nothing;

create or replace function security.delegated_course_link_state_v1(p_course uuid)
 returns jsonb language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2289: a course's official links and page address as they stand (the receipt's before and after, and the reverse's check that nothing moved since)
  select jsonb_build_object('course_url', (select c.course_url from catalogue.courses c where c.id = p_course),
    'links', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'url', l.url, 'status', l.status, 'is_primary', l.is_primary, 'label', l.label, 'source_id', l.source_id, 'evidence_id', l.evidence_id,
                                                           'confidence', l.confidence, 'last_verified_at', l.last_verified_at) order by l.id)
                         from catalogue.course_links l where l.course_id = p_course and l.link_type = 'official_course'), '[]'::jsonb))
$function$;

create or replace function security.delegated_course_link_copy_problem_v1(p_provider uuid, p_course uuid, p_evidence uuid, p_quote text, p_own boolean)
 returns text language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2289: null when the named copy proves what the action needs. p_own true: the newest stored copy at its address prints this course's own register code and no other, and the quote
-- prints it. p_own false: it prints the code of another active course of the university and nowhere this course's own, and the quote prints that other code
declare e pipeline.evidence_artifacts; v_problem text; v_url text; v_newest uuid; o record; v_schemes text[] := security.course_register_schemes_v1(p_provider); v_text text; v_q text := btrim(regexp_replace(coalesce(p_quote, ''), '\s+', ' ', 'g'));
begin
  if v_q = '' then return 'QUOTE_MISSING'; end if;
  v_problem := security.delegated_quote_problem_v1(p_evidence, v_q, p_provider);
  if v_problem is not null then return v_problem; end if;
  select * into e from pipeline.evidence_artifacts x where x.id = p_evidence;
  if pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) is distinct from p_provider then return 'COPY_OF_ANOTHER_UNIVERSITY'; end if;
  v_url := lower(rtrim(e.source_url, '/'));
  select a.id into v_newest from pipeline.evidence_artifacts a
   where lower(a.source_url) in (v_url, v_url || '/') and a.storage_path is not null and a.content_hash is not null and a.valid_to is null and coalesce(a.evidence_type, '') <> 'provider_course_page_text'
     and pipeline.evidence_provider_v1(a.entity_id, a.metadata, a.id) = p_provider
   order by coalesce(a.captured_at, a.created_at) desc, a.created_at desc limit 1;
  if v_newest is distinct from p_evidence then return 'COPY_NOT_THE_NEWEST_AT_ITS_ADDRESS'; end if;
  if p_own then
    select * into o from security.course_identity_outcome_v2(p_provider, p_evidence);
    if o.outcome is distinct from 'matched' or o.step is distinct from 1 or o.course_id is distinct from p_course then
      return 'COPY_DOES_NOT_PROVE_THE_COURSE_BY_ITS_OWN_CODE_ALONE (' || coalesce(o.reason, o.basis, 'no proof') || ')'; end if;
    if not exists (select 1 from catalogue.course_registrations cr where cr.course_id = p_course and cr.status = 'active' and lower(cr.scheme) = any (v_schemes)
                      and v_q ~* ('(^|[^0-9A-Za-z])' || btrim(cr.registration_code) || '($|[^0-9A-Za-z])')) then return 'QUOTE_DOES_NOT_PRINT_THE_OWN_CODE'; end if;
    return null;
  end if;
  select r.output->>'text' into v_text from pipeline.reader_job_results r where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash order by r.recorded_at desc limit 1;
  if exists (select 1 from catalogue.course_registrations cr where cr.course_id = p_course and lower(cr.scheme) = any (v_schemes)
                and coalesce(v_text, '') ~* ('(^|[^0-9A-Za-z])' || btrim(cr.registration_code) || '($|[^0-9A-Za-z])')) then return 'COPY_PRINTS_THE_OWN_CODE'; end if;
  if not exists (select 1 from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider and c.lifecycle_status = 'active' and c.id <> p_course
                  where cr.status = 'active' and lower(cr.scheme) = any (v_schemes) and v_q ~* ('(^|[^0-9A-Za-z])' || btrim(cr.registration_code) || '($|[^0-9A-Za-z])')) then
    return 'QUOTE_DOES_NOT_PRINT_ANOTHER_COURSES_CODE'; end if;
  return null;
end $function$;

create or replace function security.delegated_course_link_decide_v1(p_action text, p_items jsonb, p_reason text, p_delegation text)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2289 Layer4-DelegatedDecision, course links part. p_items: [{item_id, course_id, evidence_id, quote, rule}]; keep and accept name the item; replace and clear name the item or the course
declare
  v_name constant text := 'COORD-S1 (delegated)';
  v_max int := greatest(1, security.pipeline_num_v1('layer4.delegated_decision_max', 20)::int); v_actor uuid; v_provider uuid; v_n int; v_bad int;
  it jsonb; i pipeline.layer4_review_items; v_course uuid; v_ev uuid; v_quote text; v_rule int; v_problem text; v_url text; v_norm text; v_prop text; v_before jsonb; v_after jsonb; v_res jsonb; v_link uuid;
  v_final jsonb; v_act text; v_status text; v_made boolean; v_dec uuid; v_receipt bigint; v_out jsonb := '[]'::jsonb; v_done int := 0; v_refused int := 0; v_uuid constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'; v_ccr text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if security.pipeline_num_v1('layer4.delegated_decision_on', 1) < 1 then raise exception 'DELEGATED_ROUTE_OFF: the delegated decision route is switched off' using errcode = '22023'; end if;
  if p_action is null or not p_action in ('keep', 'accept', 'replace', 'clear') then raise exception 'INVALID_INPUT: action is keep, accept, replace or clear' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 5 or coalesce(btrim(p_delegation), '') = '' then raise exception 'INVALID_INPUT: give a reason and the delegation' using errcode = '22023'; end if;
  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) = 0 then raise exception 'INVALID_INPUT: give the items as a list' using errcode = '22023'; end if;
  if jsonb_array_length(p_items) > v_max then raise exception 'INVALID_INPUT: at most % items in one call (layer4.delegated_decision_max)', v_max using errcode = '22023'; end if;
  select case when s.value #>> '{}' ~* v_uuid then (s.value #>> '{}')::uuid end into v_actor from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'layer4.delegated_actor';
  if v_actor is null or exists (select 1 from auth.users u where u.id = v_actor) then raise exception 'DELEGATED_ACTOR_INVALID: the register row names no id, or one that can sign in' using errcode = '22023'; end if;
  -- one university a call
  select min(c.provider_id::text)::uuid, count(distinct c.provider_id), count(*) filter (where c.id is null) into v_provider, v_n, v_bad
    from jsonb_array_elements(p_items) e(j) left join pipeline.layer4_review_items x on x.id::text = lower(e.j->>'item_id') left join catalogue.courses c on c.id::text = coalesce(x.entity_id::text, lower(e.j->>'course_id'));
  if v_bad > 0 then raise exception 'INVALID_INPUT: an item names no waiting item or course held' using errcode = '22023'; end if;
  if v_n <> 1 then raise exception 'INVALID_INPUT: one call decides items of one university' using errcode = '22023'; end if;

  for it in select j from jsonb_array_elements(p_items) e(j) loop
    begin
      i := null; v_made := false; v_link := null; v_final := null; v_res := null;
      v_rule := case when coalesce(it->>'rule', '') ~ '^[1-5]$' then (it->>'rule')::int end;
      if v_rule is null then raise exception 'INVALID_INPUT: rule number 1 to 5' using errcode = '22023'; end if;
      v_ev := case when coalesce(it->>'evidence_id', '') ~* v_uuid then (it->>'evidence_id')::uuid end;
      if v_ev is null then raise exception 'INVALID_INPUT: name the stored evidence copy' using errcode = '22023'; end if;
      v_quote := btrim(regexp_replace(coalesce(it->>'quote', ''), '\s+', ' ', 'g'));
      if it->>'item_id' is not null then
        select * into strict i from pipeline.layer4_review_items x where x.id = (it->>'item_id')::uuid for update;
        if i.entity_type <> 'course' or not i.field_code in ('official_course_link', 'official_course_url') then raise exception 'REFUSED: NOT_A_COURSE_LINK_ITEM' using errcode = '22023'; end if;
        if i.status <> 'pending' then raise exception 'REFUSED: ITEM_NOT_WAITING (%)', i.status using errcode = '22023'; end if;
        if i.assigned_to is not null or i.claimed_at is not null then raise exception 'REFUSED: CLAIMED (a person holds the item)' using errcode = '22023'; end if;
        if it->>'course_id' is not null and lower(it->>'course_id') <> i.entity_id::text then raise exception 'INVALID_INPUT: the item is another course''s' using errcode = '22023'; end if;
      elsif p_action in ('keep', 'accept') then raise exception 'INVALID_INPUT: name the waiting item' using errcode = '22023'; end if;
      v_course := coalesce(i.entity_id, (it->>'course_id')::uuid);
      perform 1 from catalogue.courses c where c.id = v_course and c.lifecycle_status = 'active' for update;
      if not found then raise exception 'REFUSED: COURSE_NOT_ACTIVE' using errcode = '22023'; end if;
      if exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = v_course and l.field in ('official_url', 'course_url', 'all')) then
        raise exception 'REFUSED: MANUAL_LOCK (the course''s page was set by a person)' using errcode = '22023'; end if;
      v_problem := security.delegated_course_link_copy_problem_v1(v_provider, v_course, v_ev, v_quote, p_action <> 'clear');
      if v_problem is not null then raise exception 'REFUSED: %', v_problem using errcode = '22023'; end if;
      select e.source_url into v_url from pipeline.evidence_artifacts e where e.id = v_ev; v_norm := security.course_link_norm_v1(v_url);
      v_prop := coalesce(i.proposed_value->>'url', i.proposed_value->>'course_url', case when jsonb_typeof(i.proposed_value) = 'string' then i.proposed_value #>> '{}' end);
      v_before := security.delegated_course_link_state_v1(v_course); v_ccr := coalesce(i.change_control_ref || '; ', '') || 'CF-247 s2289 delegated decision';

      if p_action in ('keep', 'clear') then
        if not exists (select 1 from catalogue.course_links l where l.course_id = v_course and l.link_type = 'official_course' and l.status = 'active' and security.course_link_norm_v1(l.url) = v_norm) then
          raise exception 'REFUSED: COPY_NOT_OF_THE_PRESENT_PAGE (the course has no active official link at the copy''s address)' using errcode = '22023'; end if;
      else
        if p_action = 'accept' and security.course_link_norm_v1(v_prop) is distinct from v_norm then raise exception 'REFUSED: COPY_NOT_OF_THE_PROPOSED_PAGE' using errcode = '22023'; end if;
        if security.course_held_v1(v_course) then raise exception 'REFUSED: COURSE_HELD (an open binding hold)' using errcode = '22023'; end if;
        if security.d74_domestic_course_url_v2(v_provider, v_url) then raise exception 'REFUSED: DOMESTIC_PAGE' using errcode = '22023'; end if;
        if exists (select 1 from pipeline.course_page_blocks b where b.course_id = v_course and security.course_link_norm_v1(b.url) = v_norm)
           or exists (select 1 from pipeline.page_rejections r where r.course_id = v_course and security.course_link_norm_v1(r.url) = v_norm
                         -- an automatic refusal gives way to the course's own code on a newer copy, or when it is the very question the item asks a person; never one for the page's year, audience or owner
                         and case when r.source <> 'binding_check' then true when security.page_refusal_disproof_v1(r.course_id, r.url) is not null then false
                                  else not coalesce(i.layer2_state->>'source' = 'binding check' and security.course_link_norm_v1(i.layer2_state->>'page') = v_norm, false)
                                       or coalesce(r.signals->>'rule', '') = any (string_to_array('audience old_year older_year address_year provider search_result cricos_conflict', ' ')) end) then
          raise exception 'REFUSED: PAGE_REFUSED (a refusal or a block of this page for the course stands)' using errcode = '22023'; end if;
      end if;
      if p_action = 'keep' and security.course_link_norm_v1(v_prop) = v_norm then raise exception 'REFUSED: THE_PROPOSED_PAGE_IS_THE_PRESENT_ONE (use accept)' using errcode = '22023'; end if;

      if p_action = 'keep' then v_act := 'reject'; v_status := 'rejected';
      elsif p_action = 'clear' then
        v_act := 'reject'; v_status := 'rejected';
        perform set_config('cf.manual_edit', 'on', true);
        update catalogue.course_links l set status = 'inactive', is_primary = false, updated_at = now()
         where l.course_id = v_course and l.link_type = 'official_course' and l.status = 'active' and security.course_link_norm_v1(l.url) = v_norm;
        update catalogue.courses c set course_url = null, updated_at = now() where c.id = v_course and security.course_link_norm_v1(c.course_url) = v_norm;
        perform set_config('cf.manual_edit', '', true);
      else
        if i.id is null then
          -- replace with no waiting item: the decision is recorded on an item of its own, as every Layer 4 decision is
          insert into pipeline.layer4_review_items (entity_type, entity_id, field_code, evidence_id, before_value, proposed_value, layer2_state, layer3_state, status, escalation_reason, change_control_ref)
          values ('course', v_course, 'official_course_url', v_ev, coalesce((select jsonb_agg(l.url order by l.url) from catalogue.course_links l where l.course_id = v_course and l.link_type = 'official_course' and l.status = 'active'), '[]'::jsonb),
                  jsonb_build_object('course_url', v_url), jsonb_build_object('source', 'delegated decision', 'action', p_action), '{}'::jsonb, 'pending', 'the course''s own page, named by a delegated decision', v_ccr) returning * into i;
          if i.status is distinct from 'pending' then raise exception 'REFUSED: ITEM_SETTLED_ON_ARRIVAL (%)', i.status using errcode = '22023'; end if;
          v_made := true;
        end if;
        v_final := jsonb_build_object('url', v_url, 'evidence_id', v_ev);
        v_act := case when p_action = 'accept' then 'approve' else 'edit_and_approve' end; v_status := case when p_action = 'accept' then 'approved' else 'edited_approved' end;
        perform set_config('cf.manual_edit', 'on', true);  -- the links' guards let a decision through, as they do a signed-in reviewer's; every lock was checked above
        v_res := security.layer4_course_link_apply_impl(v_actor, i.id, v_final, btrim(p_reason)); v_link := (v_res->>'course_link_id')::uuid;
        update catalogue.course_links l set evidence_id = v_ev, updated_at = now() where l.id = v_link and l.evidence_id is distinct from v_ev;
        perform set_config('cf.manual_edit', '', true);
        if not exists (select 1 from catalogue.course_links l where l.id = v_link and l.status = 'active' and l.evidence_id = v_ev) then raise exception 'REFUSED: LINK_NOT_SAVED' using errcode = '22023'; end if;
      end if;
      if i.id is not null then
        update pipeline.layer4_review_items x set status = v_status, decided_at = now() where x.id = i.id;
        insert into pipeline.layer4_decisions (review_item_id, action, actor_id, reason, before_value, proposed_value, final_value, evidence_id, layer2_state, layer3_state, change_control_ref)
        values (i.id, v_act, v_actor, left(v_name || ', ' || btrim(p_delegation) || ': ' || btrim(p_reason), 2000), i.before_value, i.proposed_value, case when v_act = 'approve' then i.proposed_value else v_final end, v_ev, i.layer2_state, i.layer3_state, v_ccr)
        returning id into v_dec;
        if v_act <> 'reject' then
          insert into pipeline.search_refresh_signals (entity_type, entity_id, review_decision_id, reason, change_control_ref) values ('course', v_course, v_dec, 'Accepted Layer 4 canonical change: ' || left(btrim(p_reason), 500), v_ccr);
        end if;
      end if;
      v_after := security.delegated_course_link_state_v1(v_course);
      v_res := case when p_action = 'keep' then null else security.gdam_publish_v1(array[v_course], 'courses', 'official_url') end;
      insert into pipeline.admin_control_events (area, action, target, detail)
      values ('layer4', 'delegated_decision', v_course::text, jsonb_build_object('kind', 'course_link', 'action', p_action, 'course_id', v_course, 'provider_id', v_provider, 'item_id', i.id, 'item_made', v_made, 'decision_id', case when i.id is not null then v_dec end,
              'actor', v_name, 'actor_id', v_actor, 'delegation', left(btrim(p_delegation), 500), 'rule', v_rule, 'evidence_id', v_ev, 'quote', v_quote, 'reason', left(btrim(p_reason), 1000), 'before', v_before, 'after', v_after, 'published', v_res,
              'by', 'CF-247 s2289 Layer4-DelegatedDecision', 'reverse', 'security.delegated_course_link_reverse_v1(<this receipt>, reason, delegation)')) returning id into v_receipt;
      v_out := v_out || jsonb_build_object('course_id', v_course, 'item_id', i.id, 'outcome', 'decided', 'receipt', v_receipt, 'link', v_link); v_done := v_done + 1;
    exception when others then
      -- the item's own changes are undone with it; an input or a refusal is named, anything else is named with its code
      v_out := v_out || jsonb_build_object('course_id', it->>'course_id', 'item_id', it->>'item_id', 'outcome', 'refused', 'reason', case when sqlstate in ('22023', '22P02', 'P0002') then sqlerrm else 'REFUSED: ' || sqlstate || ' ' || left(sqlerrm, 300) end);
      v_refused := v_refused + 1;
    end;
  end loop;
  return jsonb_build_object('action', p_action, 'actor', v_name, 'decided', v_done, 'refused', v_refused, 'items', v_out);
end $function$;

create or replace function security.delegated_course_link_reverse_v1(p_receipt bigint, p_reason text, p_delegation text)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2289: one delegated link decision put back: the course's official links and page address as the receipt holds them before it, and its item waiting again. Refused when the course's
-- links changed since. A link the decision made stays as an inactive row, and the decision stays on file: nothing is deleted
declare r pipeline.admin_control_events; d jsonb; v_course uuid; v_res jsonb; v_id bigint;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if security.pipeline_num_v1('layer4.delegated_decision_on', 1) < 1 then raise exception 'DELEGATED_ROUTE_OFF: the delegated decision route is switched off' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 5 or coalesce(btrim(p_delegation), '') = '' then raise exception 'INVALID_INPUT: give a reason and the delegation' using errcode = '22023'; end if;
  select * into r from pipeline.admin_control_events e where e.id = p_receipt and e.area = 'layer4' and e.action = 'delegated_decision' and e.detail->>'kind' = 'course_link';
  if r.id is null then raise exception 'INVALID_INPUT: no delegated link decision receipt %', p_receipt using errcode = '22023'; end if;
  d := r.detail; v_course := (d->>'course_id')::uuid;
  if exists (select 1 from pipeline.admin_control_events e where e.area = 'layer4' and e.action = 'delegated_decision_reverse' and e.detail->>'reverses' = p_receipt::text) then raise exception 'REFUSED: ALREADY_REVERSED' using errcode = '22023'; end if;
  perform 1 from catalogue.courses c where c.id = v_course for update;
  if exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = v_course and l.field in ('official_url', 'course_url', 'all')) then raise exception 'REFUSED: MANUAL_LOCK (the course''s page was set by a person)' using errcode = '22023'; end if;
  if security.delegated_course_link_state_v1(v_course) is distinct from d->'after' then raise exception 'REFUSED: STALE (the course''s links changed after this decision)' using errcode = '22023'; end if;
  perform set_config('cf.manual_edit', 'on', true);
  update catalogue.course_links l set status = 'inactive', is_primary = false, updated_at = now()
   where l.course_id = v_course and l.link_type = 'official_course' and l.status = 'active' and not exists (select 1 from jsonb_array_elements(d#>'{before,links}') b where b->>'id' = l.id::text);
  update catalogue.course_links l set status = b.status, is_primary = b.is_primary, label = b.label, source_id = b.source_id, evidence_id = b.evidence_id, confidence = b.confidence, last_verified_at = b.last_verified_at, updated_at = now()
    from jsonb_to_recordset(d#>'{before,links}') b(id uuid, status text, is_primary boolean, label text, source_id uuid, evidence_id uuid, confidence numeric, last_verified_at timestamptz)
   where l.id = b.id and (l.status, l.is_primary, l.evidence_id) is distinct from (b.status, b.is_primary, b.evidence_id);
  update catalogue.courses c set course_url = d#>>'{before,course_url}', updated_at = now() where c.id = v_course and c.course_url is distinct from d#>>'{before,course_url}';
  perform set_config('cf.manual_edit', '', true);
  -- an item that waited before waits again; the one the decision made for itself asks for more evidence
  update pipeline.layer4_review_items i set status = case when (d->>'item_made')::boolean then 'more_evidence' else 'pending' end, decided_at = case when (d->>'item_made')::boolean then i.decided_at end where i.id = (d->>'item_id')::uuid;
  v_res := jsonb_build_object('state', security.delegated_course_link_state_v1(v_course), 'published', case when d->>'action' = 'keep' then null else security.gdam_publish_v1(array[v_course], 'courses', 'official_url') end);
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('layer4', 'delegated_decision_reverse', r.target, jsonb_build_object('reverses', p_receipt::text, 'kind', 'course_link', 'action', d->>'action', 'course_id', v_course, 'item_id', d->>'item_id', 'actor', d->>'actor',
          'delegation', left(btrim(p_delegation), 500), 'reason', left(btrim(p_reason), 1000), 'after', v_res, 'by', 'CF-247 s2289 Layer4-DelegatedDecision')) returning id into v_id;
  return jsonb_build_object('reversed', p_receipt, 'receipt', v_id, 'after', v_res);
end $function$;

create or replace function security.delegated_not_international_decide_v1(p_choice text, p_items jsonb, p_reason text, p_delegation text)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2289 (release 483 §4): the item "not open to international students" of s2292, decided under the delegation. p_items: [{item_id, evidence_id, quote, rule}]. The words and the copy named must
-- be the ones the item holds, and the copy must still be held with the same bytes. It records the outcome; it writes and takes down no value
declare
  v_name constant text := 'COORD-S1 (delegated)'; v_max int := greatest(1, security.pipeline_num_v1('layer4.delegated_decision_max', 20)::int); v_actor uuid; v_n int; v_bad int; it jsonb; i pipeline.course_not_international_items; v_rule int;
  v_quote text; v_problem text; v_ev uuid; v_old bigint; v_conf jsonb; v_receipt bigint; v_out jsonb := '[]'::jsonb; v_done int := 0; v_refused int := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if security.pipeline_num_v1('layer4.delegated_decision_on', 1) < 1 then raise exception 'DELEGATED_ROUTE_OFF: the delegated decision route is switched off' using errcode = '22023'; end if;
  if p_choice is null or not p_choice in ('accept', 'reject') then raise exception 'INVALID_INPUT: choice is accept or reject' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 5 or coalesce(btrim(p_delegation), '') = '' then raise exception 'INVALID_INPUT: give a reason and the delegation' using errcode = '22023'; end if;
  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) = 0 then raise exception 'INVALID_INPUT: give the items as a list' using errcode = '22023'; end if;
  if jsonb_array_length(p_items) > v_max then raise exception 'INVALID_INPUT: at most % items in one call (layer4.delegated_decision_max)', v_max using errcode = '22023'; end if;
  select (s.value #>> '{}')::uuid into v_actor from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'layer4.delegated_actor';
  if v_actor is null or exists (select 1 from auth.users u where u.id = v_actor) then raise exception 'DELEGATED_ACTOR_INVALID: the register row names no id, or one that can sign in' using errcode = '22023'; end if;
  select count(distinct x.provider_id), count(*) filter (where x.id is null) into v_n, v_bad from jsonb_array_elements(p_items) e(j) left join pipeline.course_not_international_items x on x.id::text = e.j->>'item_id';
  if v_bad > 0 then raise exception 'INVALID_INPUT: an item is not held' using errcode = '22023'; end if;
  if v_n <> 1 then raise exception 'INVALID_INPUT: one call decides items of one university' using errcode = '22023'; end if;
  for it in select j from jsonb_array_elements(p_items) e(j) loop
    begin
      v_rule := case when coalesce(it->>'rule', '') ~ '^[1-5]$' then (it->>'rule')::int end; v_old := null;
      if v_rule is null then raise exception 'INVALID_INPUT: rule number 1 to 5' using errcode = '22023'; end if;
      select * into strict i from pipeline.course_not_international_items x where x.id = (it->>'item_id')::bigint for update;
      if i.status <> 'open' then raise exception 'REFUSED: ITEM_NOT_WAITING (%)', i.status using errcode = '22023'; end if;
      v_ev := (it->>'evidence_id')::uuid; v_quote := btrim(regexp_replace(coalesce(it->>'quote', ''), '\s+', ' ', 'g'));
      if v_quote = '' or not exists (select 1 from pipeline.course_not_international_statements t join pipeline.evidence_artifacts e on e.id = t.evidence_id and e.content_hash = t.content_hash
                                      where t.item_id = i.id and t.evidence_id = v_ev and btrim(regexp_replace(t.quote, '\s+', ' ', 'g')) = v_quote) then
        raise exception 'REFUSED: NOT_THE_WORDS_OF_THE_ITEM (the quote and the copy must be the ones the item holds, with the same bytes)' using errcode = '22023'; end if;
      v_problem := security.delegated_quote_problem_v1(v_ev, null, i.provider_id);
      if v_problem is not null then raise exception 'REFUSED: %', v_problem using errcode = '22023'; end if;
      v_conf := security.course_not_international_conflicts_v1(i.id);
      if p_choice = 'accept' then  -- an earlier accepted outcome on other words gives way to this one, as for a person
        update pipeline.course_not_international_items x set status = 'superseded', reason = 'replaced by item ' || i.id where x.course_id = i.course_id and x.status = 'accepted' returning x.id into v_old;
      end if;
      insert into pipeline.admin_control_events (area, action, target, detail)
      values ('layer4', 'delegated_decision', i.course_id::text, jsonb_build_object('kind', 'course_not_international', 'action', p_choice, 'item_id', i.id, 'course_id', i.course_id, 'provider_id', i.provider_id, 'actor', v_name, 'actor_id', v_actor,
              'delegation', left(btrim(p_delegation), 500), 'rule', v_rule, 'evidence_id', v_ev, 'quote', v_quote, 'reason', left(btrim(p_reason), 1000), 'outcome', case when p_choice = 'accept' then security.course_not_international_line_v1(i.id) else 'the words do not apply' end,
              'live_values_against', v_conf, 'before', jsonb_build_object('status', i.status, 'reason', i.reason, 'replaced_item', v_old), 'by', 'CF-247 s2289 Layer4-DelegatedDecision',
              'reverse', 'security.delegated_not_international_reverse_v1(<this receipt>, reason, delegation)')) returning id into v_receipt;
      update pipeline.course_not_international_items x set status = case p_choice when 'accept' then 'accepted' else 'rejected' end, decided_by = v_actor, decided_at = now(), reason = left(v_name || ': ' || btrim(p_reason), 1000), event_id = v_receipt where x.id = i.id;
      v_out := v_out || jsonb_build_object('item_id', i.id, 'course_id', i.course_id, 'outcome', 'decided', 'receipt', v_receipt, 'live_values_against', v_conf); v_done := v_done + 1;
    exception when others then
      v_out := v_out || jsonb_build_object('item_id', it->>'item_id', 'outcome', 'refused', 'reason', case when sqlstate in ('22023', '22P02', 'P0002') then sqlerrm else 'REFUSED: ' || sqlstate || ' ' || left(sqlerrm, 300) end);
      v_refused := v_refused + 1;
    end;
  end loop;
  return jsonb_build_object('choice', p_choice, 'actor', v_name, 'decided', v_done, 'refused', v_refused, 'items', v_out);
end $function$;

create or replace function security.delegated_not_international_reverse_v1(p_receipt bigint, p_reason text, p_delegation text)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2289 (release 483 §4): the item waits again, and the outcome the decision replaced stands again. Refused when the item was settled otherwise since, or a newer item is open
declare r pipeline.admin_control_events; i pipeline.course_not_international_items; v_id bigint;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if security.pipeline_num_v1('layer4.delegated_decision_on', 1) < 1 then raise exception 'DELEGATED_ROUTE_OFF: the delegated decision route is switched off' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 5 or coalesce(btrim(p_delegation), '') = '' then raise exception 'INVALID_INPUT: give a reason and the delegation' using errcode = '22023'; end if;
  select * into r from pipeline.admin_control_events e where e.id = p_receipt and e.area = 'layer4' and e.action = 'delegated_decision' and e.detail->>'kind' = 'course_not_international';
  if r.id is null then raise exception 'INVALID_INPUT: no delegated decision receipt % of this kind', p_receipt using errcode = '22023'; end if;
  select * into i from pipeline.course_not_international_items x where x.id = (r.detail->>'item_id')::bigint for update;
  if i.event_id is distinct from p_receipt or i.status is distinct from (case r.detail->>'action' when 'accept' then 'accepted' else 'rejected' end)
     or exists (select 1 from pipeline.course_not_international_items x where x.course_id = i.course_id and x.id <> i.id and x.status = 'open') then raise exception 'REFUSED: STALE (the item changed after this decision, or was put back already)' using errcode = '22023'; end if;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('layer4', 'delegated_decision_reverse', r.target, jsonb_build_object('reverses', p_receipt::text, 'kind', 'course_not_international', 'action', r.detail->>'action', 'item_id', i.id, 'course_id', i.course_id, 'actor', r.detail->>'actor',
          'delegation', left(btrim(p_delegation), 500), 'reason', left(btrim(p_reason), 1000), 'by', 'CF-247 s2289 Layer4-DelegatedDecision')) returning id into v_id;
  update pipeline.course_not_international_items x set status = 'open', decided_by = null, decided_at = null, reason = r.detail#>>'{before,reason}', event_id = v_id where x.id = i.id;
  update pipeline.course_not_international_items x set status = 'accepted', reason = 'stands again: the decision that replaced it was put back' where x.id = (r.detail#>>'{before,replaced_item}')::bigint and x.status = 'superseded';
  return jsonb_build_object('reversed', p_receipt, 'receipt', v_id, 'item_id', i.id, 'status', 'open');
end $function$;

comment on function security.delegated_course_link_decide_v1(text, jsonb, text, text) is 'CF-247 s2289 Layer4-DelegatedDecision, course links part: keep, accept, replace or clear a course''s official page under the Platform Admin''s delegation to COORD-S1; one receipt each.';
comment on function security.delegated_course_link_reverse_v1(bigint, text, text) is 'CF-247 s2289: puts one delegated course link decision back, from its receipt.';
comment on function security.delegated_not_international_decide_v1(text, jsonb, text, text) is 'CF-247 s2289 Layer4-DelegatedDecision (release 483 §4): accept or reject an item "not open to international students" under the delegation; no value is written or taken down.';
comment on function security.delegated_not_international_reverse_v1(bigint, text, text) is 'CF-247 s2289: puts one delegated decision on such an item back, from its receipt.';
revoke all on function security.delegated_course_link_state_v1(uuid), security.delegated_course_link_copy_problem_v1(uuid, uuid, uuid, text, boolean), security.delegated_course_link_decide_v1(text, jsonb, text, text),
  security.delegated_course_link_reverse_v1(bigint, text, text), security.delegated_not_international_decide_v1(text, jsonb, text, text), security.delegated_not_international_reverse_v1(bigint, text, text) from public, anon, authenticated;
grant execute on function security.delegated_course_link_state_v1(uuid), security.delegated_course_link_copy_problem_v1(uuid, uuid, uuid, text, boolean), security.delegated_course_link_decide_v1(text, jsonb, text, text),
  security.delegated_course_link_reverse_v1(bigint, text, text), security.delegated_not_international_decide_v1(text, jsonb, text, text), security.delegated_not_international_reverse_v1(bigint, text, text) to service_role;

do $post$
declare v uuid := (select (s.value #>> '{}')::uuid from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'layer4.delegated_actor');
begin
  if v is null or exists (select 1 from auth.users u where u.id = v) then raise exception 's2289 read-back: the delegated actor is missing or can sign in'; end if;
end $post$;
