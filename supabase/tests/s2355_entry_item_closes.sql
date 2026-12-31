-- Guards: CF-247 s2355 EntryClause-ItemClosesWhenProven (COORD-S1 release 634). Run after its own migration, then rolled back.
--   (A) the writer's test of the offering is the one it had: on courses picked at run time the moved function answers as the statement it replaces;
--   (F) a reading proves the offering for an item only when its mapping version names the view: invented mappings, and every waiting item that rests on another reading stays open;
--   (B) an item that waited only for the offering stops the course while its page does not prove it; with the university's own offering words set, the same course goes on, its text goes live and the item is
--       closed as superseded in the same step, with a receipt; both v3 feeds show the text; the way back puts the item back to waiting;
--   (C) never closed: an item with another reason, one a person holds or has claimed, one that another route made, and one that has already been decided; such a course stays LAYER4_PENDING;
--   (D) when the text is not written, the item stays;
--   (E) no one but the owner may call the new functions.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '105s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_say text[] := '{}'; v_n int := 0; v_yes int := 0; x record; r jsonb; k text; v_item uuid; v_old boolean; v_course uuid; v_prov uuid; v_ev uuid; v_word text; v_why text := '';
  v_p record; v_i pipeline.layer4_review_items%rowtype; v_rcpt bigint; v_key text; v_feed jsonb; v_text text; v_seen int := 0; v_rule bigint;
