-- CF-247 s1831 (S2-Dev-B, 8 Dec 2026; COORD-20261208-441 item 3 / COORD-20261208-435 item 3, GOLD2; COORD-20261208-456): no job owned official
--   course-link admission; S2-Links wrote links by hand. security.official_link_admit_v1(p_limit) admits, for an active course with no active
--   official link, a stored page of the university's own site captured for that course, on the first proof of reader rule all.official_link_bases (new, global
--   ["cricos_code","adapter_code","exact_title"]):
--     cricos_code  the page's printed CRICOS codes (page_text_v1) name exactly one active course of the university, this one;
--     adapter_code the page address carries the university's own course code (identity.course_code_pattern / all.course_code_patterns) and exactly
--                  one active course holds it as its provider_course_code identifier;
--     exact_title  the page title or a top heading equals the course title (letters and digits) and no other active course of the university has
--                  that title, and the page prints no other course's CRICOS.
--   Never: a domestic view (security.d74_domestic_course_url_v2), another host, an address the course already had as a link in any state (a retired
--   link is never reopened). A page whose title only CONTAINS the course title goes to Layer 4 (official_course_link), never admitted.
--   Each admitted link is written with its evidence and a pilot_write_v1 receipt (table catalogue.course_links), so the D74 downstream trigger
--   queues the course's descriptions, AER, intakes and scholarships work (Standing Charter item 3). Rollup target official-link-admit (hourly,
--   catalogued), batch.official_link_admit courses a run (new setting), live on deploy.
-- Replaces: nothing (S2-Links' hand writes; the governed writer security.coverage_apply_course_v1 is unchanged).
-- Retires: nothing.
-- G1: one rollup target, catalogued. G2: one setting, one reader rule. G3: no consumer object. Nothing dropped or deleted.

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
('pipeline','batch.official_link_admit','Official link admission: courses a run',
  'How many courses with no official link the official link admission job writes a link for (or sends to Layer 4) in one run.',
  'number','100',1,1000,'courses',3696,'Links','security.official_link_admit_v1 (rollup target official-link-admit)','s1831 COORD-20261208-441')
on conflict do nothing;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('all', 'official_link_bases', 'Official link proofs',
   'The proofs, in order, by which a stored page of the university''s own site becomes a course''s official link: cricos_code (the page prints this course''s CRICOS and no other), adapter_code (the address carries the university''s own course code), exact_title (the page title equals the course title, unique). A partial title goes to Layer 4.',
   'enum_list', '["cricos_code","adapter_code","exact_title"]'::jsonb, 0, 'proofs', 'security.official_link_admit_v1', true, 81, 'CF-247 s1831')
on conflict do nothing;
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason, created_by)
select 'global', null, 'all', 'official_link_bases', '["cricos_code","adapter_code","exact_title"]'::jsonb, 's1831 seed: COORD-20261208-441 item 3 (GOLD2 bases)', null
 where not exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'all' and r.rule_key = 'official_link_bases' and r.state = 'active');

