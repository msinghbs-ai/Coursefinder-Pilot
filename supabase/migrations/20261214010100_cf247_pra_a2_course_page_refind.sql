-- CF-247 v7.2 PR-A A2 (Platform Admin, approved by name 9 Dec 2026 17:45 AEDT; admin docs/platform/globaled-pim/v7.2/PR-PLAN.md; closes
--   ADMITTANCE-FLOW G1 and PLATFORM-WIDE-ITEMS P2): a course-scoped page re-find. A lane could not swap a course's wrongly bound page (bound by a
--   title match, or not bound at all) for the course's own page without a person's Add page or a provider-wide re-find (CQU: 9 test courses
--   bound to pages that hold only a lead-in, the requirement being on the university's own handbook page).
--   security.course_page_refind_v1(course, reason, apply) works on ONE course:
--   - candidates are the university's own stored pages (own host, a page_text_v1 reading of the same stored copy), captured for one of its
--     courses or for the university, never a domestic view (security.d74_domestic_course_url_v2) or a page refused for this course
--     (security.page_refused_v1);
--   - a candidate is proven for the course by (GOLD2, in this order): cricos_code, the page prints the course's CRICOS code and names no other
--     active course of the university; own_code_address, the address carries the university's own course code (every pattern of the active
--     mapping's identity.course_code_pattern and reader rule all.course_code_patterns) and that code is this course's provider_course_code alone;
--     own_code_printed, the page prints that code as a word and no other course's CRICOS. The proofs honour reader rule all.official_link_bases
--     (cricos_code; adapter_code for both own-code proofs);
--   - the course's binding is replaced only when it is not already proven (identity cricos_code, adapter_code, nzqa_code or manual) and was not
--     set by a person (basis manual), and the course is not locked (official_url, course_url, all);
--   - the pages of the best proof are taken one per address (the newest capture). Two or more different proven pages are chosen between only by
--     the university's reader rule all.course_page_preference (new, no value: address patterns in order; the first pattern that matches exactly
--     one proven page chooses it). Otherwise two or more proven pages, or a page that prints this course's CRICOS beside another course's,
--     raise a Layer 4 official_course_link item and change nothing;
--   - applying rebinds the page through security.course_page_rebind_v1, sets the proven identity and evidence, makes the new address the course's
--     only active official link (the old ones inactive), and writes a pilot_write_v1 receipt; every change is logged in
--     pipeline.course_page_refinds (new) and is reversed with security.course_page_refind_reverse_v1. Any guard that refuses the binding or the
--     link (refused host, held link, identity check) rolls the whole change back and is reported, never forced;
--   - security.course_page_refind_report_v1(provider) lists, without changing anything, what the re-find would do for each course of a
--     university whose binding is not proven (batch.course_page_refind_report courses at most, a setting).
-- Replaces: nothing (a person's Add page and the provider-wide security.page_refind_start_v1 are unchanged).
-- Retires: nothing.
-- G1: no job (on demand, one course at a time). G2: one setting, one reader rule key. G3: no consumer object. Rule 0: no university, address, code or pattern in this
-- file. Nothing dropped or deleted. No spend (stored copies only).

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'batch.course_page_refind_report', 'Course page re-find: courses a report', 'Courses of one university the re-find report looks at in one call (nothing is changed by the report).', 'number', '200', 1, 2000, 'courses', 3697, 'Links', 'security.course_page_refind_report_v1', 'v7.2 PR-A A2')
on conflict (toolset_key, key) do nothing;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('all', 'course_page_preference', 'Course page of record, when several own pages prove a course',
   'Address patterns (regular expressions), in order. When two or more of the university''s own stored pages prove the same course (by CRICOS or its own course code), the course page re-find takes the page whose address matches the first pattern that matches exactly one of them. No value, or no single match: a person decides in Layer 4. Set per university.',
   'regex_list', null, 0, 'patterns', 'security.course_page_refind_v1', true, 82, 'v7.2 PR-A A2')
on conflict (field, rule_key) do nothing;

