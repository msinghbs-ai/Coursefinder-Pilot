-- CF-247 s2355 EntryClause-ItemClosesWhenProven (named by COORD-S1, release 634; author lane S1-Build-2; S1-Build numbers, merges and deploys). Database only. Generic engine: no university, course or phrase here.
--   A course's entry text goes to a person (Layer 4) when its page does not prove that the course is open to international students. When the page proves it later (a new reading, or the university's own offering
--   words, s2337), the waiting item kept the course held LAYER4_PENDING for good, although nothing was left to decide.
--   Now such an item no longer stops the course: the proofs go on, and in the step in which the writer puts the text live, the item is closed as superseded, with a receipt in pipeline.layer4_supersessions.
--   The way back is the route that exists: security.layer4_supersession_reverse_v1. If the text is not written, the item stays as it is.
--   Never: an item with any other reason (online only, another live text, the page not proved); an item a person holds, has claimed or has decided anything on; an offering that is online only.
--   What proves the offering for a waiting item: the page's own words, or a fields reading made with a mapping version that names the international view. A version that names none makes the reader say yes for
--   every page, so such a reading closes nothing (S1-Acceptance, 31 Dec 2026 17:00). The writer's own test is wider; it moves, unchanged, into security.entry_offering_proved_v1.
-- G3 untouched. No setting, job, cron or rule value. Nothing dropped or deleted. No temporary objects. No item is closed by this file. Spend: none.
-- Replaces: three functions in place, named in the pre-flight below
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2355-entry-item-closes-contract.spec.mjs; rolled-back database test supabase/tests/s2355_entry_item_closes.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $pre$
declare f record;
begin
  for f in select * from (values
      ('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', '4e4fd05603ba202551b6e788b2e051f6'),
      ('security.admit_now_entry_clause_proofs_v1(uuid[])', 'e247b2f541c99fcdcd109cc204d67478'),
      ('security.admit_now_entry_clause_v1(uuid[],text)', 'af22f0618eb8f32d1e5b084ead5c6334')) v(sig, want) loop
    if (select md5(prosrc) from pg_proc where oid = f.sig::regprocedure) is distinct from f.want then raise exception 's2355 pre-flight: % is not the definition this change edits', f.sig; end if;
  end loop;
end $pre$;

