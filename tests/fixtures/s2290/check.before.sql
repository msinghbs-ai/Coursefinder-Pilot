
  with s as (
    select coalesce(security.toolset_setting('pipeline', 'binding.level_patterns'), '[]'::jsonb) lv,
           coalesce(security.toolset_setting('pipeline', 'binding.variant_markers'), '[]'::jsonb) vm,
           coalesce(security.toolset_setting('pipeline', 'binding.name_stop_words'), '[]'::jsonb) sw,
           coalesce(security.toolset_setting('pipeline', 'binding.shared_page_patterns'), '[]'::jsonb) sp,
           coalesce(security.toolset_setting('pipeline', 'binding.domestic_page_patterns'), '[]'::jsonb) dp,
           coalesce(security.toolset_setting('pipeline', 'binding.international_page_patterns'), '[]'::jsonb) ip,
           coalesce(security.toolset_setting('pipeline', 'binding.identity_exceptions'), '[]'::jsonb) ex,
           coalesce(security.toolset_setting('pipeline', 'binding.award_page_evidence'), '[]'::jsonb) ae,
           coalesce(security.toolset_setting('pipeline', 'binding.provider_host_aliases'), '[]'::jsonb) ha,
           security.pipeline_num_v1('binding.name_min_tokens', 2) min_tok,
           security.pipeline_num_v1('binding.name_stem_chars', 5)::int stem,
           security.pipeline_num_v1('binding.shared_page_min_other_courses', 2) min_other,
           security.pipeline_num_v1('binding.handbook_max_age_years', 2) max_age,
           security.pipeline_num_v1('binding.sibling_tail_abbrev_max_chars', 4)::int abbrev_max),
  c as (
    select co.id, co.provider_id, pr.stable_key pkey, co.canonical_title ctitle, security.course_title_key(co.canonical_title) tk,
           lower(co.canonical_title) || ' ' || coalesce(replace(sl.code, '_', ' '), '') ltext, co.course_url,
           co.open_to_international, co.open_to_domestic,
           regexp_replace(lower(coalesce(substring(pr.website from '^https?://([^/?#:]+)'), '')), '^www\.', '') phost
      from catalogue.courses co join catalogue.providers pr on pr.id = co.provider_id left join ref.study_levels sl on sl.id = co.study_level_id
     where co.id = p_course),
  u as (
    select lower(coalesce(p_url, '')) url,
           lower(coalesce(substring(p_url from '^https?://[^/?#]+(/[^?#]*)'), '/')) path,
           regexp_replace(lower(coalesce(substring(p_url from '^https?://([^/?#:]+)'), '')), '^www\.', '') host,
           lower(coalesce(substring(p_url from '#(.*)$'), '')) frag,
           lower(coalesce(nullif(btrim(p_title), ''),
             (select coalesce(nullif(g.candidates->>'page_title', ''), g.candidates->>'h1') from pipeline.coverage_course_pages g join c on g.provider_id = c.provider_id
               where (g.url = p_url or g.candidates->>'final_url' = p_url
                      -- 12 Nov 2026 (F-INT, E16): the same page with or without its trailing slash, or the same path on another of the provider's own hosts
                      or g.url = any ((select security.course_page_url_variants_v1(co.provider_id, p_url) from catalogue.courses co where co.id = p_course)::text[]))
                      and g.read_status = 'read'
                 and coalesce(nullif(g.candidates->>'page_title', ''), g.candidates->>'h1') is not null limit 1), '')) title),
  x as (
    select u.*,
           coalesce((select string_agg(seg, ' ' order by o) from (select seg, o from unnest(array_remove(string_to_array(u.path, '/'), '')) with ordinality q(seg, o) order by o desc limit 2) z), '') tail,
           coalesce((select seg from unnest(array_remove(string_to_array(u.path, '/'), '')) with ordinality q(seg, o) order by o desc limit 1), '') lastseg
      from u),
  t as (
    select x.*, c.*,
           btrim(regexp_replace(x.tail || ' ' || x.title, '[^a-z0-9]+', ' ', 'g')) tail_text,
           -- the award variant is judged on the page's own segment and title only, not on a section of the site (higher-degrees-by-research)
           btrim(regexp_replace(x.lastseg || ' ' || x.title, '[^a-z0-9]+', ' ', 'g')) var_text,
           regexp_split_to_array(x.path || ' ' || x.frag || ' ' || x.title, '[^a-z0-9]+') tokens,
           regexp_replace(x.lastseg, '[^a-z0-9]+', '-', 'g') slug
      from x, c),
  k as (
    select coalesce(array_agg(distinct lower(v)) filter (where v ~ '[A-Za-z]' and v ~ '[0-9]'), '{}') own,
           -- CF-247 s2153 (release 130): the course's own active CRICOS registrations, any form, for the printed-own check only
           array(select distinct lower(btrim(cr.registration_code)) from catalogue.course_registrations cr
                  where cr.course_id = p_course and lower(cr.scheme) = 'cricos' and cr.status = 'active' and btrim(coalesce(cr.registration_code, '')) <> '') cricos
      from (select co.course_code v from catalogue.courses co where co.id = p_course
            union all select i.identifier from catalogue.course_identifiers i where i.course_id = p_course
            union all select o.vet_national_code from catalogue.course_regulatory_observations o where o.course_id = p_course and o.vet_national_code is not null) z),
  lv as (
    select array(select distinct split_part(e, '=', 1) from s, t, jsonb_array_elements_text(s.lv) e where t.ltext ~* substr(e, strpos(e, '=') + 1) order by 1) course_lv,
           array(select distinct split_part(e, '=', 1) from s, t, jsonb_array_elements_text(s.lv) e where (t.path || ' ' || t.title) ~* substr(e, strpos(e, '=') + 1) order by 1) page_lv),
  vm as (
    select array(select e from s, t, jsonb_array_elements_text(s.vm) e where t.var_text ~* e and not t.ltext ~* e) page_only,
           (select substring(t.var_text from '([0-9]{2,3}) ?(credit|point|pt)') from t) page_credit,
           (select substring(t.ltext from '([0-9]{2,3}) ?(credit|point|pt)') from t) course_credit),
  nm as (
    -- fixed: words of one or two letters carry no programme name
    select array(select distinct w from s, t, regexp_split_to_table(t.tail_text, '[^a-z]+') w where length(w) >= 3 and not s.sw ? w) page_tok,
           array(select distinct w from s, t, regexp_split_to_table(lower(t.ctitle), '[^a-z]+') w where length(w) >= 3 and not s.sw ? w) course_tok),
  yr as (
    select (select max(m[1]::int) from t, regexp_matches(t.path, '/((?:19|20)[0-9]{2})(?=/|$)', 'g') m) page_year,
           (select max(m[1]::int) from (select l.url from catalogue.course_links l where l.course_id = p_course and l.link_type = 'official_course' and l.status = 'active'
                                         union all select c.course_url from c
                                         union all select g.url from pipeline.coverage_course_pages g where g.course_id = p_course and g.status in ('bound', 'ambiguous')) z(url),
                   regexp_matches(lower(regexp_replace(coalesce(z.url, ''), '^https?://[^/?#]+', '')), '/((?:19|20)[0-9]{2})(?=/|$)', 'g') m) cur_year),
  sh as (
    select count(*) n_other, count(*) filter (where security.course_title_key(o.canonical_title) <> c.tk) n_diff
      from c join pipeline.coverage_course_pages g on g.provider_id = c.provider_id and g.course_id <> c.id and g.status in ('bound', 'ambiguous')
                                    and split_part(g.url, '#', 1) = split_part(p_url, '#', 1)  -- a section of a page is still that page
      join catalogue.courses o on o.id = g.course_id and o.lifecycle_status = 'active'),
  sib as (
    select (select o.canonical_title from t, catalogue.courses o
             where o.provider_id = t.provider_id and o.id <> t.id and o.lifecycle_status = 'active' and security.course_title_key(o.canonical_title) <> t.tk
               and replace(security.course_title_key(o.canonical_title), ' ', '-') = any (array(select left(t.slug, n) from generate_series(0, length(t.slug)) n))
               and t.slug like replace(security.course_title_key(o.canonical_title), ' ', '-') || '%'
               and length(security.course_title_key(o.canonical_title)) > case when t.slug like replace(t.tk, ' ', '-') || '%' then length(t.tk) else 0 end
               -- 16 Nov 2026 (finder false positives): not a sibling when the rest of the address names this course (a word of this course's
               -- title the sibling lacks, and no other word longer than binding.sibling_tail_abbrev_max_chars): double degrees, Dean's Scholar
               and not (exists (select 1 from regexp_split_to_table(substr(t.slug, length(replace(security.course_title_key(o.canonical_title), ' ', '-')) + 1), '[^a-z0-9]+') w
                                 where w <> '' and w = any (regexp_split_to_array(security.course_title_key(replace(t.ctitle, '''', '')), ' '))
                                   and not w = any (regexp_split_to_array(security.course_title_key(replace(o.canonical_title, '''', '')), ' ')))
                        and not exists (select 1 from regexp_split_to_table(substr(t.slug, length(replace(security.course_title_key(o.canonical_title), ' ', '-')) + 1), '[^a-z0-9]+') w
                                 where length(w) > (select s.abbrev_max from s)
                                   and not w = any (regexp_split_to_array(security.course_title_key(replace(t.ctitle, '''', '')), ' '))))
             order by length(o.canonical_title) desc limit 1) other_title),
  cp as (
    select (select k2.name from t, catalogue.campuses k2
             where k2.provider_id = t.provider_id and k2.status = 'active' and btrim(coalesce(k2.name, '')) <> ''
               and exists (select 1 from catalogue.course_campuses cc where cc.course_id = t.id)
               and not exists (select 1 from catalogue.course_campuses cc where cc.course_id = t.id and cc.campus_id = k2.id)
               and position(' ' || security.course_title_key(k2.name) || ' ' in ' ' || t.tail_text || ' ') > 0
               and position(security.course_title_key(k2.name) in t.tk) = 0
               -- 16 Nov 2026 (finder false positives): a campus named like the provider is the provider's own name in page titles, not another campus
               and not exists (select 1 from catalogue.providers p2, unnest(array[p2.canonical_name, p2.display_name, p2.short_name]) pn(nm)
                                where p2.id = t.provider_id and btrim(coalesce(pn.nm, '')) <> ''
                                  and position(' ' || security.course_title_key(k2.name) || ' ' in ' ' || security.course_title_key(pn.nm) || ' ') > 0)
               and not exists (select 1 from catalogue.course_campuses cc join catalogue.campuses k3 on k3.id = cc.campus_id
                                where cc.course_id = t.id and position(' ' || security.course_title_key(k3.name) || ' ' in ' ' || t.tail_text || ' ') > 0)
             limit 1) other_campus),
  pc as (
    -- s2118 (release 102 §3): what the signed page prints: the newest fields reading of the evidence bound to this course at this address
    select z.output ->> 'cricos' page_code, z.output -> 'cricos_codes' page_codes, z.identity_basis
      from (select 1) one
      left join lateral (
        select rr.output, g.identity_basis
          from pipeline.coverage_course_pages g
          cross join lateral (select r.output from pipeline.reader_job_results r
                               where r.evidence_id = g.evidence_id and r.route = 'fields_v1' and r.status = 'ok'
                                 and jsonb_typeof(r.output -> 'cricos_codes') = 'array'
                               order by r.recorded_at desc limit 1) rr
         where g.course_id = p_course and g.evidence_id is not null
           and (g.url = p_url or g.candidates->>'final_url' = p_url
                or g.url = any ((select security.course_page_url_variants_v1(co.provider_id, p_url) from catalogue.courses co where co.id = p_course)::text[]))
         limit 1) z on true),
  pp as (
    -- CF-247 s2144 (release 120 §3): what the page prints: the newest fields_v1 read of the same bytes (its sha) of any open stored copy at this
    -- address (or one of its variants) owned by the course or its university, as the bound-copy printed code is read; not only a bound copy
    select z.codes printed_codes, z.ev_id printed_evidence, z.label_codes printed_label_codes
      from (select 1) one
      left join lateral (
        select r.output -> 'cricos_codes' codes, e.id ev_id, case when jsonb_typeof(r.output -> 'cricos_label_list') = 'array' then r.output -> 'cricos_label_list' end label_codes
          from pipeline.evidence_artifacts e
          join pipeline.reader_job_results r on r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
         where (e.source_url = p_url
                or e.source_url = any ((select security.course_page_url_variants_v1(co.provider_id, p_url) from catalogue.courses co where co.id = p_course)::text[]))
           and e.storage_path is not null and (e.valid_to is null or e.valid_to > now())
           and exists (select 1 from catalogue.courses co where co.id = p_course
                         and (e.entity_id = co.id or e.entity_id = co.provider_id
                              or (e.entity_id is null and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = co.provider_id)))
         -- CF-247 s2147 (QA HOLD #2482 a): the newest eligible read first; its codes are judged after, so an older read never stands in
         order by r.recorded_at desc limit 1) z on true),
  ev as (
    select
      -- the provider's own hosts: its website, its approved other websites (binding.provider_host_aliases) and its extra course domains
      (t.host <> '' and not exists (select 1 from unnest(array[t.phost]
                                         || array(select regexp_split_to_table(lower(btrim(substr(e, strpos(e, '=') + 1))), '\s+') from s, jsonb_array_elements_text(s.ha) e
                                                   where split_part(e, '=', 1) = t.pkey)
                                         || array(select regexp_replace(lower(d.domain), '^(https?://)?(www\.)?', '') from pipeline.provider_extra_domains d where d.provider_id = t.provider_id)) h(b)
                                     where h.b <> '' and (t.host = h.b or t.host like '%.' || h.b))
       and exists (select 1 from catalogue.providers o, lateral (select regexp_replace(lower(coalesce(substring(o.website from '^https?://([^/?#:]+)'), '')), '^www\.', '') b) ob
                    where o.id <> t.provider_id and o.lifecycle_status = 'active' and ob.b <> '' and (t.host = ob.b or t.host like '%.' || ob.b))) other_provider,
      (t.open_to_international is true and t.open_to_domestic is not true and exists (select 1 from s, jsonb_array_elements_text(s.dp) e where t.url ~* e)) domestic_page,
      (t.open_to_domestic is true and t.open_to_international is false and exists (select 1 from s, jsonb_array_elements_text(s.ip) e where t.url ~* e)) international_page,
      (exists (select 1 from s, jsonb_array_elements_text(s.sp) e where t.path ~* e) or sh.n_other >= s.min_other) shared,
      -- CF-247 s2211 Binding-SharedPageOwnCode (Platform Admin approval by name, 26 Dec 2026; COORD-S1 release 263 §2 as corrected by release 264 §1):
      -- a page shared only by its address (binding.shared_page_patterns; fewer other courses bound to it than binding.shared_page_min_other_courses)
      -- whose newest signed read prints exactly one course code, this course's own, under a heading (h1) equal to its title (security.course_title_key)
      -- is not a shared page. A page printing two codes stays shared (release 240 §3), whoever's they are.
      (sh.n_other < s.min_other
       and jsonb_typeof(pp.printed_label_codes) = 'array'
       and (select count(distinct lower(btrim(x #>> '{}'))) from jsonb_array_elements(pp.printed_label_codes) x
             where jsonb_typeof(x) = 'string' and btrim(x #>> '{}') <> '') = 1
       and not exists (select 1 from jsonb_array_elements(pp.printed_label_codes) x
                        where jsonb_typeof(x) is distinct from 'string' or btrim(x #>> '{}') = ''
                           or not coalesce(lower(btrim(x #>> '{}')) = any (k.own || k.cricos), false))
       -- release 285 §1: the heading is the same signed copy's own: its newest page_text_v1 read of the same bytes, whose level-1 headings are all
       -- equal to the title (at least one), or else the page row recorded for that copy
       and (coalesce((select bool_and(security.course_title_key(hd->>'text') = t.tk) and count(*) > 0
                        from (select ptx.output -> 'headings' hs from pipeline.reader_job_results ptx join pipeline.evidence_artifacts pe on pe.id = ptx.evidence_id
                               where ptx.evidence_id = pp.printed_evidence and ptx.route = 'page_text_v1' and ptx.status = 'ok'
                                 and ptx.evidence_sha256 = pe.content_hash and jsonb_typeof(ptx.output -> 'headings') = 'array'
                               order by ptx.recorded_at desc limit 1) ph, jsonb_array_elements(ph.hs) hd
                       where hd->>'level' = '1' and nullif(btrim(hd->>'text'), '') is not null), false)
            -- CF-247 s2211 release 292 section 2: the page row is read only when the signed copy has no level-1 heading; a signed heading that
            -- names another title keeps the page shared, and a coverage row never outvotes it
            or (not exists (select 1
                              from (select ptx.output -> 'headings' hs from pipeline.reader_job_results ptx join pipeline.evidence_artifacts pe on pe.id = ptx.evidence_id
                                     where ptx.evidence_id = pp.printed_evidence and ptx.route = 'page_text_v1' and ptx.status = 'ok'
                                       and ptx.evidence_sha256 = pe.content_hash and jsonb_typeof(ptx.output -> 'headings') = 'array'
                                     order by ptx.recorded_at desc limit 1) ph, jsonb_array_elements(ph.hs) hd
                             where hd->>'level' = '1' and nullif(btrim(hd->>'text'), '') is not null)
                and exists (select 1 from pipeline.coverage_course_pages g
                        where g.provider_id = t.provider_id and g.read_status = 'read' and g.evidence_id = pp.printed_evidence
                          and nullif(btrim(g.candidates->>'h1'), '') is not null and security.course_title_key(g.candidates->>'h1') = t.tk)))) shared_own_code,
      -- CF-247 s2144: the newest signed read of the page prints this course's own code and no other code
      (jsonb_typeof(pp.printed_codes) = 'array' and jsonb_array_length(pp.printed_codes) > 0
       -- CF-247 s2147 (QA HOLD #2482 b): every element a non-blank JSON string that is one of the course's own codes; [null] never passes
       and not exists (select 1 from jsonb_array_elements(pp.printed_codes) x
                         where jsonb_typeof(x) is distinct from 'string' or btrim(x #>> '{}') = ''
                            or not coalesce(lower(btrim(x #>> '{}')) = any (k.own || k.cricos), false))) printed_own,
      -- CF-247 s2153 (release 130 (b)): a title identity on a page whose newest signed read prints CRICOS codes, none of them this course's own
      -- (only a course that holds an active CRICOS registration: for a course without one, "none is its own" proves nothing)
      (coalesce(p_identity, pc.identity_basis, '') = any (security.pipeline_list_v1('binding.title_identity_bases', '[]'::jsonb))
       and cardinality(k.cricos) > 0 and jsonb_typeof(pp.printed_codes) = 'array'
       and exists (select 1 from jsonb_array_elements(pp.printed_codes) x where jsonb_typeof(x) = 'string' and btrim(x #>> '{}') <> '')
       and not exists (select 1 from jsonb_array_elements(pp.printed_codes) x
                        where jsonb_typeof(x) = 'string' and lower(btrim(x #>> '{}')) = any (k.own || k.cricos))) title_over_other_code,
      (t.tokens && k.own) own_code,
      -- s2118 (release 106 §3; QA HOLDs 21 Dec 14:47 and 16:22): the address is a search or a listing, judged on the address alone and
      -- independently of the query value: a recognised search or result-list path (binding.search_path_patterns, the path's last segment, so
      -- a course page under such a folder is not caught); a search parameter with any value (binding.search_query_params); a parameter that
      -- declares a results-list role (binding.result_role_params, matched against name=value); or a parameter carrying this course's own code
      -- among other words (a free-text search echoing its query). A course-detail parameter whose whole value is the code is not a search
      (exists (select 1 from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'binding.search_path_patterns'), '[]'::jsonb)) z
                where lower(coalesce(substring(p_url from '^https?://[^/?#]+(/[^?#]*)'), '/')) ~ z)
       or exists (select 1 from regexp_split_to_table(lower(coalesce(substring(p_url from '\?([^#]*)'), '')), '&') q(pv)
                   cross join lateral (select btrim(split_part(q.pv, '=', 1)) nm,
                                              btrim(regexp_replace(substr(q.pv, strpos(q.pv, '=') + 1), '(%20|%2b|\+)', ' ', 'g')) val) x
                  where x.nm <> ''
                    and ((x.val <> '' and x.nm in (select lower(btrim(z)) from jsonb_array_elements_text(
                                                     coalesce(security.toolset_setting('pipeline', 'binding.search_query_params'), '[]'::jsonb)) z))
                         or exists (select 1 from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'binding.result_role_params'), '[]'::jsonb)) z
                                     where x.nm || '=' || x.val ~ z)
                         or (not x.val = any (k.own)
                             and exists (select 1 from regexp_split_to_table(x.val, '[^a-z0-9]+') w where w <> '' and w = any (k.own)))))) search_result,
      -- s2118: the page's own printed code is another active course's registry code, and no code the page prints is this course's
      (nullif(btrim(pc.page_code), '') is not null
       and not exists (select 1 from (select co.course_code v from catalogue.courses co where co.id = t.id
                                      union all select i.identifier from catalogue.course_identifiers i where i.course_id = t.id) o
                        where o.v is not null
                          and (upper(btrim(o.v)) = upper(btrim(pc.page_code))
                               or upper(btrim(o.v)) in (select upper(btrim(x)) from jsonb_array_elements_text(coalesce(pc.page_codes, '[]'::jsonb)) x)))
       and exists (select 1 from catalogue.courses o where upper(o.course_code) = upper(btrim(pc.page_code)) and o.course_code is not null
                     and o.id <> t.id and o.lifecycle_status = 'active')) printed_other,
      -- s2118: an identity proved by a code or by a person, which the printed code does not overturn here
      (coalesce(p_identity, pc.identity_basis) in ('cricos_code', 'adapter_code', 'nzqa_code', 'manual')
       or (t.course_url = p_url and exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = t.id and m.field in ('official_url', 'course_url')))
       or exists (select 1 from catalogue.course_links l join pipeline.sources so on so.id = l.source_id
                   where l.course_id = t.id and l.url = p_url and l.link_type = 'official_course' and l.status = 'active' and so.source_type in ('layer4_human_review', 'manual_entry'))) code_proved,
      exists (select 1 from catalogue.course_identifiers i where i.provider_id = t.provider_id and i.course_id <> t.id and lower(i.identifier) = any (t.tokens)
                 and i.identifier ~ '[A-Za-z]' and i.identifier ~ '[0-9]' and not lower(i.identifier) = any (k.own)) other_code,
      -- the page names this course's own section or award (title, code or section), needed for an approved exception
      (t.tokens && k.own
       or position(' ' || t.tk || ' ' in ' ' || security.course_title_key(t.frag || ' ' || t.title) || ' ') > 0
       or (t.frag <> '' and security.course_title_key(t.frag) = t.tk)
       ) names_course,
      -- an exit or nested award on its parent course's page: programme-specific evidence only (binding.award_page_evidence), never a title match
      ((s.ae ? 'page_names_award'
        and (exists (select 1 from pipeline.coverage_course_pages g where g.provider_id = t.provider_id and g.url = p_url and g.course_id <> t.id
                       and position(' ' || t.tk || ' ' in ' ' || security.course_title_key(g.candidates->'adapter_extra'->>'exit_awards') || ' ') > 0)
             or exists (select 1 from pipeline.course_exit_awards a where a.child_course_id = t.id and a.page_url = p_url and a.active and a.link_type = 'exit_award'
                          and a.evidence_id is not null and position(' ' || t.tk || ' ' in ' ' || security.course_title_key(a.printed) || ' ') > 0)))
       or (s.ae ? 'recorded_by_hand'
           and exists (select 1 from pipeline.course_exit_awards a where a.child_course_id = t.id and a.page_url = p_url and a.active and a.set_by = 'hand' and a.evidence_id is not null))) award_evidence,
      (select array_agg(distinct split_part(e, '|', 2)) from s, jsonb_array_elements_text(s.ex) e
        where split_part(e, '|', 1) = t.provider_id::text and p_url ~* substr(e, length(split_part(e, '|', 1)) + length(split_part(e, '|', 2)) + 3)) exceptions,
      (cardinality(lv.page_lv) > 0 and cardinality(lv.course_lv) > 0 and not lv.page_lv && lv.course_lv) other_level,
      (cardinality(vm.page_only) > 0 or (vm.page_credit is not null and vm.course_credit is not null and vm.page_credit <> vm.course_credit)) other_variant,
      (cardinality(nm.page_tok) >= s.min_tok and cardinality(nm.course_tok) > 0
       and not exists (select 1 from unnest(nm.page_tok) a, unnest(nm.course_tok) b where left(a, s.stem) = left(b, s.stem))) other_name,
      (p_identity is not null
       or exists (select 1 from pipeline.coverage_course_pages g where g.course_id = t.id and (g.url = p_url or g.candidates->>'final_url' = p_url
                                                        or g.url = any ((select security.course_page_url_variants_v1(co.provider_id, p_url) from catalogue.courses co where co.id = p_course)::text[]))
                    and g.read_status = 'read' and g.identity_basis is not null)
       or (t.course_url = p_url and exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = t.id and m.field in ('official_url', 'course_url')))
       or exists (select 1 from catalogue.course_links l join pipeline.sources so on so.id = l.source_id
                   where l.course_id = t.id and l.url = p_url and l.link_type = 'official_course' and l.status = 'active' and so.source_type in ('layer4_human_review', 'manual_entry'))) proved,
      t.host, t.title, lv.course_lv, lv.page_lv, vm.page_only, vm.page_credit, vm.course_credit, yr.page_year, yr.cur_year, sh.n_other, sh.n_diff,
      sib.other_title, cp.other_campus, s.max_age, pc.page_code, pp.printed_codes
    from t, s, k, lv, vm, nm, yr, sh, sib, cp, pc, pp),
  v as (
    select ev.*,
      case
        when ev.host is null then array['refuse', 'no_course', 'the course is not in the catalogue']
        when ev.other_provider then array['refuse', 'provider', 'the page is on another provider''s website (' || ev.host || ')']
        -- s2118 (release 106 §3; QA HOLD 21 Dec 16:22): a search or listing address is never an identity proof, whatever its query value
        when ev.search_result then array['refuse', 'search_result', 'the page address is a search or listing result (its path, a search parameter, a results-list parameter, or this course''s own code among other words in its query), so the page is not proof of this course''s page (COURSE_IDENTITY_UNRESOLVED)']
        when ev.page_year < ev.cur_year then array['refuse', 'older_year', 'the page is the ' || ev.page_year || ' handbook entry, and this course already has a ' || ev.cur_year || ' page']
        when ev.page_year < extract(year from now())::int - ev.max_age then array['refuse', 'old_year', 'the page is the ' || ev.page_year || ' handbook entry, older than the handbook years allowed']
        when ev.domestic_page then array['refuse', 'audience', 'the page is for domestic students, and this course is for international students']
        when ev.international_page then array['refuse', 'audience', 'the page is for international students, and this course is for domestic students']
        when ev.shared and ev.award_evidence then array['pass', 'award_on_parent_page', 'the page of the longer course, which names this award as available within it']
        when ev.shared and ev.names_course and 'shared_page' = any (coalesce(ev.exceptions, '{}')) then array['pass', 'exception_shared_page', 'an approved shared page that names this course''s own section']
        -- CF-247 s2211 Binding-SharedPageOwnCode: shared only by its address, yet it prints exactly this course's own code under a heading equal to its title
        when ev.shared and ev.shared_own_code then array['pass', 'shared_address_own_code', 'the address looks like a shared page, but the newest signed read prints exactly one course code, this course''s own, under a heading equal to its title']
        when ev.shared then array['refuse', 'shared_page', 'the page is shared by several courses, or is a fee, application or course list page, and nothing on it shows this course''s own section']
        when ev.own_code then array['pass', 'own_code', 'the page address or title shows this course''s own code']
        when ev.other_code then array['refuse', 'other_code', 'the page address or title shows another course''s code']
        -- CF-247 s2144 (release 120 §3): a page printing this course's own code and no other is decided before level, variant and the address rules
        when ev.printed_own then array['pass', 'printed_own_code', 'the newest signed read of the page prints this course''s own code and no other code']
        when ev.other_level and ev.award_evidence then array['pass', 'award_on_parent_page', 'the page of the longer course, which names this award as available within it']
        when ev.other_level and ev.names_course and 'nested_award' = any (coalesce(ev.exceptions, '{}')) then array['pass', 'exception_nested_award', 'an approved page of the longer course that names this award']
        when ev.other_level then array['refuse', 'level', 'the page is for another qualification level (' || array_to_string(ev.page_lv, ', ') || '), not this course''s (' || array_to_string(ev.course_lv, ', ') || ')']
        when ev.other_variant then array['refuse', 'variant', 'the page is for another version of the award (' || coalesce(nullif(array_to_string(ev.page_only, ', '), ''), ev.page_credit || ' credit points') || ')']
        when ev.other_title is not null then array['refuse', 'sibling', 'the page address is another course''s at this provider (' || ev.other_title || ')']
        when ev.other_name then array['refuse', 'name', 'the page address and title do not name this programme']
        when ev.other_campus is not null then array['refuse', 'campus', 'the page is for another campus (' || ev.other_campus || ')']
        -- s2118 (release 102 §3): a title proof does not pass a page whose own printed code is another course's (COURSE_IDENTITY_UNRESOLVED)
        when ev.printed_other and not ev.code_proved then array['refuse', 'printed_other_code', 'the page prints another course''s code (' || upper(btrim(ev.page_code)) || ') and not this course''s, so a title match does not prove it is this course''s page (COURSE_IDENTITY_UNRESOLVED)']
        -- CF-247 s2153 (release 130 (b)): a title identity is not proved on a page that prints only other courses' CRICOS codes (COURSE_IDENTITY_UNRESOLVED)
        when ev.title_over_other_code and not ev.code_proved then array['refuse', 'printed_other_code', 'the page prints CRICOS codes ('
             || (select string_agg(upper(btrim(x #>> '{}')), ', ') from jsonb_array_elements(ev.printed_codes) x where jsonb_typeof(x) = 'string')
             || ') and none is this course''s, so a title match does not prove it is this course''s page (COURSE_IDENTITY_UNRESOLVED)']
        when ev.proved then array['pass', 'identity_proof', 'nothing on the page contradicts the course, and its identity is proved']
        else array['unproven', 'unproven', 'nothing on the page proves yet that it is this course''s own page']
      end r
    from ev right join (select 1) one on true)
  select jsonb_build_object('verdict', v.r[1], 'rule', v.r[2], 'reason', v.r[3], 'url', p_url,
           'checks', jsonb_strip_nulls(jsonb_build_object('course_levels', to_jsonb(v.course_lv), 'page_levels', to_jsonb(v.page_lv), 'variants', to_jsonb(v.page_only),
             'page_year', v.page_year, 'course_year', v.cur_year, 'other_courses_on_page', v.n_other, 'other_titles_on_page', v.n_diff,
             'other_course', v.other_title, 'other_campus', v.other_campus, 'exceptions', to_jsonb(v.exceptions), 'names_course', v.names_course,
             'own_code', v.own_code, 'printed_own', v.printed_own, 'shared_own_code', v.shared_own_code, 'printed_codes', v.printed_codes, 'printed_code', v.page_code, 'printed_other', v.printed_other, 'search_result', v.search_result, 'award_evidence', v.award_evidence, 'proved', v.proved, 'title', nullif(v.title, ''))))
    from v