begin
  -- (A)
  for x in select c.id, c.provider_id pid, g.evidence_id ev from (select distinct on (i.entity_id) i.entity_id id from pipeline.layer4_review_items i where i.field_code = 'course_entry_clause' and i.status = 'pending'
              union select q.course_id from (select z.course_id from catalogue.course_entry_requirements z where z.status = 'active' and z.provenance->>'contract' = 's2226' order by z.created_at desc limit 40) q) s
            join catalogue.courses c on c.id = s.id cross join lateral (select gg.evidence_id from pipeline.coverage_course_pages gg where gg.course_id = c.id and gg.status = 'bound' order by gg.bound_at desc nulls last limit 1) g loop
    exit when clock_timestamp() > v_t0 + interval '20 seconds';
    select exists (select 1 from pipeline.reader_job_results rr join pipeline.evidence_artifacts a on a.id = rr.evidence_id where rr.evidence_id = x.ev and rr.route = 'fields_v1' and rr.status = 'ok' and rr.evidence_sha256 is not distinct from a.content_hash
                     and jsonb_path_exists(rr.output, '$.d74_proof.rows[*].checks ? (@.international_view == true)')) or security.page_offer_words_v1(x.pid, x.ev) is not null into v_old;
    if (security.entry_offering_proved_v1(x.pid, x.ev, x.ev) is not null) <> v_old then raise exception '(A) the moved test differs for %', x.id; end if;
    v_n := v_n + 1; v_yes := v_yes + v_old::int;
  end loop;
  if v_n < 20 then raise exception 's2355 setup: % courses', v_n; end if;
  v_say := v_say || format('(A) %s courses, %s offered', v_n, v_yes);

  -- (F)
  for x in select * from (values ('no view', '{}'::jsonb, false), ('none', '{"page_view": {"type": "none"}}', false), ('none with a marker, which the reader does not ask', '{"page_view": {"type": "none", "marker": "For AAA students"}}', false),
      ('not found', '{"page_view": {"type": "not_found"}}', false), ('an address part without its value', '{"page_view": {"type": "intl_url"}}', false), ('an address part', '{"page_view": {"type": "intl_url", "suffix": "/int/"}}', true),
      ('a click without a marker', '{"page_view": {"type": "click", "selector": "#a"}}', false), ('a click with the general word', jsonb_build_object('page_view', jsonb_build_object('type', 'click', 'marker', security.toolset_setting('pipeline', 'uniscout.default_marker') #>> '{}')), false),
      ('a query with its own marker', '{"page_view": {"type": "query", "query": "a=b", "marker": "AAA fee"}}', true), ('a data address', '{"page_view": {"type": "data_path", "template": "/a/{slug}"}}', true)) q(n, v, want) loop
    if security.mapping_names_view_v1(x.v) is distinct from x.want then raise exception '(F) %: %', x.n, security.mapping_names_view_v1(x.v); end if;
  end loop;
  v_n := 0; v_yes := 0; v_seen := 0;
  for x in select i.id, c.id course, c.provider_id pid, g.evidence_id ev, security.entry_offering_proved_v1(c.provider_id, g.evidence_id, g.evidence_id) writer, security.page_offer_words_v1(c.provider_id, g.evidence_id) words, security.entry_offering_view_proved_v1(c.provider_id, g.evidence_id) named,
                  security.entry_clause_item_settled_v1(i.id) settled
             from pipeline.layer4_review_items i join catalogue.courses c on c.id = i.entity_id and c.lifecycle_status = 'active' cross join lateral (select gg.evidence_id from pipeline.coverage_course_pages gg where gg.course_id = c.id and gg.status = 'bound' order by gg.bound_at desc nulls last limit 1) g
            where i.field_code = 'course_entry_clause' and i.status = 'pending' and i.escalation_reason ~ 'INTERNATIONAL_OFFERING_NOT_PROVEN' loop
    if x.settled and x.words is null and not x.named then raise exception '(F) % is settled on a reading that names no view', x.id; end if;
    if x.named and x.writer is null then raise exception '(F) % is proved for the item and not for the writer', x.id; end if;
    v_yes := v_yes + (x.words is not null)::int; v_seen := v_seen + (x.words is null and x.settled)::int;
    if x.writer is not null and x.words is null and not x.named then
      v_n := v_n + 1;
      if v_n <= 3 then
        select p.reason into k from security.admit_now_entry_clause_proofs_v1(array[x.course]) p;
        if k <> 'LAYER4_PENDING' then raise exception '(F) a course that rests on such a reading answers %', k; end if;
      end if;
    end if;
  end loop;
  v_say := v_say || format('(F) 10 mappings; waiting items: %s by the page''s own words, %s by a reading that names the view, %s on another reading stay open', v_yes, v_seen, v_n);
  v_seen := 0;

  -- (B) a waiting item whose course's page does not prove the offering; its own words, invented as a rule here, prove it
  for x in select i.id item, c.id course, c.provider_id pid, c.stable_key from pipeline.layer4_review_items i join catalogue.courses c on c.id = i.entity_id and c.lifecycle_status = 'active'
            where i.field_code = 'course_entry_clause' and i.status = 'pending' and i.escalation_reason ~ 'INTERNATIONAL_OFFERING_NOT_PROVEN' order by md5(i.id::text) loop
    exit when clock_timestamp() > v_t0 + interval '55 seconds';
    v_seen := v_seen + 1; v_rule := null;
    select p.reason into k from security.admit_now_entry_clause_proofs_v1(array[x.course]) p;
    if not security.entry_clause_item_settled_v1(x.item) then
      if k <> 'LAYER4_PENDING' then raise exception '(B) a course whose page does not prove the offering answers %', k; end if;
      select g.evidence_id into v_ev from pipeline.coverage_course_pages g where g.course_id = x.course and g.status = 'bound' order by g.bound_at desc nulls last limit 1;
      select substring(rr.output->>'text' from '[A-Za-z]{6,}') into v_word from pipeline.reader_job_results rr where rr.evidence_id = v_ev and rr.route = 'page_text_v1' and rr.status = 'ok' order by rr.recorded_at desc limit 1;
      continue when v_word is null;
      update pipeline.reader_rules q set state = 'retired' where q.provider_id = x.pid and q.field = 'aer' and q.rule_key = 'international_offer_patterns' and q.state = 'active';
      insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason) values ('provider', x.pid, 'aer', 'international_offer_patterns', jsonb_build_array(v_word), 'active', 'rolled-back test s2355') returning id into v_rule;
    end if;
    select * into v_p from security.admit_now_entry_clause_proofs_v1(array[x.course]) p;
    v_why := left(v_why || ' ' || coalesce(v_p.reason, '-'), 900);
    continue when v_p.reason <> 'ROW_VERIFIED';
    v_course := x.course; v_item := x.item; v_prov := x.pid; v_key := x.stable_key; exit;
  end loop;
  if v_course is null then raise exception 's2355 setup: % items, no course goes on:%', v_seen, v_why; end if;

  -- (C) each in its own undone step
  for x in select * from (values
      ('another reason', 'escalation_reason', 'Course entry clause (s2226): OFFERING_ONLINE_ONLY; a person decides before any row is written'), ('held by a person', 'assigned_to', null), ('claimed', 'claimed_at', null),
      ('made by another route', 'route', null)) q(n, col, val) loop
    begin
      update pipeline.layer4_review_items i set escalation_reason = case when x.col = 'escalation_reason' then x.val else i.escalation_reason end, assigned_to = case when x.col = 'assigned_to' then gen_random_uuid() else i.assigned_to end,
             claimed_at = case when x.col = 'claimed_at' then now() else i.claimed_at end, layer3_state = case when x.col = 'route' then '{"route": "another"}'::jsonb else i.layer3_state end where i.id = v_item;
      if security.entry_clause_item_settled_v1(v_item) then raise exception '(C) %: the item is settled', x.n; end if;
      select p.reason into k from security.admit_now_entry_clause_proofs_v1(array[v_course]) p;
      if k <> 'LAYER4_PENDING' then raise exception '(C) %: the course answers %', x.n, k; end if;
      if security.entry_clause_item_close_v1(v_course, null, 'rolled-back test s2355') is not null then raise exception '(C) %: the item is closed', x.n; end if;
      raise exception 's2355:undo';
    exception when others then if sqlerrm <> 's2355:undo' and sqlerrm !~ 'foreign key' then raise; end if; end;
  end loop;
  -- (D)
  if security.entry_clause_item_close_v1(v_course, null, 'rolled-back test s2355') is not null then raise exception '(D) an item is closed without a live text'; end if;
  r := security.course_entry_clause_submit_v1(v_course, v_p.evidence_id, v_p.start_at, v_p.clause_length, v_p.clause, 'rolled-back test s2355', true);
  if r->>'outcome' <> 'write' or (select i.status from pipeline.layer4_review_items i where i.id = v_item) <> 'pending' then raise exception '(D) a preview gives % and leaves the item %', r, (select i.status from pipeline.layer4_review_items i where i.id = v_item); end if;
  v_say := v_say || '(C) another reason, a person''s, a claimed and another route''s item stay; (D) without a written text the item stays'::text;

  -- the write
  r := security.admit_now_entry_clause_v1(array[v_course], 'rolled-back test s2355');
  if r #>> '{rows,0,outcome}' <> 'ADMITTED' or r #>> '{rows,0,closed_items,0,item}' is distinct from v_item::text then raise exception '(B) the writer answers %', r->'rows'; end if;
  set constraints all immediate;
  select * into v_i from pipeline.layer4_review_items i where i.id = v_item;
  v_rcpt := (r #>> '{rows,0,closed_items,0,receipt_id}')::bigint;
  if v_i.status <> 'superseded' or v_i.decided_at is null or not exists (select 1 from pipeline.layer4_supersessions s where s.id = v_rcpt and s.item_id = v_item and s.reason = 'covered_by_active' and s.evidence->>'row_id' = r #>> '{rows,0,row_id}' and s.reversed_at is null) then
    raise exception '(B) the item is % with receipt %', v_i.status, v_rcpt; end if;
  if (select count(*) from pipeline.layer4_review_items i where i.entity_id = v_course and i.field_code = 'course_entry_clause' and i.status = 'pending') <> 0 then raise exception '(B) an item still waits'; end if;
  v_text := regexp_replace(btrim(v_p.clause), '[[:space:]]+', ' ', 'g');
  foreach k in array array['website', 'zoho'] loop
    v_feed := case k when 'website' then public.website_v3_course(v_key) else public.zoho_v3_course(v_key) end;
    if v_feed ? 'error' then v_say := v_say || format('(B) not in the %s feed', k); continue; end if;
    if regexp_replace(btrim(coalesce(v_feed #>> '{item,entry,requirements_note}', '')), '[[:space:]]+', ' ', 'g') <> v_text then raise exception '(B) the % feed shows %', k, left(v_feed #>> '{item,entry,requirements_note}', 200); end if;
  end loop;
  -- the way back, as a Platform Admin
  select ur.user_id into v_ev from security.user_roles ur join security.roles ro on ro.code = ur.role_code and ro.status = 'active' where coalesce(ro.access_rank, ro.rank) >= 6 and (ur.expires_at is null or ur.expires_at > now()) order by ur.user_id limit 1;  -- fixed: the Platform Admin's rank
  perform set_config('request.jwt.claims', json_build_object('sub', v_ev, 'role', 'authenticated')::text, true);
  if coalesce(security.current_role_rank(), 0) >= 6 then
    perform security.layer4_supersession_reverse_v1(v_rcpt, 'rolled-back test s2355');
    if (select i.status from pipeline.layer4_review_items i where i.id = v_item) <> 'pending' then raise exception '(B) the way back leaves the item closed'; end if;
    v_say := v_say || '(B) the way back is exact'::text;
  else v_say := v_say || '(B) way back not run: no Platform Admin session here'::text; end if;
  v_say := v_say || format('(B) one of %s waiting items: text live, item closed, receipt %s', v_seen, v_rcpt);

  -- (E)
  foreach k in array array['security.mapping_names_view_v1(jsonb)', 'security.entry_offering_view_proved_v1(uuid,uuid)', 'security.entry_offering_proved_v1(uuid,uuid,uuid)', 'security.entry_clause_item_settled_v1(uuid)', 'security.entry_clause_item_close_v1(uuid,uuid,text)'] loop
    if has_function_privilege('anon', k, 'execute') or has_function_privilege('authenticated', k, 'execute') or has_function_privilege('service_role', k, 'execute') then raise exception '(E) % may be called by others', k; end if;
  end loop;
  raise exception 'CF-DBTEST-PASSED s2355 in % s: %', round(extract(epoch from clock_timestamp() - v_t0)::numeric, 1), array_to_string(v_say, '; ');
end $t$;