create function security.mapping_names_view_v1(p_mapping jsonb)
 returns boolean language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2355: does a mapping say how its international view is told apart, so that a reading's international_view means something? As the reader decides it (internationalView in ondemand.ts): a data address; an
  -- address suffix; or, for any other named view, a marker of its own. Without one the reader answers yes for every page that prints the general word (setting uniscout.default_marker)
  select coalesce(case lower(coalesce(v.pv->>'type', ''))
           when '' then false when 'none' then false when 'not_found' then false
           when 'data_path' then nullif(btrim(v.pv->>'template'), '') is not null
           when 'intl_url' then nullif(btrim(v.pv->>'suffix'), '') is not null
           else nullif(btrim(v.pv->>'marker'), '') is not null and lower(btrim(v.pv->>'marker')) is distinct from lower(btrim(security.toolset_setting('pipeline', 'uniscout.default_marker') #>> '{}')) end, false)
    from (select case when jsonb_typeof(p_mapping->'page_view') = 'object' then p_mapping->'page_view' else '{}'::jsonb end pv) v
$function$;

create function security.entry_offering_view_proved_v1(p_provider uuid, p_evidence uuid)
 returns boolean language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2355: a fields reading on this copy's own bytes proves the international view, and it was read with a saved mapping version that names the view. A reading whose version is not known proves nothing here
  select exists (select 1 from pipeline.reader_job_results r join pipeline.evidence_artifacts a on a.id = r.evidence_id join pipeline.reader_job_manifests f on f.job_id = r.job_id
    cross join lateral jsonb_array_elements(case when jsonb_typeof(f.mappings) = 'array' then f.mappings else '[]'::jsonb end) m(v)
    join pipeline.uni_adapter_mapping_versions g on g.provider_id = p_provider and g.version::text = m.v->>'mapping_version'
   where r.evidence_id = p_evidence and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from a.content_hash and m.v->>'provider_id' = p_provider::text
     and jsonb_path_exists(r.output, '$.d74_proof.rows[*].checks ? (@.international_view == true)') and security.mapping_names_view_v1(g.mapping))
$function$;

create function security.entry_offering_proved_v1(p_provider uuid, p_evidence uuid, p_bound uuid)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2355: is a course offered to international students, by the entry clause writer's own test (moved here from security.course_entry_clause_submit_v1, unchanged, so that it stands in one place)?
-- A fields reading on the copy's own bytes, or on the course's bound copy; or the page's own words (s2337). Null: not proved
declare v_words text;
begin
  if exists (select 1 from pipeline.reader_job_results r join pipeline.evidence_artifacts a on a.id = r.evidence_id
              where r.evidence_id in (p_evidence, p_bound) and r.route = 'fields_v1' and r.status = 'ok'
                and r.evidence_sha256 is not distinct from a.content_hash
                and jsonb_path_exists(r.output, '$.d74_proof.rows[*].checks ? (@.international_view == true)')) then return jsonb_build_object('basis', 'fields_reading'); end if;
  v_words := coalesce(security.page_offer_words_v1(p_provider, p_evidence), security.page_offer_words_v1(p_provider, p_bound));
  return case when v_words is not null then jsonb_build_object('basis', 'offer_words', 'words', v_words) end;
end $function$;

create function security.entry_clause_item_settled_v1(p_item uuid)
 returns boolean language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2355 EntryClause-ItemClosesWhenProven: did this waiting entry clause item wait only for the proof of the offering, and does the course's own page prove it now? Proved here is stricter than the writer's own
-- test: the page's own words, or a reading whose mapping version names the international view; a reading under a version that names none says yes for every page. Never an item with another reason, one a
-- person holds or has claimed or decided anything on, one whose text a person changed, or an offering that is online only
declare i record; v_provider uuid; v_bound uuid;
begin
  select x.* into i from pipeline.layer4_review_items x where x.id = p_item;
  if i.id is null or i.status <> 'pending' or i.field_code <> 'course_entry_clause' or i.entity_type <> 'course' or i.assigned_to is not null or i.claimed_at is not null or i.decided_at is not null
     or i.layer3_state->>'route' is distinct from 'security.course_entry_clause_submit_v1'
     or i.escalation_reason !~ '^Course entry clause [(]s2226[)]: INTERNATIONAL_OFFERING_NOT_PROVEN;'
     or exists (select 1 from pipeline.layer4_decisions d where d.review_item_id = i.id) then return false; end if;
  select c.provider_id into v_provider from catalogue.courses c where c.id = i.entity_id and c.lifecycle_status = 'active';
  if v_provider is null then return false; end if;
  select g.evidence_id into v_bound from pipeline.coverage_course_pages g where g.course_id = i.entity_id and g.status = 'bound' order by g.bound_at desc nulls last limit 1;
  return v_bound is not null and (security.page_offer_words_v1(v_provider, v_bound) is not null or security.entry_offering_view_proved_v1(v_provider, v_bound)) and not security.course_online_only_v1(i.entity_id, array[v_bound]);
end $function$;

create function security.entry_clause_item_close_v1(p_course uuid, p_row uuid, p_reason text)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2355: closes a course's waiting entry clause items that waited only for the proof of the offering, now that its entry text is live: status superseded, never approved or rejected, with a receipt in
-- pipeline.layer4_supersessions. The way back is security.layer4_supersession_reverse_v1(<receipt id>, <reason>). Called by the writer in the step that writes the text (p_row), or finds it live already (null)
declare i record; v_row uuid := p_row; v_id bigint; v_out jsonb := '[]'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if v_row is null then
    select q.id into v_row from catalogue.course_entry_requirements q where q.course_id = p_course and q.status = 'active' and q.kind = 'prior_qualification' and q.provenance->>'contract' = 's2226' order by q.created_at desc limit 1;
  end if;
  if not exists (select 1 from catalogue.course_entry_requirements q where q.id = v_row and q.course_id = p_course and q.status = 'active') then return null; end if;
  for i in select x.id, x.entity_type, x.entity_id, x.field_code, x.escalation_reason from pipeline.layer4_review_items x
            where x.entity_type = 'course' and x.entity_id = p_course and x.field_code = 'course_entry_clause' and x.status = 'pending' order by x.id for update loop
    continue when not security.entry_clause_item_settled_v1(i.id);
    update pipeline.layer4_review_items x set status = 'superseded', decided_at = now(),
           change_control_ref = coalesce(x.change_control_ref || '; ', '') || 'CF-247 s2355: the offering is proved and the entry text is live (covered_by_active)' where x.id = i.id and x.status = 'pending';
    continue when not found;
    insert into pipeline.layer4_supersessions (item_id, field_code, entity_type, entity_id, reason, evidence, mode)
    values (i.id, i.field_code, i.entity_type, i.entity_id, 'covered_by_active',
            jsonb_build_object('by', 'security.entry_clause_item_close_v1', 'table', 'catalogue.course_entry_requirements', 'row_id', v_row, 'waited_for', i.escalation_reason, 'reason', p_reason,
                               'reverse', 'security.layer4_supersession_reverse_v1(<receipt id>, <reason>)', 'decision', 'COORD-S1 release 634 section 2 (EntryClause-ItemClosesWhenProven)'), 'reconcile') returning id into v_id;
    update pipeline.layer4_item_readiness z set item_status = 'superseded', readiness = 'closed', classified_at = now() where z.item_id = i.id;
    v_out := v_out || jsonb_build_object('item', i.id, 'receipt_id', v_id);
  end loop;
  return nullif(v_out, '[]'::jsonb);
end $function$;

do $grants$
declare f text;
begin
  for f in select v.sig from (values ('security.mapping_names_view_v1(jsonb)'), ('security.entry_offering_view_proved_v1(uuid,uuid)'), ('security.entry_offering_proved_v1(uuid,uuid,uuid)'), ('security.entry_clause_item_settled_v1(uuid)'), ('security.entry_clause_item_close_v1(uuid,uuid,text)')) v(sig) loop
    execute format('revoke all on function %s from public, anon, authenticated, service_role', f);
  end loop;
end $grants$;

do $edit$
declare e record; d text;
begin
  for e in select * from (values
    ('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', $x$  v_words text;  -- CF-247 s2337: the page's own words that prove the offering
$x$,
      $x$  v_words text;  -- CF-247 s2337: the page's own words that prove the offering
  v_offer jsonb; v_closed jsonb;  -- CF-247 s2355
$x$),
    ('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', $x$  select exists (select 1 from pipeline.reader_job_results r join pipeline.evidence_artifacts a on a.id = r.evidence_id
                  where r.evidence_id in (e.id, v_bound_ev) and r.route = 'fields_v1' and r.status = 'ok'
                    and r.evidence_sha256 is not distinct from a.content_hash
                    and jsonb_path_exists(r.output, '$.d74_proof.rows[*].checks ? (@.international_view == true)')) into v_intl;
  if not v_intl then  -- CF-247 s2337: or the page says so in the university's own words
    v_words := coalesce(security.page_offer_words_v1(c.provider_id, e.id), security.page_offer_words_v1(c.provider_id, v_bound_ev)); v_intl := v_words is not null;
  end if;
$x$,
      $x$  -- (CF-247 s2337: or the page says so in the university's own words); CF-247 s2355: one test, which a waiting item is asked too
  v_offer := security.entry_offering_proved_v1(c.provider_id, e.id, v_bound_ev); v_intl := v_offer is not null; v_words := v_offer->>'words';
$x$),
    ('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', $x$              and q.description = v_clause) then
    return jsonb_build_object('ok', true, 'outcome', 'already', 'basis', v_basis);
$x$,
      $x$              and q.description = v_clause) then
    if not p_preview then v_closed := security.entry_clause_item_close_v1(c.id, null, v_reason); end if;  -- CF-247 s2355
    return jsonb_strip_nulls(jsonb_build_object('ok', true, 'outcome', 'already', 'basis', v_basis, 'closed_items', v_closed));
$x$),
    ('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', $x$  v_pub := security.gdam_publish_v1(array[c.id], 'courses', 'entry');
$x$,
      $x$  v_closed := security.entry_clause_item_close_v1(c.id, (v_row->>'id')::uuid, v_reason);  -- CF-247 s2355: the item that waited only for this proof, in the same step
  v_pub := security.gdam_publish_v1(array[c.id], 'courses', 'entry');
$x$),
    ('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', $x$'second_rows', v_second, 'publish', v_pub);
end $x$,
      $x$'second_rows', v_second, 'publish', v_pub, 'closed_items', v_closed);
end $x$),
    ('security.admit_now_entry_clause_proofs_v1(uuid[])', $x$i.field_code = 'course_entry_clause' and i.status = 'pending') then 'LAYER4_PENDING'$x$,
      $x$i.field_code = 'course_entry_clause' and i.status = 'pending'
                      and not security.entry_clause_item_settled_v1(i.id)) then 'LAYER4_PENDING'  -- CF-247 s2355: not one that waited only for an offering proved by now$x$),
    ('security.admit_now_entry_clause_v1(uuid[],text)', $x$'review_item_id', v_res->>'review_item_id',
$x$,
      $x$'review_item_id', v_res->>'review_item_id', 'closed_items', v_res->'closed_items',  -- CF-247 s2355
$x$)
    ) v(sig, was, now_is) loop
    d := pg_get_functiondef(e.sig::regprocedure);
    if (length(d) - length(replace(d, e.was, ''))) <> length(e.was) then raise exception 's2355: a statement to change is not found exactly once in %: %', e.sig, left(e.was, 80); end if;
    execute replace(d, e.was, e.now_is);
  end loop;