create or replace function security.official_link_admit_v1(p_limit integer default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_limit integer := greatest(1, coalesce(p_limit, security.pipeline_num_v1('batch.official_link_admit', 100)::integer));
  c record; v_link uuid; v_src uuid; v_ev bigint;
  v_out jsonb := '[]'::jsonb; v_n integer := 0; v_l4 integer := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247.official_link_admit')) then return jsonb_build_object('skipped', 'another run is in progress'); end if;
  for c in
    with nolink as materialized (
      select co.id course_id, co.provider_id, lower(regexp_replace(coalesce(co.canonical_title, ''), '[^[:alnum:]]', '', 'g')) t,
             (select upper(btrim(cr.registration_code)) from catalogue.course_registrations cr where cr.course_id = co.id and lower(cr.scheme) = 'cricos' limit 1) cricos
        from catalogue.courses co
       where co.lifecycle_status = 'active'
         and not exists (select 1 from catalogue.course_links l where l.course_id = co.id and l.link_type = 'official_course' and l.status = 'active')),
    pages as materialized (
      -- stored pages captured for the course itself (evidence entity = the course), with a page_text_v1 reading of the same stored copy
      select n.course_id pc, r.evidence_id, e.source_url, e.content_hash, e.captured_at, e.storage_path,
             lower(regexp_replace(regexp_replace(regexp_replace(btrim(e.source_url), '^https?://(www\.)?', '', 'i'), '[?#].*$', ''), '/+$', '')) k,
             array(select distinct upper(x->>'code') from jsonb_array_elements(case when jsonb_typeof(r.output->'codes') = 'array' then r.output->'codes' else '[]'::jsonb end) x
                    where coalesce(x->>'kind', 'cricos') = 'cricos') codes,
             array(select lower(regexp_replace(coalesce(h, ''), '[^[:alnum:]]', '', 'g'))
                     from (select r.output->>'title' h union all
                           select x->>'text' from jsonb_array_elements(case when jsonb_typeof(r.output->'headings') = 'array' then r.output->'headings' else '[]'::jsonb end) x
                            where coalesce((x->>'level')::int, 1) = 1) hh where coalesce(h, '') <> '') titles
        from nolink n
        join pipeline.evidence_artifacts e on e.entity_id = n.course_id and e.storage_path is not null
        join pipeline.reader_job_results r on r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from e.content_hash),
    cand as (
      select n.course_id, n.provider_id, p.*, b.basis,
             row_number() over (partition by n.course_id order by array_position(array['cricos_code','adapter_code','exact_title','partial_title'], b.basis), p.captured_at desc nulls last) rn
        from nolink n
        join pages p on p.pc = n.course_id and security.provider_page_host_v1(n.provider_id, p.source_url) = 'own'
        cross join lateral (
          select case
            when 'cricos_code' = any (security.official_link_bases_v1(n.provider_id)) and n.cricos is not null and n.cricos = any (p.codes)
                 and (select count(distinct cr.course_id) from catalogue.course_registrations cr join catalogue.courses c2 on c2.id = cr.course_id
                       where c2.provider_id = n.provider_id and c2.lifecycle_status = 'active' and lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = any (p.codes)) = 1
              then 'cricos_code'
            when 'adapter_code' = any (security.official_link_bases_v1(n.provider_id)) and security.mapping_course_code_pattern_v1(n.provider_id) is not null
                 and (select array_agg(ci.course_id) from catalogue.course_identifiers ci join catalogue.courses c2 on c2.id = ci.course_id and c2.lifecycle_status = 'active'
                       where ci.provider_id = n.provider_id and ci.scheme = 'provider_course_code'
                         and ci.identifier = upper(substring(p.source_url from security.mapping_course_code_pattern_v1(n.provider_id)))) = array[n.course_id]
              then 'adapter_code'
            when length(n.t) >= 8 and not exists (select 1 from catalogue.course_registrations cr join catalogue.courses c2 on c2.id = cr.course_id
                       where c2.provider_id = n.provider_id and c2.id <> n.course_id and lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = any (p.codes))
                 and not exists (select 1 from catalogue.courses c3 where c3.provider_id = n.provider_id and c3.id <> n.course_id and c3.lifecycle_status = 'active'
                                   and lower(regexp_replace(coalesce(c3.canonical_title, ''), '[^[:alnum:]]', '', 'g')) = n.t)
              then case when 'exact_title' = any (security.official_link_bases_v1(n.provider_id)) and n.t = any (p.titles) then 'exact_title'
                        when length(n.t) >= 12 and exists (select 1 from unnest(p.titles) tt where tt <> n.t and position(n.t in tt) > 0) then 'partial_title' end
            end basis) b
       where b.basis is not null
         and not security.d74_domestic_course_url_v2(n.provider_id, p.source_url)
         and not exists (select 1 from catalogue.course_links l where l.course_id = n.course_id
                           and lower(regexp_replace(regexp_replace(regexp_replace(btrim(l.url), '^https?://(www\.)?', '', 'i'), '[?#].*$', ''), '/+$', '')) = p.k))
    select * from cand where rn = 1 order by (basis = 'partial_title'), course_id limit v_limit
  loop
    if c.basis = 'partial_title' then
      if not exists (select 1 from pipeline.layer4_review_items l where l.entity_type = 'course' and l.entity_id = c.course_id and l.field_code = 'official_course_link' and l.status = 'pending') then
        insert into pipeline.layer4_review_items(entity_type, entity_id, field_code, evidence_id, before_value, proposed_value, layer2_state, layer3_state, status, escalation_reason, change_control_ref)
        values ('course', c.course_id, 'official_course_link', c.evidence_id, null, jsonb_build_object('url', c.source_url, 'basis', 'partial_title'),
                jsonb_build_object('source', 'official_link_admit', 'state', 'partial_title'), '{}'::jsonb, 'pending',
                'the page title contains the course title but is not equal to it; a person decides whether this is the course''s official page',
                'CF-247 s1831 (COORD-20261208-441 item 3: partial titles go to Layer 4)');
        v_l4 := v_l4 + 1;
      end if;
      continue;
    end if;
    select s.id into v_src from pipeline.sources s where s.provider_id = c.provider_id and s.source_type = 'provider_course_page_sweep' and s.status = 'active' order by s.created_at limit 1;
    begin
      insert into catalogue.course_links (course_id, link_type, url, audience, label, is_primary, status, source_id, evidence_id, confidence, last_verified_at, created_at, updated_at)
      values (c.course_id, 'official_course', btrim(c.source_url), 'international', 'Official provider course page', false, 'active', v_src, c.evidence_id, 1, now(), now(), now())
      returning id into v_link;
    exception when others then
      v_out := v_out || jsonb_build_array(jsonb_build_object('course_id', c.course_id, 'url', c.source_url, 'refused', left(sqlerrm, 200))); continue;
    end;
    insert into pipeline.admin_control_events(area, action, target, detail, actor)
    values ('course_links', 'official_course_link_insert', v_link::text,
            jsonb_build_object('contract', 'pilot_write_v1', 'by', 'S2-Dev-B official-link-admit', 'table', 'catalogue.course_links', 'field', 'official_course_url',
                               'write', 'insert', 'row_id', v_link, 'course_id', c.course_id, 'provider_id', c.provider_id, 'source_id', v_src,
                               'after', jsonb_build_object('id', v_link, 'url', btrim(c.source_url), 'status', 'active', 'link_type', 'official_course', 'audience', 'international'),
                               'before', null, 'basis', c.basis,
                               'evidence', jsonb_build_object('id', c.evidence_id, 'url', c.source_url, 'sha256', c.content_hash, 'captured_at', c.captured_at, 'storage_path', c.storage_path),
                               'decision', 'COORD-20261208-441 item 3 (GOLD2 bases)', 'reversible', true,
                               'reverse', jsonb_build_object('link_id', v_link, 'status', 'inactive')), null)
    returning id into v_ev;
    v_n := v_n + 1;
    v_out := v_out || jsonb_build_array(jsonb_build_object('course_id', c.course_id, 'url', c.source_url, 'basis', c.basis, 'link_id', v_link, 'receipt', v_ev));
  end loop;
  return jsonb_build_object('admitted', v_n, 'layer4', v_l4, 'links', v_out);
end $function$;
comment on function security.official_link_admit_v1(integer) is
  'CF-247 s1831 (COORD-20261208-441 item 3): admits a course''s official link from a stored page of the university''s own site by printed CRICOS, its own course code or an exact unique title; partial titles go to Layer 4; each link has a pilot_write_v1 receipt.';
revoke all on function security.official_link_admit_v1(integer) from public, anon, authenticated;
grant execute on function security.official_link_admit_v1(integer) to service_role;

create or replace function security.official_link_bases_v1(p_provider uuid)
returns text[]
language sql
stable
security definer
set search_path to ''
as $function$
  select coalesce(array(select jsonb_array_elements_text(security.reader_rule_v1(p_provider, 'all', 'official_link_bases', '[]'::jsonb))), '{}')
$function$;
comment on function security.official_link_bases_v1(uuid) is 'CF-247 s1831: the official link proofs of reader rule all.official_link_bases for a university.';
revoke all on function security.official_link_bases_v1(uuid) from public, anon, authenticated;
grant execute on function security.official_link_bases_v1(uuid) to service_role;

insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values('official-link-admit',null,'select security.official_link_admit_v1()',md5('select security.official_link_admit_v1()'),
 '37 * * * *','A',32,true,'live',60000,interval '3 hours','s1831 (COORD-441 item 3): official course links from stored own-site pages by printed CRICOS, own course code or exact title.')
on conflict do nothing;
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('official-link-admit','Platform upkeep',27,'Official course links from stored pages',
 'Writes a course''s official link from a stored page of the university''s own site that prints its CRICOS, carries its own code or has its exact title; partial titles go to Layer 4.',6,true,null)
on conflict do nothing;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.official_link_admit_v1', 'L4 admit', 'Admission', 'Admits official course links by printed CRICOS, own course code or exact title', 'active', '{}'::text[], 's1831', 'COORD-20261208-441'),
  ('function', 'security.official_link_bases_v1', 'L4 admit', 'Admission', 'Official link proofs for a university (reader rule)', 'active', '{}'::text[], 's1831', 'COORD-20261208-441'),
  ('job', 'official-link-admit', 'L4 admit', 'Admission', 'Rollup target: official link admission, hourly', 'active', '{}'::text[], 's1831', 'COORD-20261208-441'),
  ('setting', 'batch.official_link_admit', 'L4 admit', 'Admission', 'Courses an official link admission run', 'active', '{}'::text[], 's1831', 'COORD-20261208-441')
on conflict do nothing;
