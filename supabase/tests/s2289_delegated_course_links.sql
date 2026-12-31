-- Guards: CF-247 s2289 Layer4-DelegatedDecision, course links part (COORD-S1 releases 289 section 2, 336, 340 section 1, 377 section 4, 379, 476 section 3). Run after its migration in one
-- transaction, then rolled back. The courses are the ones the releases name; the clear case is picked at run time.
--   (A) keep: 117250K, 117253G; (B) accept: 098246A, 108334C, 121204D; (C) replace: 106667J with its handbook copy, and 098246A with no waiting item; each settled with one receipt and one decision
--   under the fixed actor, and put back to the byte by its reverse; (D) clear on 083580K, and on another live link whose page prints another course's code, and the reverse of each; (E) refused by name: a fee list or guide, a
--   shared page (077776D's), an older copy, a quote without the code, a person's lock, a claimed item, a settled item, 020827B (its present page prints no course code), two universities
--   in one call, the switch off, a second and a stale reverse; (F) no fee, start, score or entry row of any of the courses changes; the actor cannot sign in and holds no role.
--   (G) release 483 section 4: the item "not open to international students" of 0101676, opened here with its words set for its university: accepted, put back, rejected, put back; other words, another
--       copy and a settled item are refused; no value changes.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  c record; r jsonb; v jsonb; v_s0 jsonb; v_course uuid; v_ids uuid[]; v_facts text; v_facts2 text; rc bigint; v_n int := 0; v_item text; v_ok boolean; v_dlg text := 'rolled-back proof of s2289'; v_why jsonb := '{}'; v_clear text; v_other text; v_actor uuid; v_o uuid; v_pub text; v_p uuid; v_t pipeline.course_not_international_statements;
  function_facts text := $q$select md5(coalesce((select string_agg(to_jsonb(f)::text, ',' order by f.id) from catalogue.course_fees f where f.course_id = any ($1)), '') || coalesce((select string_agg(to_jsonb(i)::text, ',' order by i.id) from catalogue.course_intakes i where i.course_id = any ($1)), '')
     || coalesce((select string_agg(to_jsonb(e)::text, ',' order by e.id) from catalogue.course_english_requirements e where e.course_id = any ($1)), ''))$q$;
begin
  select (s.value #>> '{}')::uuid into v_actor from pipeline.platform_toolset_settings s where s.key = 'layer4.delegated_actor';
  if exists (select 1 from auth.users u where u.id = v_actor) or exists (select 1 from security.user_roles u where u.user_id = v_actor) then raise exception 's2289 (F): the actor can sign in or holds a role'; end if;
  select array_agg(x.id) into v_ids from catalogue.courses x where x.lifecycle_status = 'active' and x.course_code in ('117250K', '117253G', '098246A', '108334C', '121204D', '106667J', '020827B', '083580K');
  execute function_facts into v_facts using v_ids;
  for c in select * from (values ('117250K', 'keep', 'a0d8a23b', 'c161445a', true), ('117253G', 'keep', '85ff4ad1', '73b83418', true), ('098246A', 'accept', '511500ea', '782dc9bf', true), ('108334C', 'accept', 'cd325f5c', '13036b3b', true),
        ('121204D', 'accept', 'cf9c4706', 'ef743b03', true), ('106667J', 'replace', 'c796e141', '0257edbf', true), ('098246A', 'replace', null, '782dc9bf', true)) z(code, act, item, ev, want) loop
    select x.id into v_course from catalogue.courses x where x.course_code = c.code and x.lifecycle_status = 'active'; v_s0 := security.delegated_course_link_state_v1(v_course);
    v_item := (select i.id::text from pipeline.layer4_review_items i where i.id::text like c.item || '%');
    if c.item is not null and (select i.status from pipeline.layer4_review_items i where i.id::text = v_item) is distinct from 'pending' then v_why := v_why || jsonb_build_object(c.code || ' ' || c.act, 'the item was settled before this test'); continue; end if;
    r := security.delegated_course_link_decide_v1(c.act, jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('item_id', v_item, 'course_id', v_course, 'rule', 2,
           'evidence_id', (select e.id from pipeline.evidence_artifacts e where e.id::text like c.ev || '%'),
           'quote', (select substring(t.output->>'text' from '[^\n]{0,40}\n?[^\n]{0,40}' || c.code) from pipeline.reader_job_results t join pipeline.evidence_artifacts e on e.id = t.evidence_id where e.id::text like c.ev || '%' and t.route = 'page_text_v1' and t.status = 'ok' order by t.recorded_at desc limit 1)))),
           's2289 proof of ' || c.act, v_dlg);
    if (r->>'decided')::int <> 1 then raise exception 's2289: % % answers %', c.act, c.code, r; end if;
    rc := (r#>>'{items,0,receipt}')::bigint; v := (select e.detail from pipeline.admin_control_events e where e.id = rc);
    if v->>'actor' is distinct from 'COORD-S1 (delegated)' or v->'before' is distinct from v_s0 or v->'after' is distinct from security.delegated_course_link_state_v1(v_course) then raise exception 's2289: the receipt of % % is not the change', c.act, c.code; end if;
    if not exists (select 1 from pipeline.layer4_decisions d join pipeline.layer4_review_items i on i.id = d.review_item_id where d.id = (v->>'decision_id')::uuid and d.actor_id = v_actor and i.entity_id = v_course
        and (d.action, i.status) = (case c.act when 'keep' then 'reject' when 'accept' then 'approve' else 'edit_and_approve' end, case c.act when 'keep' then 'rejected' when 'accept' then 'approved' else 'edited_approved' end)) then raise exception 's2289: the decision of % % is not on file', c.act, c.code; end if;
    if c.act = 'keep' then if v->'after' is distinct from v_s0 then raise exception 's2289 (A): keep changed the link of %', c.code; end if;
    else
      if (select count(*) from catalogue.course_links l where l.course_id = v_course and l.link_type = 'official_course' and l.status = 'active') <> 1 or not exists (select 1 from catalogue.course_links l join pipeline.evidence_artifacts e on e.id = l.evidence_id
            where l.course_id = v_course and l.link_type = 'official_course' and l.status = 'active' and e.id::text like c.ev || '%' and security.course_link_norm_v1(l.url) = security.course_link_norm_v1(e.source_url)) then raise exception 's2289 (B/C): % has not the named page alone: %', c.code, v->'after'; end if;
      v_pub := coalesce(v->'published'->>'publisher', v->'published'->>'acknowledged');
    end if;
    -- a settled item is not decided twice
    if v_item is not null then r := security.delegated_course_link_decide_v1(c.act, jsonb_build_array(jsonb_build_object('item_id', v_item, 'rule', 2, 'evidence_id', v->>'evidence_id', 'quote', v->>'quote')), 's2289 twice', v_dlg);
      if r#>>'{items,0,reason}' not like 'REFUSED: ITEM_NOT_WAITING%' then raise exception 's2289 (E): a settled item is decided again: %', r; end if; end if;
    r := security.delegated_course_link_reverse_v1(rc, 's2289 reverse', v_dlg);
    -- a link the decision made stays as an inactive row; every link of before is as it was
    if exists (select 1 from jsonb_array_elements(v_s0->'links') b where not exists (select 1 from jsonb_array_elements(r#>'{after,state,links}') a where a = b)) or (r#>'{after,state,course_url}') is distinct from v_s0->'course_url'
       or exists (select 1 from jsonb_array_elements(r#>'{after,state,links}') a where a->>'status' = 'active' and not exists (select 1 from jsonb_array_elements(v_s0->'links') b where b = a)) then raise exception 's2289: the reverse of % % gives % for %', c.act, c.code, r->'after', v_s0; end if;
    if v_item is not null and (select i.status || coalesce(i.decided_at::text, '') from pipeline.layer4_review_items i where i.id::text = v_item) <> 'pending' then raise exception 's2289: the item of % does not wait again', c.code; end if;
    v_ok := false; begin perform security.delegated_course_link_reverse_v1(rc, 's2289 reverse twice', v_dlg); exception when sqlstate '22023' then v_ok := sqlerrm like 'REFUSED: ALREADY_REVERSED%'; end;
    if not v_ok then raise exception 's2289 (E): a decision is reversed twice'; end if;
    v_n := v_n + 1;
  end loop;
  if v_n < 5 then raise exception 's2289: only % cases ran: %', v_n, v_why; end if;

  -- (D) and a stale reverse
  select x.id, x.course_code, nw.id evidence_id, o2.course_code other into c from catalogue.course_links l join catalogue.courses x on x.id = l.course_id and x.lifecycle_status = 'active' join pipeline.coverage_course_pages g on g.course_id = x.id and g.url = l.url and g.evidence_id is not null
     cross join lateral security.course_identity_outcome_v2(x.provider_id, g.evidence_id) o
     cross join lateral (select e.id from pipeline.evidence_artifacts e where lower(e.source_url) in (lower(rtrim(l.url, '/')), lower(rtrim(l.url, '/')) || '/') and e.storage_path is not null and e.content_hash is not null and e.valid_to is null
                            and coalesce(e.evidence_type, '') <> 'provider_course_page_text' and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = x.provider_id order by coalesce(e.captured_at, e.created_at) desc, e.created_at desc limit 1) nw
     cross join lateral security.course_identity_outcome_v2(x.provider_id, nw.id) o1 join catalogue.courses o2 on o2.id = o1.course_id
     join lateral (select t.output->>'text' txt from pipeline.reader_job_results t where t.evidence_id = nw.id and t.route = 'page_text_v1' and t.status = 'ok' order by t.recorded_at desc limit 1) t on strpos(t.txt, o2.course_code) > 0 and strpos(t.txt, x.course_code) = 0
   where l.link_type = 'official_course' and l.status = 'active' and o.outcome = 'matched' and o.step = 1 and o.course_id <> x.id and o1.outcome = 'matched' and o1.step = 1 and o1.course_id <> x.id and not exists (select 1 from pipeline.manual_locks m where m.entity_id = x.id) limit 1;
  if c.id is null then raise exception 's2289 (D): no link to clear was found'; end if;
  v_s0 := security.delegated_course_link_state_v1(c.id);
  r := security.delegated_course_link_decide_v1('clear', jsonb_build_array(jsonb_build_object('course_id', c.id, 'rule', 2, 'evidence_id', c.evidence_id,
         'quote', (select substring(t.output->>'text' from '[^\n]{0,60}\n?[^\n]{0,60}' || c.other || '[^\n]{0,20}') from pipeline.reader_job_results t where t.evidence_id = c.evidence_id and t.route = 'page_text_v1' and t.status = 'ok' order by t.recorded_at desc limit 1))), 's2289 proof of clear', v_dlg);
  if (r->>'decided')::int <> 1 then raise exception 's2289 (D): clear on % answers %', c.course_code, r; end if;
  rc := (r#>>'{items,0,receipt}')::bigint; v := security.delegated_course_link_state_v1(c.id);
  if exists (select 1 from jsonb_array_elements(v->'links') l where l->>'status' = 'active' and l->>'evidence_id' = c.evidence_id::text) or jsonb_array_length(v->'links') <> jsonb_array_length(v_s0->'links') then raise exception 's2289 (D): cleared % leaves %', c.course_code, v; end if;
  update catalogue.course_links l set label = l.label || ' x' where l.id = (v->'links'->0->>'id')::uuid;
  v_ok := false; begin perform security.delegated_course_link_reverse_v1(rc, 's2289 stale', v_dlg); exception when sqlstate '22023' then v_ok := sqlerrm like 'REFUSED: STALE%'; end;
  if not v_ok then raise exception 's2289 (E): a reverse over a later change is taken'; end if;
  update catalogue.course_links l set label = v->'links'->0->>'label' where l.id = (v->'links'->0->>'id')::uuid;
  r := security.delegated_course_link_reverse_v1(rc, 's2289 reverse', v_dlg);
  if (r#>'{after,state}') is distinct from v_s0 then raise exception 's2289 (D): the reverse gives %, before %', r->'after', v_s0; end if;
  v_other := c.course_code || ' (its page prints ' || c.other || ')';

  select x.id into v_course from catalogue.courses x where x.course_code = '083580K' and x.lifecycle_status = 'active'; v_s0 := security.delegated_course_link_state_v1(v_course);
  r := security.delegated_course_link_decide_v1('clear', jsonb_build_array(jsonb_build_object('course_id', v_course, 'rule', 2, 'evidence_id', (select e.id from pipeline.evidence_artifacts e where e.id::text like 'df6d0c81%'),
         'quote', (select substring(t.output->>'text' from '[^\n]{0,60}\n?[^\n]{0,60}121180G') from pipeline.reader_job_results t where t.evidence_id::text like 'df6d0c81%' and t.route = 'page_text_v1' and t.status = 'ok' order by t.recorded_at desc limit 1))), 's2289 proof of clear', v_dlg);
  if (r->>'decided')::int <> 1 or exists (select 1 from catalogue.course_links l join pipeline.evidence_artifacts e on e.id::text like 'df6d0c81%' and security.course_link_norm_v1(e.source_url) = security.course_link_norm_v1(l.url) where l.course_id = v_course and l.link_type = 'official_course' and l.status = 'active') then raise exception 's2289 (D): clear on 083580K answers %', r; end if;
  r := security.delegated_course_link_reverse_v1((r#>>'{items,0,receipt}')::bigint, 's2289 reverse', v_dlg);
  if (r#>'{after,state}') is distinct from v_s0 then raise exception 's2289 (D): 083580K is put back as %', r->'after'; end if;

  -- (E) refusals, each by its name
  for c in select * from (values
      ('fee list', 'accept', 'a0d8a23b', null, 'd18027b0', '117250K', 'COPY_%'), ('shared page', 'replace', null, '077776D', 'c111e7f3', '077776D', 'COPY_DOES_NOT_PROVE_THE_COURSE_BY_ITS_OWN_CODE_ALONE%'),
      ('older copy', 'keep', 'a0d8a23b', null, '82454e31', null, 'COPY_NOT_THE_NEWEST_AT_ITS_ADDRESS%'), ('no code in the quote', 'keep', 'a0d8a23b', null, 'c161445a', null, 'QUOTE_DOES_NOT_PRINT_THE_OWN_CODE%'),
      ('020827B', 'clear', null, '020827B', '3836ff8d', null, 'QUOTE_DOES_NOT_PRINT_ANOTHER_COURSES_CODE%')) z(name, act, item, code, ev, q, want) loop
    r := security.delegated_course_link_decide_v1(c.act, jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('item_id', (select i.id from pipeline.layer4_review_items i where i.id::text like c.item || '%'),
           'course_id', (select x.id from catalogue.courses x where x.course_code = c.code and x.lifecycle_status = 'active'), 'rule', 2, 'evidence_id', (select e.id from pipeline.evidence_artifacts e where e.id::text like c.ev || '%'),
           'quote', (select case when c.q is null then substring(t.output->>'text' from '[A-Za-z][^\n]{12,60}') else substring(t.output->>'text' from '[^\n]{0,60}\n?[^\n]{0,60}' || c.q) end
                       from pipeline.reader_job_results t join pipeline.evidence_artifacts e on e.id = t.evidence_id where e.id::text like c.ev || '%' and t.route = 'page_text_v1' and t.status = 'ok' order by t.recorded_at desc limit 1)))), 's2289 refusal', v_dlg);
    if (r->>'refused')::int <> 1 or r#>>'{items,0,reason}' not like 'REFUSED: ' || c.want then raise exception 's2289 (E): % answers %', c.name, r; end if;
    v_why := v_why || jsonb_build_object(c.name, substr(r#>>'{items,0,reason}', 10, 90));
  end loop;
  -- (G)
  select x.id, x.provider_id into v_course, v_p from catalogue.courses x where x.course_code = '0101676' and x.lifecycle_status = 'active'; execute function_facts into v_pub using array[v_course];
  perform security.reader_rule_set_v1('provider', v_p, 'all', 'not_international_statements', '["international=course is not available for entry to international students", "student_visa=not available for international students intending to study on a student visa", "international=offered to domestic students only", "international=limited to domestic students only"]'::jsonb, 's2289 rolled-back proof');
  r := security.course_not_international_open_v1(v_p, array[v_course], 's2289 rolled-back proof');
  select s.* into v_t from pipeline.course_not_international_statements s join pipeline.course_not_international_items i on i.id = s.item_id where i.course_id = v_course and i.status = 'open' order by s.id limit 1;
  if v_t.id is null then raise exception 's2289 (G): no item opened: %', r; end if;
  v := jsonb_build_array(jsonb_build_object('item_id', v_t.item_id, 'rule', 2, 'evidence_id', v_t.evidence_id, 'quote', v_t.quote));
  if security.delegated_not_international_decide_v1('accept', jsonb_build_array(v->0 || '{"quote": "other words than the item holds"}'), 's2289 words', v_dlg)#>>'{items,0,reason}' not like 'REFUSED: NOT_THE_WORDS_OF_THE_ITEM%' then raise exception 's2289 (G): other words are taken'; end if;
  if security.delegated_not_international_decide_v1('accept', jsonb_build_array(v->0 || jsonb_build_object('evidence_id', (select e.id from pipeline.evidence_artifacts e where e.id::text like 'c161445a%'))), 's2289 copy', v_dlg)#>>'{items,0,reason}' not like 'REFUSED: NOT_THE_WORDS_OF_THE_ITEM%' then raise exception 's2289 (G): another copy is taken'; end if;
  foreach v_clear in array array['accept', 'reject'] loop
    r := security.delegated_not_international_decide_v1(v_clear, v, 's2289 proof of ' || v_clear, v_dlg);
    if (r->>'decided')::int <> 1 or not exists (select 1 from pipeline.course_not_international_items i where i.id = v_t.item_id and i.status = v_clear || 'ed' and i.decided_by = v_actor) then raise exception 's2289 (G): % answers %', v_clear, r; end if;
    if security.delegated_not_international_decide_v1(v_clear, v, 's2289 twice', v_dlg)#>>'{items,0,reason}' not like 'REFUSED: ITEM_NOT_WAITING%' then raise exception 's2289 (G): a settled item is decided again'; end if;
    rc := (r#>>'{items,0,receipt}')::bigint; perform security.delegated_not_international_reverse_v1(rc, 's2289 reverse', v_dlg);
    if (select i.status from pipeline.course_not_international_items i where i.id = v_t.item_id) <> 'open' then raise exception 's2289 (G): the item does not wait again'; end if;
    v_ok := false; begin perform security.delegated_not_international_reverse_v1(rc, 's2289 reverse twice', v_dlg); exception when sqlstate '22023' then v_ok := sqlerrm like 'REFUSED: STALE%'; end;
    if not v_ok then raise exception 's2289 (G): a decision is put back twice'; end if;
  end loop;
  execute function_facts into v_facts2 using array[v_course]; if v_facts2 is distinct from v_pub then raise exception 's2289 (G): a value changed'; end if;
  v_why := v_why || '{"not open item": "accept and reject, each put back; other words and another copy refused"}';

  -- a person's lock, a claim, two universities, the switch
  select i.id::text, i.entity_id into v_item, v_course from pipeline.layer4_review_items i where i.id::text like 'a0d8a23b%';
  v := jsonb_build_array(jsonb_build_object('item_id', v_item, 'rule', 2, 'evidence_id', (select e.id from pipeline.evidence_artifacts e where e.id::text like 'c161445a%'), 'quote', 'any quote of a few words'));
  insert into pipeline.manual_locks (entity, entity_id, field, mode) values ('course', v_course, 'official_url', (select m.mode from pipeline.manual_locks m limit 1));
  if security.delegated_course_link_decide_v1('keep', v, 's2289 lock', v_dlg)#>>'{items,0,reason}' not like 'REFUSED: MANUAL_LOCK%' then raise exception 's2289 (E): a person''s lock is passed'; end if;
  update pipeline.manual_locks m set field = 's2289 none' where m.entity_id = v_course and m.field = 'official_url';
  update pipeline.layer4_review_items i set claimed_at = now() where i.id::text = v_item;
  if security.delegated_course_link_decide_v1('keep', v, 's2289 claim', v_dlg)#>>'{items,0,reason}' not like 'REFUSED: CLAIMED%' then raise exception 's2289 (E): a claimed item is decided'; end if;
  update pipeline.layer4_review_items i set claimed_at = null where i.id::text = v_item;
  v_ok := false; begin perform security.delegated_course_link_decide_v1('clear', v || jsonb_build_array(jsonb_build_object('course_id', (select x.id from catalogue.courses x where x.course_code = '020827B'))), 's2289 two', v_dlg); exception when sqlstate '22023' then v_ok := sqlerrm like '%one university%'; end;
  if not v_ok then raise exception 's2289 (E): two universities in one call'; end if;
  update pipeline.platform_toolset_settings s set value = '0'::jsonb where s.key = 'layer4.delegated_decision_on';
  v_ok := false; begin perform security.delegated_course_link_decide_v1('keep', v, 's2289 off', v_dlg); exception when sqlstate '22023' then v_ok := sqlerrm like 'DELEGATED_ROUTE_OFF%'; end;
  if not v_ok then raise exception 's2289 (E): the route works with its switch off'; end if;
  execute function_facts into v_facts2 using v_ids;
  if v_facts2 is distinct from v_facts then raise exception 's2289 (F): a fee, start or score changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2289: % decisions (keep, accept, replace) settled and put back; cleared and put back: 083580K, %; refused: %; also a person''s lock, a claim, a settled item, two universities, the switch, a second and a stale reverse; no fee, start or score changed', v_n, v_other, v_why;
end $t$;