end $edit$;

do $post$
declare f record;
begin
  for f in select * from (values
      ('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', '3dc871871d9eeb3c8221c910fefdee1f'),
      ('security.admit_now_entry_clause_proofs_v1(uuid[])', '14ed69fcd24aba730f33549d710b829a'),
      ('security.admit_now_entry_clause_v1(uuid[],text)', 'd2e12d5f70d162f6bc52b4e2e97fd169'),
      ('security.mapping_names_view_v1(jsonb)', 'b552fe8cf09d6a8b5d5aabea36d5d3c6'),
      ('security.entry_offering_view_proved_v1(uuid,uuid)', 'f1689d5d4c9462954ec1bd782e1e9129'),
      ('security.entry_offering_proved_v1(uuid,uuid,uuid)', '787a2b04aeec20626332f7aae815b7b9'),
      ('security.entry_clause_item_settled_v1(uuid)', '38478b081cea21f1b166dccee4d4e8a0'),
      ('security.entry_clause_item_close_v1(uuid,uuid,text)', '687edb31acd7a83c91c94ab221731d84')) v(sig, want) loop
    if (select md5(prosrc) from pg_proc where oid = f.sig::regprocedure) is distinct from f.want then raise exception 's2355 read-back: % is not the definition of this change', f.sig; end if;
    if has_function_privilege('anon', f.sig, 'execute') or has_function_privilege('authenticated', f.sig, 'execute') then raise exception 's2355 read-back: % is open to callers', f.sig; end if;
  end loop;
end $post$;