create table if not exists pipeline.course_page_refinds (
  id bigint generated always as identity primary key,
  course_id uuid not null,
  provider_id uuid not null,
  outcome text not null,
  proof text,
  old_url text,
  old_basis text,
  old_identity_basis text,
  old_evidence_id uuid,
  old_link_ids uuid[] not null default '{}',
  new_url text,
  evidence_id uuid,
  new_link_id uuid,
  layer4_item uuid,
  candidates jsonb not null default '[]'::jsonb,
  reason text not null,
  actor text,
  created_at timestamptz not null default now(),
  reversed_at timestamptz,
  reverse_reason text
);
comment on table pipeline.course_page_refinds is 'v7.2 PR-A A2: each course-scoped page re-find that changed a course''s page or raised a Layer 4 item: the old binding and links, the proven new page (proof, evidence), the new link, the candidates, and its reversal (security.course_page_refind_reverse_v1).';
create index if not exists course_page_refinds_course_idx on pipeline.course_page_refinds (course_id, created_at desc);
alter table pipeline.course_page_refinds enable row level security;
revoke all on pipeline.course_page_refinds from anon, authenticated;

-- the university's own course code in an address, by every pattern it has (mapping identity patterns, then each reader rule pattern)
create or replace function security.course_code_from_url_v1(p_provider uuid, p_url text)
returns text
language sql
stable
security definer
set search_path to ''
as $function$
  select upper(c) from (
    select substring(coalesce(p_url, '') from pat) c, o
      from (select nullif(btrim(security.d74_active_mapping_v1(p_provider, 'fees') #>> '{identity,course_code_pattern}'), '') pat, 0 o
            union all select nullif(btrim(security.d74_active_mapping_v1(p_provider, 'intakes') #>> '{identity,course_code_pattern}'), ''), 1
            union all select e, 1 + n from jsonb_array_elements_text(coalesce(security.reader_rule_v1(p_provider, 'all', 'course_code_patterns', '[]'::jsonb), '[]'::jsonb)) with ordinality t(e, n)) p
     where pat is not null) x
   where c is not null and c <> '' order by o limit 1
$function$;
comment on function security.course_code_from_url_v1(uuid, text) is
  'v7.2 PR-A A2: the university''s own course code an address carries, by the first of its patterns that matches (active mapping identity.course_code_pattern, then reader rule all.course_code_patterns), upper case; null when none matches.';
revoke all on function security.course_code_from_url_v1(uuid, text) from public, anon, authenticated;
grant execute on function security.course_code_from_url_v1(uuid, text) to service_role;

create or replace function security.course_page_refind_v1(p_course uuid, p_reason text, p_apply boolean default true, p_actor text default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_pid uuid; v_cricos text; v_bases text[]; g record; v_cands jsonb; v_best jsonb; v_keys int; v_conflict jsonb; v_item uuid; v_log bigint;
  v_old_links uuid[]; v_link uuid; v_src uuid; v_ev bigint; v_ident text; v_rebind text; v_state record; v_top jsonb; v_pat text; v_n int; v_pick jsonb; v_pref text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required'; end if;
  select c.provider_id, (select upper(btrim(cr.registration_code)) from catalogue.course_registrations cr where cr.course_id = c.id and lower(cr.scheme) = 'cricos' limit 1)
    into v_pid, v_cricos from catalogue.courses c where c.id = p_course and c.lifecycle_status = 'active';
  if v_pid is null then return jsonb_build_object('course_id', p_course, 'outcome', 'course_not_active'); end if;
  if exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = p_course and l.field in ('official_url', 'course_url', 'all')) then
    return jsonb_build_object('course_id', p_course, 'outcome', 'locked'); end if;
  select p.url, p.basis, p.identity_basis, p.evidence_id, p.status into g from pipeline.coverage_course_pages p where p.course_id = p_course;
  if g.status = 'bound' and (coalesce(g.identity_basis, '') in ('cricos_code', 'adapter_code', 'nzqa_code', 'manual') or coalesce(g.basis, '') = 'manual') then
    return jsonb_build_object('course_id', p_course, 'outcome', 'already_proven', 'url', g.url, 'identity_basis', g.identity_basis, 'basis', g.basis); end if;
  v_bases := security.official_link_bases_v1(v_pid);

  -- the course's own stored pages, each with its proof (or its conflict)
  with own as (
    select ci.identifier code from catalogue.course_identifiers ci
     where ci.course_id = p_course and ci.scheme = 'provider_course_code'
       and not exists (select 1 from catalogue.course_identifiers o join catalogue.courses c3 on c3.id = o.course_id and c3.lifecycle_status = 'active'
                        where o.provider_id = v_pid and o.scheme = 'provider_course_code' and o.identifier = ci.identifier and o.course_id <> p_course)),
  ents as (select c2.id from catalogue.courses c2 where c2.provider_id = v_pid union all select v_pid),
  pages as (
    select e.id evidence_id, btrim(e.source_url) url, e.captured_at, r.output,
           array(select distinct upper(x->>'code') from jsonb_array_elements(case when jsonb_typeof(r.output->'codes') = 'array' then r.output->'codes' else '[]'::jsonb end) x
                  where coalesce(x->>'kind', 'cricos') = 'cricos') codes
      from pipeline.evidence_artifacts e
      join lateral (select x.output from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'page_text_v1' and x.status = 'ok'
                      and x.evidence_sha256 is not distinct from e.content_hash order by x.recorded_at desc limit 1) r on true
     where e.entity_id in (select id from ents) and e.storage_path is not null
       and security.provider_page_host_v1(v_pid, e.source_url) = 'own'
       and not security.d74_domestic_course_url_v2(v_pid, e.source_url)
       and not security.page_refused_v1(p_course, e.source_url)),
  judged as (
    select p.*, security.course_code_from_url_v1(v_pid, p.url) addr_code,
           (select array_agg(distinct cr.course_id) from catalogue.course_registrations cr join catalogue.courses c2 on c2.id = cr.course_id
             where c2.provider_id = v_pid and c2.lifecycle_status = 'active' and lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = any (p.codes)) named
      from pages p),
  proofs as (
    select j.*,
           case
             when 'cricos_code' = any (v_bases) and v_cricos is not null and v_cricos = any (j.codes) and j.named = array[p_course] then 'cricos_code'
             when 'adapter_code' = any (v_bases) and j.addr_code is not null and j.addr_code in (select upper(code) from own)
                  and (j.named is null or j.named = array[p_course]) then 'own_code_address'
             when 'adapter_code' = any (v_bases) and (j.named is null or j.named = array[p_course])
                  and exists (select 1 from own o where coalesce(j.output->>'text', '') ~ ('(^|[^[:alnum:]])' || regexp_replace(o.code, '([^[:alnum:]])', '\\\1', 'g') || '($|[^[:alnum:]])')) then 'own_code_printed'
           end proof,
           (v_cricos is not null and v_cricos = any (j.codes) and cardinality(coalesce(j.named, '{}')) > 1) conflict
      from judged j)
  select coalesce(jsonb_agg(jsonb_build_object('url', x.url, 'proof', x.proof, 'evidence_id', x.evidence_id, 'captured_at', x.captured_at, 'codes', to_jsonb(x.codes),
                                               'key', security.course_link_norm_v1(x.url), 'code_in_address', x.addr_code)
                            order by array_position(array['cricos_code', 'own_code_address', 'own_code_printed'], x.proof), x.captured_at desc nulls last) filter (where x.proof is not null), '[]'::jsonb),
         coalesce(jsonb_agg(jsonb_build_object('url', x.url, 'evidence_id', x.evidence_id, 'codes', to_jsonb(x.codes))) filter (where x.proof is null and x.conflict), '[]'::jsonb)
    into v_cands, v_conflict from proofs x;

  if jsonb_array_length(v_cands) = 0 and jsonb_array_length(v_conflict) = 0 then
    return jsonb_build_object('course_id', p_course, 'outcome', 'no_proven_page', 'old_url', g.url); end if;
  -- the best proof's pages, one per address (the newest capture of each)
  select coalesce(jsonb_agg(z.c order by z.c->>'captured_at' desc), '[]'::jsonb) into v_top
    from (select distinct on (c->>'key') c from jsonb_array_elements(v_cands) c where c->>'proof' = v_cands->0->>'proof' order by c->>'key', c->>'captured_at' desc) z;
  v_keys := jsonb_array_length(v_top);
  if v_keys = 1 then v_best := v_top -> 0;
  elsif v_keys > 1 then
    -- several different own pages prove the course: only the university's reader rule all.course_page_preference chooses between them
    for v_pat in select jsonb_array_elements_text(coalesce(security.reader_rule_v1(v_pid, 'all', 'course_page_preference', '[]'::jsonb), '[]'::jsonb)) loop
      select count(*), (array_agg(c))[1] into v_n, v_pick from jsonb_array_elements(v_top) c where c->>'url' ~ v_pat;
      if v_n = 1 then v_best := v_pick; v_pref := v_pat; exit; end if;
      exit when v_n > 1;
    end loop;
  end if;
  if v_best is not null and g.status = 'bound' and g.url is not null and security.d74_same_course_page_v1(v_pid, g.url, v_best->>'url') then
    return jsonb_build_object('course_id', p_course, 'outcome', 'current_page_proven', 'url', g.url, 'proof', v_best->>'proof', 'candidates', v_cands); end if;

  if v_best is null then
    -- two or more different proven pages, or only pages that print this course's CRICOS beside another course's: a person decides
    if not p_apply then return jsonb_build_object('course_id', p_course, 'outcome', case when v_keys = 0 then 'conflict' else 'ambiguous' end, 'old_url', g.url,
                                                  'candidates', v_cands, 'conflicts', v_conflict); end if;
    select r.id into v_item from pipeline.layer4_review_items r where r.entity_type = 'course' and r.entity_id = p_course and r.field_code = 'official_course_link' and r.status = 'pending' limit 1;
    if v_item is null then
      insert into pipeline.layer4_review_items(entity_type, entity_id, field_code, evidence_id, before_value, proposed_value, layer2_state, layer3_state, status, escalation_reason, change_control_ref)
      values ('course', p_course, 'official_course_link', nullif(coalesce(v_top -> 0, v_conflict -> 0)->>'evidence_id', '')::uuid,
              jsonb_build_object('url', g.url, 'basis', g.basis, 'identity_basis', g.identity_basis),
              jsonb_build_object('url', coalesce(v_top -> 0, v_conflict -> 0)->>'url', 'basis', case when v_keys = 0 then 'course_refind_conflict' else 'course_refind_ambiguous' end,
                                 'candidates', v_cands, 'conflicts', v_conflict),
              jsonb_build_object('source', 'course_page_refind', 'state', case when v_keys = 0 then 'conflict' else 'ambiguous' end, 'reason', p_reason), '{}'::jsonb, 'pending',
              case when v_keys = 0 then 'the course''s own stored page prints its CRICOS code beside another course''s; a person decides which page is the course''s own'
                   else 'two or more different stored pages prove this course; a person decides which is the course''s own page' end,
              'v7.2 PR-A A2')
      returning id into v_item;
    end if;
    insert into pipeline.course_page_refinds (course_id, provider_id, outcome, old_url, old_basis, old_identity_basis, old_evidence_id, layer4_item, candidates, reason, actor)
    values (p_course, v_pid, case when v_keys = 0 then 'conflict' else 'ambiguous' end, g.url, g.basis, g.identity_basis, g.evidence_id, v_item, v_cands || v_conflict, p_reason, p_actor)
    returning id into v_log;
    return jsonb_build_object('course_id', p_course, 'outcome', case when v_keys = 0 then 'conflict' else 'ambiguous' end, 'layer4_item', v_item, 'log_id', v_log, 'candidates', v_cands, 'conflicts', v_conflict);
  end if;

  if not p_apply then
    return jsonb_build_object('course_id', p_course, 'outcome', 'would_rebind', 'proof', v_best->>'proof', 'url', v_best->>'url', 'evidence_id', v_best->>'evidence_id', 'old_url', g.url, 'preference', v_pref,
                              'old_identity_basis', g.identity_basis, 'candidates', v_cands);
  end if;

  v_ident := case v_best->>'proof' when 'cricos_code' then 'cricos_code' else 'adapter_code' end;
  select coalesce(array_agg(l.id), '{}') into v_old_links from catalogue.course_links l where l.course_id = p_course and l.link_type = 'official_course' and l.status = 'active';
  begin
    -- 1. the binding (the existing rebind, then the proven identity of the stored copy); the binding guards may refuse it
    v_rebind := security.course_page_rebind_v1(p_course, v_best->>'url', 'course_refind', p_reason);
    if v_rebind in ('locked', 'blocked', 'unknown course') then raise exception 'REFIND_REFUSED:%', v_rebind; end if;
    update pipeline.coverage_course_pages set identity_basis = v_ident, evidence_id = (v_best->>'evidence_id')::uuid, read_status = 'read', read_at = now()
     where course_id = p_course;
    select p.status, p.read_status, p.url into v_state from pipeline.coverage_course_pages p where p.course_id = p_course;
    if v_state.status is distinct from 'bound' or v_state.url is distinct from v_best->>'url' then raise exception 'REFIND_REFUSED:binding %', coalesce(v_state.read_status, v_state.status, 'refused'); end if;
    -- 2. the official link: the proven address becomes the course's only active official link
    update catalogue.course_links set status = 'inactive', updated_at = now() where id = any (v_old_links) and url is distinct from v_best->>'url';
    select s.id into v_src from pipeline.sources s where s.provider_id = v_pid and s.source_type = 'provider_course_page_sweep' and s.status = 'active' order by s.created_at limit 1;
    select l.id into v_link from catalogue.course_links l where l.course_id = p_course and l.link_type = 'official_course' and l.url = v_best->>'url';
    if v_link is null then
      insert into catalogue.course_links (course_id, link_type, url, audience, label, is_primary, status, source_id, evidence_id, confidence, last_verified_at, created_at, updated_at)
      values (p_course, 'official_course', v_best->>'url', 'international', 'Official provider course page', false, 'active', v_src, (v_best->>'evidence_id')::uuid, 1, now(), now(), now())
      returning id into v_link;
    else
      update catalogue.course_links set status = 'active', evidence_id = (v_best->>'evidence_id')::uuid, last_verified_at = now(), updated_at = now() where id = v_link;
    end if;
    if not exists (select 1 from catalogue.course_links l where l.id = v_link and l.status = 'active') then raise exception 'REFIND_REFUSED:link held'; end if;
  exception when others then
    if sqlerrm like 'REFIND_REFUSED:%' then
      insert into pipeline.course_page_refinds (course_id, provider_id, outcome, proof, old_url, old_basis, old_identity_basis, old_evidence_id, new_url, evidence_id, candidates, reason, actor)
      values (p_course, v_pid, 'refused', v_best->>'proof', g.url, g.basis, g.identity_basis, g.evidence_id, v_best->>'url', (v_best->>'evidence_id')::uuid, v_cands, p_reason || ' | ' || left(sqlerrm, 200), p_actor)
      returning id into v_log;
      return jsonb_build_object('course_id', p_course, 'outcome', 'refused', 'why', substr(sqlerrm, 16), 'url', v_best->>'url', 'log_id', v_log);
    end if;
    raise;
  end;
  insert into pipeline.course_page_refinds (course_id, provider_id, outcome, proof, old_url, old_basis, old_identity_basis, old_evidence_id, old_link_ids, new_url, evidence_id, new_link_id, candidates, reason, actor)
  values (p_course, v_pid, 'rebound', v_best->>'proof', g.url, g.basis, g.identity_basis, g.evidence_id, v_old_links, v_best->>'url', (v_best->>'evidence_id')::uuid, v_link, v_cands, p_reason, p_actor)
  returning id into v_log;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('course_links', 'course_page_refind', v_link::text,
          jsonb_build_object('contract', 'pilot_write_v1', 'by', coalesce(p_actor, 'course-page-refind'), 'table', 'catalogue.course_links', 'field', 'official_course_url',
                             'write', 'rebind', 'row_id', v_link, 'course_id', p_course, 'provider_id', v_pid, 'source_id', v_src,
                             'after', jsonb_build_object('url', v_best->>'url', 'status', 'active', 'identity_basis', v_ident),
                             'before', jsonb_build_object('url', g.url, 'basis', g.basis, 'identity_basis', g.identity_basis, 'links', to_jsonb(v_old_links)),
                             'basis', v_best->>'proof', 'preference', v_pref, 'evidence', jsonb_build_object('id', v_best->>'evidence_id', 'url', v_best->>'url', 'captured_at', v_best->>'captured_at'),
                             'decision', 'v7.2 PR-A A2 (course-scoped page re-find)', 'reason', p_reason, 'reversible', true,
                             'reverse', jsonb_build_object('function', 'security.course_page_refind_reverse_v1', 'log_id', v_log)), null)
  returning id into v_ev;
  return jsonb_build_object('course_id', p_course, 'outcome', 'rebound', 'proof', v_best->>'proof', 'url', v_best->>'url', 'evidence_id', v_best->>'evidence_id',
                            'old_url', g.url, 'link_id', v_link, 'log_id', v_log, 'receipt', v_ev, 'rebind', v_rebind);
end $function$;
comment on function security.course_page_refind_v1(uuid, text, boolean, text) is
  'v7.2 PR-A A2: course-scoped page re-find. Binds ONE course to its own stored page proven by its CRICOS code, or its own course code in the address or printed on the page (GOLD2), replacing a binding that is not proven; ambiguous or conflicting pages go to Layer 4; logged in pipeline.course_page_refinds and reversible. p_apply false reports only.';
revoke all on function security.course_page_refind_v1(uuid, text, boolean, text) from public, anon, authenticated;
grant execute on function security.course_page_refind_v1(uuid, text, boolean, text) to service_role;

create or replace function security.course_page_refind_reverse_v1(p_log bigint, p_reason text, p_actor text default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare r pipeline.course_page_refinds%rowtype; v_rebind text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required'; end if;
  select * into r from pipeline.course_page_refinds where id = p_log for update;
  if r.id is null then return jsonb_build_object('log_id', p_log, 'outcome', 'not_found'); end if;
  if r.reversed_at is not null then return jsonb_build_object('log_id', p_log, 'outcome', 'already_reversed', 'reversed_at', r.reversed_at); end if;
  if r.outcome <> 'rebound' then return jsonb_build_object('log_id', p_log, 'outcome', 'nothing_to_reverse', 'was', r.outcome); end if;
  -- a reversal is a person's decision (the caller names it): the link guards that hold background writers are set aside for this transaction only
  perform set_config('cf.manual_edit', 'on', true);
  update catalogue.course_links set status = 'inactive', updated_at = now() where id = r.new_link_id;
  update catalogue.course_links set status = 'active', updated_at = now() where id = any (r.old_link_ids);
  if r.old_url is not null then
    v_rebind := security.course_page_rebind_v1(r.course_id, r.old_url, coalesce(r.old_basis, 'course_refind_reversed'), 'reversal of course page re-find ' || p_log || ': ' || p_reason);
    update pipeline.coverage_course_pages set identity_basis = r.old_identity_basis, evidence_id = r.old_evidence_id where course_id = r.course_id;
  end if;
  update pipeline.course_page_refinds set reversed_at = now(), reverse_reason = p_reason where id = p_log;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('course_links', 'course_page_refind_reversed', coalesce(r.new_link_id::text, r.course_id::text),
          jsonb_build_object('log_id', p_log, 'course_id', r.course_id, 'restored_url', r.old_url, 'restored_links', to_jsonb(r.old_link_ids), 'link_made_inactive', r.new_link_id,
                             'by', coalesce(p_actor, 'course-page-refind'), 'reason', p_reason), null);
  perform set_config('cf.manual_edit', '', true);
  return jsonb_build_object('log_id', p_log, 'outcome', 'reversed', 'course_id', r.course_id, 'restored_url', r.old_url, 'rebind', v_rebind);
end $function$;
comment on function security.course_page_refind_reverse_v1(bigint, text, text) is
  'v7.2 PR-A A2: reverses one course page re-find (pipeline.course_page_refinds): the new link inactive, the old links and binding restored, logged.';
revoke all on function security.course_page_refind_reverse_v1(bigint, text, text) from public, anon, authenticated;
grant execute on function security.course_page_refind_reverse_v1(bigint, text, text) to service_role;

create or replace function security.course_page_refind_report_v1(p_provider uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare v_n int := security.pipeline_num_v1('batch.course_page_refind_report', 200)::int; c record; v jsonb; v_out jsonb := '[]'::jsonb; v_counts jsonb := '{}'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  for c in select co.id from catalogue.courses co left join pipeline.coverage_course_pages p on p.course_id = co.id
            where co.provider_id = p_provider and co.lifecycle_status = 'active'
              and not (coalesce(p.status, '') = 'bound' and (coalesce(p.identity_basis, '') in ('cricos_code', 'adapter_code', 'nzqa_code', 'manual') or coalesce(p.basis, '') = 'manual'))
            order by co.id limit v_n loop
    v := security.course_page_refind_v1(c.id, 'report', false, null);
    v_counts := jsonb_set(v_counts, array[v->>'outcome'], to_jsonb(coalesce((v_counts->>(v->>'outcome'))::int, 0) + 1));
    if v->>'outcome' in ('would_rebind', 'ambiguous', 'conflict') then v_out := v_out || jsonb_build_array(v - 'candidates'); end if;
  end loop;
  return jsonb_build_object('provider_id', p_provider, 'outcomes', v_counts, 'courses', v_out);
end $function$;
comment on function security.course_page_refind_report_v1(uuid) is
  'v7.2 PR-A A2: what the course-scoped page re-find would do for each course of one university whose page binding is not proven; changes nothing.';
revoke all on function security.course_page_refind_report_v1(uuid) from public, anon, authenticated;
grant execute on function security.course_page_refind_report_v1(uuid) to service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('table', 'pipeline.course_page_refinds', 'L4 admit', 'Links', 'Course-scoped page re-finds: old and new binding, proof, links, reversal', 'active', '{}'::text[], 'v7.2 PR-A A2', 'Platform Admin 9 Dec 2026 17:45'),
  ('function', 'security.course_page_refind_v1', 'L4 admit', 'Links', 'Course-scoped page re-find by CRICOS or own course code (GOLD2)', 'active', '{}'::text[], 'v7.2 PR-A A2', 'Platform Admin 9 Dec 2026 17:45'),
  ('function', 'security.course_page_refind_reverse_v1', 'L4 admit', 'Links', 'Reverses a course page re-find', 'active', '{}'::text[], 'v7.2 PR-A A2', 'Platform Admin 9 Dec 2026 17:45'),
  ('function', 'security.course_page_refind_report_v1', 'L4 admit', 'Links', 'Re-find report for one university (no change)', 'active', '{}'::text[], 'v7.2 PR-A A2', 'Platform Admin 9 Dec 2026 17:45'),
  ('function', 'security.course_code_from_url_v1', 'L4 admit', 'Links', 'The university''s own course code an address carries', 'active', '{}'::text[], 'v7.2 PR-A A2', 'Platform Admin 9 Dec 2026 17:45'),
  ('setting', 'batch.course_page_refind_report', 'L4 admit', 'Links', 'Courses a re-find report looks at', 'active', '{}'::text[], 'v7.2 PR-A A2', 'Platform Admin 9 Dec 2026 17:45'),
  ('setting', 'reader_rules.all.course_page_preference', 'L4 admit', 'Links', 'Reader rule: which own page is the course page of record when several prove a course', 'active', '{}'::text[], 'v7.2 PR-A A2', 'Platform Admin 9 Dec 2026 17:45')
on conflict do nothing;
