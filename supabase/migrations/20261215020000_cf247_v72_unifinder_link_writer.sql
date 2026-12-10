-- CF-247 v7.2 "UniFinder writers: links, entry, descriptions", part 1: the official course link writer.
-- APPROVED BY NAME: Platform Admin, 11 Dec 2026 about 07:15 AEDT (RULE 0.1): "One PR: links, entry, descriptions"; course links "should be UniFinder
-- job and admission. This is the bare foundation of everything that follows". Shipped first, as its own complete pull request (COORD-S1 07:45:
-- "ship the link writer as early as is safe"). Design: admin docs/platform/globaled-pim/v7.2/V72-UNIFINDER-WRITERS-AMENDMENT.md.
-- Generic engine work: no university, course, address, pattern, word list, amount or date is written here (RULE 0.5, 0.7). Every university's
-- wording (site search addresses, not-found wording, year forms, query views, page of record) is a reader rule row set after merge.
--
-- What it does (flow stages: prove (D74), write, validate):
-- 1. security.d74_link_page_refusal_v1: the page checks every candidate passes: own host; not a domestic view; not a not-found page
--    (all.link_not_found_patterns); not a site search or listing address (all.link_refuse_url_patterns); a query string only when it is a declared
--    view (all.link_query_allowed_patterns, the mapping page_view query, course_link.international_views, or the page of record rule); not an
--    old-year page (a four-digit year path segment, or a year read by all.link_year_url_patterns, before the reporting year); a course page (a title
--    or first heading, and at most d74.link_max_codes_on_page CRICOS codes printed); the university's page of record when it names one
--    (all.course_page_preference).
-- 2. security.d74_link_proofs_v1: the GOLD2 identity of each candidate page on its stored copy and page_text_v1 reading: the course's CRICOS printed
--    and mapping to no other active course, then the university's own course code in the address path (never the query string or a referrer),
--    then the exact unique title; a partial title goes to Layer 4. Three kinds of work:
--      read_page  - the page a D74 field batch refused OFFICIAL_COURSE_BINDING_MISSING (the largest cause of D74 refusals, COORD-S1 07:45);
--      no_link    - an active course with no active official link: its bound page, its own stored copies, or a university copy printing its
--                   CRICOS (the CRICOS-proven unbound courses), a data copy through all.feed_page_template;
--      course_url - an active course with an active official link and an empty course_url: the link's own page, proven again.
-- 3. security.d74_link_batch_v1: one writer. A proven row inserts catalogue.course_links (official_course, international, never primary, its stored
--    copy as evidence) and fills an empty courses.course_url, each with a pilot_write_v1 receipt and a D74 row disposition (field official_link),
--    so the write validator reads every write back. A link at the exact address of a refused D74 page starts D74's own re-check of that page
--    (security.d74_enqueue_official_link_recheck_v1, by trigger). Nothing is taken back: a changed stored copy is proven again on the next pass.
-- 4. security.d74_links_tick_v1 (rollup target d74-official-links, catalogued; no cron job): read-backs first, then universities with work.
-- 5. The old writers are switched off in the same change: official-link-admit (security.official_link_admit_v1 and security.feed_link_admit_v1)
--    and the course_url fill (security.course_url_fill_v1 and its guard 3, which emptied a link whenever its binding's copy changed; already off by
--    course_url.fill_enabled = 0). Each is marked retiring with replaced_by.
-- Guards: no existing function body is replaced (no md5 guard needed); the write validator's targets are unchanged (catalogue.course_links and
-- catalogue.courses are registered), so its qualification stands. G1: one catalogued rollup target (cron count unchanged). G2: d74.link_* settings.
-- G3: no consumer object is touched. Nothing is dropped or deleted.
-- Replaces: security.official_link_admit_v1, security.feed_link_admit_v1 (rollup target official-link-admit switched off), security.course_url_fill_v1
--   (job course-url-fill, already off)
-- Retires: official-link-admit, security.official_link_admit_v1, security.feed_link_admit_v1, security.course_url_fill_v1 (retiring, replaced by
--   security.d74_link_batch_v1; dropped only by a paste file after hygiene.retire_after_days)
set local lock_timeout = '5s';  -- fixed: lock wait for the new functions

-- G2: every size, window and switch is a setting
insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values
 ('pipeline', 'd74.link_enabled', 'Official link writer: on', '1 runs the D74 official link writer (links and course_url from proven own pages); 0 stops it.',
  'number', to_jsonb(1), 0, 1, 'on/off', 'Official link', 'security.d74_links_tick_v1', 602, 'v7.2 UniFinder writers (Platform Admin approval 11 Dec 2026 07:15)'),
 ('pipeline', 'd74.link_rows_per_batch', 'Official link writer: rows a university a run', 'Each run judges at most this many candidate rows for one university.',
  'number', to_jsonb(100), 10, 2000, 'rows', 'Official link', 'security.d74_link_batch_v1', 603, 'v7.2 UniFinder writers (Platform Admin approval 11 Dec 2026 07:15)'),
 ('pipeline', 'd74.link_providers_per_tick', 'Official link writer: universities a run', 'Each run works for at most this many universities, those with refused D74 pages first.',
  'number', to_jsonb(6), 1, 100, 'universities', 'Official link', 'security.d74_links_tick_v1', 604, 'v7.2 UniFinder writers (Platform Admin approval 11 Dec 2026 07:15)'),
 ('pipeline', 'd74.link_tick_seconds', 'Official link writer: time a run', 'A run starts no new university, and a university''s batch writes no new row, after this many seconds.',
  'number', to_jsonb(25), 5, 120, 'seconds', 'Official link', 'security.d74_links_tick_v1', 605, 'v7.2 UniFinder writers (Platform Admin approval 11 Dec 2026 07:15)'),
 ('pipeline', 'd74.link_readback_batches', 'Official link writer: batches read back a run', 'Each run reads back at most this many written batches first.',
  'number', to_jsonb(4), 0, 50, 'batches', 'Official link', 'security.d74_links_tick_v1', 606, 'v7.2 UniFinder writers (Platform Admin approval 11 Dec 2026 07:15)'),
 ('pipeline', 'd74.link_readbacks_per_batch', 'Official link writer: receipts read back a batch', 'Each read-back of a batch checks at most this many receipts.',
  'number', to_jsonb(60), 1, 1000, 'receipts', 'Official link', 'security.d74_links_tick_v1', 607, 'v7.2 UniFinder writers (Platform Admin approval 11 Dec 2026 07:15)'),
 ('pipeline', 'd74.link_refusal_lookback_days', 'Official link writer: refused D74 pages looked at', 'Pages a D74 field batch refused OFFICIAL_COURSE_BINDING_MISSING within this many days are proven for a link.',
  'number', to_jsonb(7), 1, 60, 'days', 'Official link', 'security.d74_link_proofs_v1', 608, 'v7.2 UniFinder writers (Platform Admin approval 11 Dec 2026 07:15)'),
 ('pipeline', 'd74.link_retry_hours', 'Official link writer: hours before a refused page is judged again', 'A course and stored copy refused within this many hours is not judged again unless the copy changed.',
  'number', to_jsonb(24), 1, 720, 'hours', 'Official link', 'security.d74_link_proofs_v1', 609, 'v7.2 UniFinder writers (Platform Admin approval 11 Dec 2026 07:15)'),
 ('pipeline', 'd74.link_max_codes_on_page', 'Official link writer: most CRICOS codes on a course page', 'A page printing more CRICOS codes than this is a list, not a course page (LINK_NOT_COURSE_PAGE).',
  'number', to_jsonb(3), 1, 20, 'codes', 'Official link', 'security.d74_link_page_refusal_v1', 610, 'v7.2 UniFinder writers (Platform Admin approval 11 Dec 2026 07:15)'),
 ('pipeline', 'd74.link_not_found_chars', 'Official link writer: page text read for not-found wording', 'The not-found wording rule is tested on the title, the first heading and this many characters of the stored page text.',
  'number', to_jsonb(1500), 100, 20000, 'characters', 'Official link', 'security.d74_link_page_refusal_v1', 611, 'v7.2 UniFinder writers (Platform Admin approval 11 Dec 2026 07:15)')
on conflict (toolset_key, key) do nothing;

-- the reader rule keys (registered with no value; each university's wording is configuration)
insert into pipeline.reader_rule_keys(field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values
 ('all', 'link_refuse_url_patterns', 'Links: site search and listing addresses',
  'Regular expressions (case ignored) over a page address. A matching page is a site search, listing or index page, never a course''s official page (LINK_SEARCH_PAGE).',
  'regex_list', null, 0, 'patterns', 'security.d74_link_page_refusal_v1', true, 621, 'v7.2 UniFinder writers'),
 ('all', 'link_not_found_patterns', 'Links: not-found page wording',
  'Regular expressions (case ignored) over the stored page''s title, first heading and opening text. A matching page is a not-found or error page (LINK_NOT_FOUND_PAGE); nothing on it, its address or its referrer proves a course.',
  'regex_list', null, 0, 'patterns', 'security.d74_link_page_refusal_v1', true, 622, 'v7.2 UniFinder writers'),
 ('all', 'link_year_url_patterns', 'Links: year in a page address',
  'Regular expressions (case ignored) over a page address, each with one capture group that is a year (for example a year query value). A page whose year is before the reporting year is an old-year page (LINK_OLD_YEAR). A four-digit year path segment is always read.',
  'regex_list', null, 0, 'patterns', 'security.d74_link_page_refusal_v1', true, 623, 'v7.2 UniFinder writers'),
 ('all', 'link_query_allowed_patterns', 'Links: page views with a query string',
  'Regular expressions (case ignored) over a page address. A course page address with a query string is accepted only when it matches one of these, the mapping''s page_view query, a course_link.international_views entry or the page of record rule (otherwise LINK_QUERY_PAGE).',
  'regex_list', null, 0, 'patterns', 'security.d74_link_page_refusal_v1', true, 624, 'v7.2 UniFinder writers')
on conflict do nothing;

-- the field the D74 batches and dispositions carry
insert into pipeline.module_registry(module, label, state, fields, reason, qualify, admit_target, canary_field, compare_kind, reader_route)
values ('official_link', 'Official course links', 'draft', '["official_course_url", "course_url"]'::jsonb,
        'v7.2 UniFinder writers (Platform Admin approval 11 Dec 2026 07:15): a D74 batch field (pipeline.d74_field_batches); no mapping module, so draft',
        '{}'::jsonb, jsonb_build_object('tables', jsonb_build_array('catalogue.course_links', 'catalogue.courses'), 'columns', jsonb_build_array('course_url'), 'receipt', 'pilot_write_v1'),
        null, 'text_supported', 'page-text-v1')
on conflict (module) do nothing;

CREATE OR REPLACE FUNCTION security.regex_ok_v1(p text)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
begin
  perform '' ~ p;
  return true;
exception when invalid_regular_expression then
  return false;
end $function$;
comment on function security.regex_ok_v1(text) is 'v7.2 UniFinder writers: true when a regular expression compiles.';

-- 1. the page checks, with the university's rules read once (security.d74_link_rules_v1)
CREATE OR REPLACE FUNCTION security.d74_link_rules_v1(p_provider uuid, p_year integer)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'not_found', (select coalesce(jsonb_agg(x), '[]'::jsonb) from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'link_not_found_patterns', null)) = 'array'
                    then security.reader_rule_v1(p_provider, 'all', 'link_not_found_patterns', null) else '[]'::jsonb end) x where btrim(x) <> '' and security.regex_ok_v1(x)),
    'refuse', (select coalesce(jsonb_agg(x), '[]'::jsonb) from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'link_refuse_url_patterns', null)) = 'array'
                    then security.reader_rule_v1(p_provider, 'all', 'link_refuse_url_patterns', null) else '[]'::jsonb end) x where btrim(x) <> '' and security.regex_ok_v1(x)),
    'year', (select coalesce(jsonb_agg(x), '[]'::jsonb) from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'link_year_url_patterns', null)) = 'array'
                    then security.reader_rule_v1(p_provider, 'all', 'link_year_url_patterns', null) else '[]'::jsonb end) x where btrim(x) <> '' and security.regex_ok_v1(x)),
    'query', (select coalesce(jsonb_agg(x), '[]'::jsonb) from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'link_query_allowed_patterns', null)) = 'array'
                    then security.reader_rule_v1(p_provider, 'all', 'link_query_allowed_patterns', null) else '[]'::jsonb end) x where btrim(x) <> '' and security.regex_ok_v1(x)),
    'pref', (select coalesce(jsonb_agg(replace(x, '{year}', p_year::text)), '[]'::jsonb) from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'course_page_preference', null)) = 'array'
                    then security.reader_rule_v1(p_provider, 'all', 'course_page_preference', null) else '[]'::jsonb end) x where btrim(x) <> '' and security.regex_ok_v1(replace(x, '{year}', p_year::text))),
    'domestic', (select coalesce(jsonb_agg(x), '[]'::jsonb) from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'domestic_view_patterns', null)) = 'array'
                    then security.reader_rule_v1(p_provider, 'all', 'domestic_view_patterns', null) else '[]'::jsonb end) x where btrim(x) <> '' and security.regex_ok_v1(x)),
    'views', (select coalesce(jsonb_agg(distinct lower(btrim(ltrim(v.mapping #>> '{page_view,query}', '?')))), '[]'::jsonb)
                from pipeline.uni_adapter_mapping_versions v
               where v.provider_id = p_provider and v.mapping #>> '{page_view,type}' = 'query'
                 and nullif(btrim(ltrim(v.mapping #>> '{page_view,query}', '?')), '') is not null
                 and (v.state in ('active', 'qualified')
                      or exists (select 1 from pipeline.mapping_module_state s where s.provider_id = v.provider_id and s.active_version = v.version))),
    'hosts', to_jsonb(security.provider_hosts_v1(p_provider)),
    'max_codes', security.pipeline_num_v1('d74.link_max_codes_on_page', 3),
    'head_chars', security.pipeline_num_v1('d74.link_not_found_chars', 1500))
$function$;
comment on function security.d74_link_rules_v1(uuid, integer) is
  'v7.2 UniFinder writers: one university''s link page rules (all.link_* reader rules, page of record, domestic views, declared query views, own hosts and the d74.link_* limits), read once a run.';

CREATE OR REPLACE FUNCTION security.d74_link_page_refusal_v1(p_provider uuid, p_rules jsonb, p_url text, p_title text, p_text text, p_codes integer, p_year integer)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_url text := split_part(coalesce(p_url, ''), '#', 1);
  v_host text := regexp_replace(lower(coalesce(substring(coalesce(p_url, '') from '^https?://([^/?#:]+)'), '')), '^www\.', '');
  v_path text := coalesce(substring(split_part(coalesce(p_url, ''), '#', 1) from '^https?://[^/?#]+(/[^?#]*)'), '/');
  v_query text := nullif(split_part(split_part(coalesce(p_url, ''), '#', 1), '?', 2), '');
  v_head text := left(concat_ws(E'\n', p_title, p_text), coalesce((p_rules->>'head_chars')::integer, 0));
  v_pref_hit boolean;
  x text; y text;
begin
  if v_host = '' or not exists (select 1 from jsonb_array_elements_text(coalesce(p_rules->'hosts', '[]'::jsonb)) h where h <> '' and (v_host = h or v_host like '%.' || h)) then
    return 'LINK_NOT_OWN_HOST';
  end if;
  if exists (select 1 from jsonb_array_elements_text(coalesce(p_rules->'domestic', '[]'::jsonb)) d where v_url ~* d) then return 'DOMESTIC_VIEW_SELECTED'; end if;
  if exists (select 1 from jsonb_array_elements_text(coalesce(p_rules->'not_found', '[]'::jsonb)) d where v_head ~* d) then return 'LINK_NOT_FOUND_PAGE'; end if;
  if exists (select 1 from jsonb_array_elements_text(coalesce(p_rules->'refuse', '[]'::jsonb)) d where v_url ~* d) then return 'LINK_SEARCH_PAGE'; end if;
  v_pref_hit := exists (select 1 from jsonb_array_elements_text(coalesce(p_rules->'pref', '[]'::jsonb)) d where v_url ~* d);
  -- a query string only as a declared view: the university's own rule, its mapping page_view query, course_link.international_views or the page of record
  if v_query is not null and not v_pref_hit
     and not exists (select 1 from jsonb_array_elements_text(coalesce(p_rules->'query', '[]'::jsonb)) d where v_url ~* d)
     and not exists (select 1 from jsonb_array_elements_text(coalesce(p_rules->'views', '[]'::jsonb)) d where lower(v_query) = d)
     and security.course_link_international_view_v1(split_part(v_url, '?', 1)) is distinct from v_url then
    return 'LINK_QUERY_PAGE';
  end if;
  -- an old-year page: a year path segment, or a year a university's own rule reads from the address
  for y in select m[1] from regexp_matches(v_path, '(?:^|/)((?:19|20)[0-9]{2})(?=/|$)', 'g') m loop  -- fixed: a year path segment is four digits
    if y::integer < p_year then return 'LINK_OLD_YEAR'; end if;
  end loop;
  for x in select jsonb_array_elements_text(coalesce(p_rules->'year', '[]'::jsonb)) loop
    y := substring(v_url from x);
    if y ~ '^[0-9]{4}$' and y::integer < p_year then return 'LINK_OLD_YEAR'; end if;
  end loop;
  if nullif(btrim(coalesce(p_title, '')), '') is null then return 'LINK_NOT_COURSE_PAGE'; end if;
  if coalesce(p_codes, 0) > coalesce((p_rules->>'max_codes')::integer, 0) then return 'LINK_NOT_COURSE_PAGE'; end if;
  if jsonb_array_length(coalesce(p_rules->'pref', '[]'::jsonb)) > 0 and not v_pref_hit then return 'LINK_NOT_PAGE_OF_RECORD'; end if;
  return null;
end $function$;
comment on function security.d74_link_page_refusal_v1(uuid, jsonb, text, text, text, integer, integer) is
  'v7.2 UniFinder writers: the page checks of the official link writer; null when the page may be a course''s official page, else the refusal reason. Wording is reader rules (all.link_*), never code.';


-- the course page address made from a data copy's address (all.feed_page_template), on the university's own host; null when there is none
CREATE OR REPLACE FUNCTION security.d74_link_feed_address_v1(p_provider uuid, p_url text)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_rule jsonb := security.reader_rule_v1(p_provider, 'all', 'feed_page_template', null); v_url text;
begin
  if jsonb_typeof(v_rule) <> 'array' or jsonb_array_length(v_rule) <> 2 then return null; end if;
  begin
    v_url := regexp_replace(regexp_replace(btrim(p_url), '[?#].*$', ''), v_rule->>0, v_rule->>1);
  exception when invalid_regular_expression then return null;
  end;
  if v_url = regexp_replace(btrim(p_url), '[?#].*$', '') or security.provider_page_host_v1(p_provider, v_url) <> 'own' then return null; end if;
  return v_url;
end $function$;
comment on function security.d74_link_feed_address_v1(uuid, text) is 'v7.2 UniFinder writers: a data copy''s course page address by the university''s all.feed_page_template rule (as security.feed_link_admit_v1).';

-- 2. the proofs: every candidate row with its GOLD2 basis and its reason (ROW_VERIFIED, LAYER4_PARTIAL_TITLE or a refusal)
CREATE OR REPLACE FUNCTION security.d74_link_proofs_v1(p_provider uuid, p_year integer, p_limit integer)
 RETURNS TABLE(kind text, evidence_id uuid, job_id uuid, course_id uuid, url text, basis text, quote text, sha256 text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with courses as materialized (
    select c.id, c.course_url, lower(regexp_replace(coalesce(c.canonical_title, ''), '[^[:alnum:]]', '', 'g')) t,
           coalesce(array(select upper(btrim(cr.registration_code)) from catalogue.course_registrations cr
                           where cr.course_id = c.id and lower(cr.scheme) = 'cricos' and coalesce(cr.status, 'active') = 'active'), '{}') codes,
           exists (select 1 from catalogue.course_links l where l.course_id = c.id and l.link_type = 'official_course' and l.status = 'active') has_link
      from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active'),
  code_owner as materialized (  -- each CRICOS code of the university's active courses, with the one course it belongs to (null when shared)
    select x.code, case when count(distinct x.id) = 1 then min(x.id::text)::uuid end course_id
      from courses co cross join lateral (select unnest(co.codes) code, co.id) x group by x.code),
  title_owner as materialized (
    select co.t, case when count(*) = 1 then min(co.id::text)::uuid end course_id from courses co where length(co.t) >= 8 group by co.t),
  bases as materialized (select security.official_link_bases_v1(p_provider) b, security.mapping_course_code_pattern_v1(p_provider) code_re,
                               security.d74_link_rules_v1(p_provider, p_year) rules),
  prov_codes as materialized (  -- the university's own stored copies (not captured for one course): each CRICOS code each prints
    select r.evidence_id, upper(x->>'code') code
      from pipeline.evidence_artifacts e
      join pipeline.reader_job_results r on r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from e.content_hash
      cross join lateral jsonb_array_elements(case when jsonb_typeof(r.output->'codes') = 'array' then r.output->'codes' else '[]'::jsonb end) x
     where e.entity_id = p_provider and e.storage_path is not null and coalesce(x->>'kind', 'cricos') = 'cricos'),
  -- the work: (course, stored copy, kind)
  work_all as (
    select 'read_page'::text kind, d.course_id, d.evidence_id, 'refused'::text src
      from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
     where b.provider_id = p_provider and b.field <> 'official_link' and d.reason = 'OFFICIAL_COURSE_BINDING_MISSING' and d.course_id is not null
       and b.created_at >= now() - make_interval(days => security.pipeline_num_v1('d74.link_refusal_lookback_days', 7)::integer)
       and d.course_id in (select id from courses)
    union
    select 'no_link', co.id, g.evidence_id, 'binding' from courses co join pipeline.coverage_course_pages g on g.course_id = co.id and g.evidence_id is not null
     where not co.has_link
    union
    select 'no_link', co.id, e.id, 'entity' from courses co join pipeline.evidence_artifacts e on e.entity_id = co.id and e.storage_path is not null
     where not co.has_link
    union
    select 'no_link', co.id, pc.evidence_id, 'provider'
      from courses co cross join lateral unnest(co.codes) cc(code) join prov_codes pc on pc.code = cc.code
     where not co.has_link
    union
    -- an empty course_url: the active link's own stored copy, its newest stored copy with a page_text_v1 reading, or the bound page at the same address
    select 'course_url', co.id, x.evidence_id, 'link'
      from courses co join catalogue.course_links l on l.course_id = co.id and l.link_type = 'official_course' and l.status = 'active'
      cross join lateral (
        select l.evidence_id where l.evidence_id is not null
        union
        (select e.id from pipeline.evidence_artifacts e
          where lower(e.source_url) = lower(l.url) and e.source_url = l.url and e.storage_path is not null
            and exists (select 1 from pipeline.reader_job_results r where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok'
                          and r.evidence_sha256 is not distinct from e.content_hash)
          order by e.captured_at desc nulls last limit 1)
        union
        select g.evidence_id from pipeline.coverage_course_pages g
         where g.course_id = co.id and g.evidence_id is not null and coalesce(nullif(g.candidates->>'final_url', ''), g.url) = l.url) x(evidence_id)
     where nullif(btrim(coalesce(co.course_url, '')), '') is null),
  -- not judged and refused within the retry window on the same bytes
  work as (
    select w.* from work_all w join pipeline.evidence_artifacts e on e.id = w.evidence_id
     where not exists (select 1 from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
                        where d.course_id = w.course_id and d.evidence_id = w.evidence_id and b.provider_id = p_provider and b.field = 'official_link'
                          and d.sha256 is not distinct from e.content_hash and d.reason not in ('ADMITTED', 'ROW_VERIFIED')
                          and b.created_at >= now() - make_interval(hours => security.pipeline_num_v1('d74.link_retry_hours', 24)::integer))),
  -- the courses of this run, before any page is read: refused D74 pages first, then courses with no link, then an empty course_url
  pick as materialized (
    select z.course_id from (select w.course_id, min(array_position(array['read_page', 'no_link', 'course_url'], w.kind)) k from work w group by w.course_id) z
     order by z.k, z.course_id limit greatest(0, coalesce(p_limit, 0))),
  -- each stored copy with its latest page_text_v1 reading on the same bytes
  pages as materialized (
    select w.kind, w.src, w.course_id, w.evidence_id, e.source_url, e.content_hash, e.captured_at, rd.job_id, rd.output o,
           rd.evidence_sha256, e.storage_path,
           array(select distinct upper(x->>'code') from jsonb_array_elements(case when jsonb_typeof(rd.output->'codes') = 'array' then rd.output->'codes' else '[]'::jsonb end) x
                  where coalesce(x->>'kind', 'cricos') = 'cricos' and nullif(btrim(x->>'code'), '') is not null) pcodes,
           array(select lower(regexp_replace(coalesce(h, ''), '[^[:alnum:]]', '', 'g'))
                   from (select rd.output->>'title' h union all
                         select x->>'text' from jsonb_array_elements(case when jsonb_typeof(rd.output->'headings') = 'array' then rd.output->'headings' else '[]'::jsonb end) x
                          where coalesce((x->>'level')::int, 1) = 1) hh where coalesce(h, '') <> '') ptitles,
           coalesce(nullif(btrim(rd.output->>'title'), ''),
                    (select x->>'text' from jsonb_array_elements(case when jsonb_typeof(rd.output->'headings') = 'array' then rd.output->'headings' else '[]'::jsonb end) x
                      where nullif(btrim(x->>'text'), '') is not null order by coalesce((x->>'level')::int, 1) limit 1)) title
      from (select distinct w.kind, w.src, w.course_id, w.evidence_id from work w where w.course_id in (select pick.course_id from pick)) w
      join pipeline.evidence_artifacts e on e.id = w.evidence_id
      left join lateral (select r.job_id, r.output, r.evidence_sha256 from pipeline.reader_job_results r
                          where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from e.content_hash
                          order by r.recorded_at desc limit 1) rd on true),
  -- the address the link would carry: the page's own address, or for a data copy (no title) the university's feed_page_template
  addr as (
    select p.*, case
        when p.kind = 'course_url' then (select l.url from catalogue.course_links l where l.course_id = p.course_id and l.link_type = 'official_course' and l.status = 'active'
                                          order by l.is_primary desc, (l.evidence_id = p.evidence_id) desc, l.last_verified_at desc nulls last, l.id limit 1)
        when p.title is not null then p.source_url
        else security.d74_link_feed_address_v1(p_provider, p.source_url) end link_url
      from pages p),
  judged as (
    select a.*, co.codes ccodes, co.t ct, co.course_url, co.has_link,
           -- GOLD2: the course's CRICOS printed and owned by this course alone, the university's code in the address path, the exact unique title
           case
             when cardinality(co.codes) > 0 and a.pcodes && co.codes
                  and not exists (select 1 from unnest(a.pcodes) pc join code_owner o on o.code = pc where o.course_id is distinct from a.course_id)
                  and 'cricos_code' = any ((select b from bases)::text[]) then 'cricos_code'
             when (select code_re from bases) is not null and 'adapter_code' = any ((select b from bases)::text[])
                  and (select array_agg(ci.course_id) from catalogue.course_identifiers ci join courses c2 on c2.id = ci.course_id
                        where ci.provider_id = p_provider and ci.scheme = 'provider_course_code'
                          and ci.identifier = upper(substring(coalesce(substring(split_part(a.link_url, '#', 1) from '^https?://[^/?#]+(/[^?#]*)'), '') from (select code_re from bases))))
                      = array[a.course_id]
                  and not exists (select 1 from unnest(a.pcodes) pc join code_owner o on o.code = pc where o.course_id is distinct from a.course_id) then 'adapter_code'
             when length(co.t) >= 8 and (select o.course_id from title_owner o where o.t = co.t) = a.course_id and co.t = any (a.ptitles)
                  and not exists (select 1 from unnest(a.pcodes) pc join code_owner o on o.code = pc where o.course_id is distinct from a.course_id)
                  and 'exact_title' = any ((select b from bases)::text[]) then 'exact_title'
             when a.kind = 'no_link' and length(co.t) >= 12 and (select o.course_id from title_owner o where o.t = co.t) = a.course_id
                  and exists (select 1 from unnest(a.ptitles) tt where tt <> co.t and position(co.t in tt) > 0)
                  and not exists (select 1 from unnest(a.pcodes) pc join code_owner o on o.code = pc where o.course_id is distinct from a.course_id) then 'partial_title'
           end basis
      from addr a join courses co on co.id = a.course_id),
  reasons as (
    select j.*, case
        when j.storage_path is null or j.content_hash is null then 'RETAINED_HASH_MISMATCH'
        when j.o is null then 'PAGE_TEXT_NOT_READ'
        when j.link_url is null then 'LINK_DATA_COPY_NO_TEMPLATE'
        else coalesce(security.d74_link_page_refusal_v1(p_provider, (select rules from bases), j.link_url, coalesce(j.title, j.o->>'title', 'data copy'), j.o->>'text', cardinality(j.pcodes), p_year),
          case
            when j.basis is null then 'IDENTITY_UNPROVED'
            -- a page found only through a D74 refusal of a course that has its link, or only on a university-level copy, may be any page printing the
            -- CRICOS (an apply page, a major): it is the course's page only by the university's page of record rule (data copies: its feed template)
            when ((j.src = 'refused' and j.has_link) or (j.src = 'provider' and j.title is not null))
                 and jsonb_array_length(coalesce((select rules from bases)->'pref', '[]'::jsonb)) = 0 then 'LINK_NEEDS_PAGE_OF_RECORD'
            when exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = j.course_id and m.field in ('official_url', 'course_url')) then 'MANUAL_LOCK'
            when security.page_refused_v1(j.course_id, j.link_url) then 'PAGE_REJECTED'
            when exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = j.course_id
                           and i.field_code in ('official_course_url', 'official_course_link') and i.status = 'pending') then 'LAYER4_PENDING'
            when j.basis = 'partial_title' then 'LAYER4_PARTIAL_TITLE'
            when j.kind = 'course_url' and nullif(btrim(coalesce(j.course_url, '')), '') is not null then 'FIELD_ALREADY_FILLED'
            when j.kind <> 'course_url' and exists (select 1 from catalogue.course_links l where l.course_id = j.course_id and l.link_type = 'official_course' and l.url = j.link_url) then
              case when exists (select 1 from catalogue.course_links l where l.course_id = j.course_id and l.link_type = 'official_course' and l.url = j.link_url and l.status = 'active')
                   then 'FIELD_ALREADY_FILLED' else 'LINK_HELD' end
            when j.kind <> 'course_url' and security.course_link_hold_basis_v1(j.course_id, 'official_course', j.link_url, null) is not null then 'LINK_HELD'
            else 'ROW_VERIFIED' end) end reason
      from judged j)
  -- one row a course and kind: the best basis, the page of record, the newest copy
  select r.kind, r.evidence_id, r.job_id, r.course_id, r.link_url, r.basis,
         case r.basis when 'cricos_code' then (select string_agg(c, ' ') from unnest(r.pcodes) c where c = any (r.ccodes))
                      when 'adapter_code' then coalesce(substring(split_part(r.link_url, '#', 1) from '^https?://[^/?#]+(/[^?#]*)'), r.link_url)
                      else coalesce(r.title, r.o->>'title') end,
         r.content_hash, r.reason
    from (select r.*, row_number() over (partition by r.course_id, r.kind
                                          order by (r.reason in ('ROW_VERIFIED', 'LAYER4_PARTIAL_TITLE')) desc,
                                                   array_position(array['cricos_code', 'adapter_code', 'exact_title', 'partial_title'], r.basis) nulls last,
                                                   r.captured_at desc nulls last, r.evidence_id) rn
            from reasons r) r
   where r.rn = 1
   order by array_position(array['read_page', 'no_link', 'course_url'], r.kind), (r.reason = 'ROW_VERIFIED') desc, r.course_id
   limit greatest(0, coalesce(p_limit, 0))
$function$;
comment on function security.d74_link_proofs_v1(uuid, integer, integer) is
  'v7.2 UniFinder writers: the official link writer''s candidate rows for one university (refused D74 pages first, then courses with no link, then empty course_url) with their GOLD2 basis and reason; reads stored copies and page_text_v1 readings only.';

-- 3. the one writer
CREATE OR REPLACE FUNCTION security.d74_link_batch_v1(p_provider uuid, p_year integer, p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  item record; v_batches jsonb := '{}'::jsonb; v_batch uuid; v_source uuid; v_link uuid; v_receipt bigint; v_url_receipt bigint;
  v_disp text; v_before text; v_ev record; v_admitted uuid[] := '{}'; v_counts jsonb := '{}'::jsonb; v_l4 integer := 0; n integer;
  v_decision text := 'v7.2 UniFinder writers: official link writer (Platform Admin approval 11 Dec 2026 07:15)';
  v_deadline timestamptz := coalesce(nullif(current_setting('cf.d74_link_deadline', true), '')::timestamptz,  -- the run's own deadline when a run calls it
                                     clock_timestamp() + make_interval(secs => security.pipeline_num_v1('d74.link_tick_seconds', 25)));
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-official-link:' || p_provider)) then return jsonb_build_object('state', 'busy'); end if;
  if security.d74_write_stop_v1(p_provider, 'official_link', p_year) is not null then
    return jsonb_build_object('state', 'busy', 'reason', security.d74_write_stop_v1(p_provider, 'official_link', p_year));
  end if;
  v_source := security.coverage_sweep_source(p_provider);
  for item in select * from security.d74_link_proofs_v1(p_provider, p_year, p_limit) loop
    exit when clock_timestamp() >= v_deadline;  -- rows not reached are picked by the next run (no disposition)
    -- one batch for each reading job, as every D74 field (job_id is the page_text_v1 job of the stored copy's reading)
    if item.job_id is null then
      v_counts := jsonb_set(v_counts, array[item.reason], to_jsonb(coalesce((v_counts->>item.reason)::int, 0) + 1));
      continue;
    end if;
    v_batch := (v_batches->>item.job_id::text)::uuid;
    if v_batch is null then
      insert into pipeline.d74_field_batches(provider_id, job_id, field, reporting_year, state)
      values (p_provider, item.job_id, 'official_link', p_year, 'running') returning id into v_batch;
      v_batches := v_batches || jsonb_build_object(item.job_id::text, v_batch);
    end if;
    v_disp := item.reason; v_receipt := null; v_url_receipt := null; v_link := null;
    select e.id, e.source_url, e.storage_path, e.captured_at into v_ev from pipeline.evidence_artifacts e where e.id = item.evidence_id and e.content_hash = item.sha256;
    if v_disp = 'ROW_VERIFIED' and v_source is null then v_disp := 'NATIVE_SOURCE_MISSING'; end if;
    if v_disp = 'ROW_VERIFIED' and v_ev.id is null then v_disp := 'RETAINED_HASH_MISMATCH'; end if;
    if v_disp = 'LAYER4_PARTIAL_TITLE' then
      if not exists (select 1 from pipeline.layer4_review_items l where l.entity_type = 'course' and l.entity_id = item.course_id
                       and l.field_code = 'official_course_link' and l.status = 'pending') then
        insert into pipeline.layer4_review_items(entity_type, entity_id, field_code, evidence_id, before_value, proposed_value, layer2_state, layer3_state, status, escalation_reason, change_control_ref)
        values ('course', item.course_id, 'official_course_link', item.evidence_id, null, jsonb_build_object('url', item.url, 'basis', 'partial_title'),
                jsonb_build_object('source', 'd74_link_batch', 'state', 'partial_title'), '{}'::jsonb, 'pending',
                'the page title contains the course title but is not equal to it; a person decides whether this is the course''s official page (GOLD2)',
                'v7.2 UniFinder writers (GOLD2: a partial title goes to Layer 4)');
        v_l4 := v_l4 + 1;
      end if;
    elsif v_disp = 'ROW_VERIFIED' then
      begin
        if item.kind in ('read_page', 'no_link') then
          insert into catalogue.course_links(course_id, link_type, url, audience, label, is_primary, status, source_id, evidence_id, confidence, last_verified_at, created_at, updated_at)
          values (item.course_id, 'official_course', item.url, 'international', 'Official provider course page', false, 'active', v_source, item.evidence_id, 1, now(), now(), now())
          on conflict (course_id, link_type, url) do nothing
          returning id into v_link;
          if v_link is null then
            v_disp := 'LINK_HELD';  -- the reactivation guard holds a replaced, rejected or held page, or the address is already a link
          else
            insert into pipeline.admin_control_events(area, action, target, detail)
            values ('course_links', 'official_course_link_insert', v_link::text,
                    jsonb_build_object('contract', 'pilot_write_v1', 'by', 'D74', 'method', 'row_verified', 'table', 'catalogue.course_links', 'field', 'official_course_url',
                      'write', 'insert', 'row_id', v_link, 'course_id', item.course_id, 'provider_id', p_provider, 'source_id', v_source, 'batch', v_batch,
                      'reader_job_id', item.job_id, 'kind', item.kind, 'basis', item.basis, 'quote', item.quote, 'before', null,
                      'after', jsonb_build_object('id', v_link, 'course_id', item.course_id, 'link_type', 'official_course', 'url', item.url, 'audience', 'international',
                                                  'status', 'active', 'is_primary', false, 'evidence_id', item.evidence_id, 'source_id', v_source),
                      'evidence', jsonb_build_object('id', v_ev.id, 'sha256', item.sha256, 'url', v_ev.source_url, 'storage_path', v_ev.storage_path, 'captured_at', v_ev.captured_at),
                      'decision', v_decision, 'reversible', true, 'reverse', jsonb_build_object('link_id', v_link, 'status', 'inactive')))
            returning id into strict v_receipt;
            v_disp := 'ADMITTED';
          end if;
        end if;
        -- courses.course_url: filled only when empty and not locked, from the proven link address
        if item.kind = 'course_url' or v_disp = 'ADMITTED' then
          select c.course_url into v_before from catalogue.courses c where c.id = item.course_id;
          update catalogue.courses c set course_url = item.url, updated_at = now()
           where c.id = item.course_id and nullif(btrim(coalesce(c.course_url, '')), '') is null
             and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = c.id and m.field = 'course_url');
          get diagnostics n = row_count;
          if n = 1 then
            insert into pipeline.admin_control_events(area, action, target, detail)
            values ('courses', 'pilot_write_v1', item.course_id::text,
                    jsonb_build_object('contract', 'pilot_write_v1', 'by', 'D74', 'method', 'row_verified', 'table', 'catalogue.courses', 'field', 'course_url',
                      'write', 'update', 'row_id', item.course_id, 'course_id', item.course_id, 'provider_id', p_provider, 'source_id', v_source, 'batch', v_batch,
                      'reader_job_id', item.job_id, 'kind', item.kind, 'basis', item.basis, 'quote', item.quote,
                      'before', jsonb_build_object('course_url', v_before), 'after', jsonb_build_object('course_url', item.url),
                      'evidence', jsonb_build_object('id', v_ev.id, 'sha256', item.sha256, 'url', v_ev.source_url, 'storage_path', v_ev.storage_path, 'captured_at', v_ev.captured_at),
                      'decision', v_decision, 'reversible', true, 'reverse', jsonb_build_object('course_url', v_before)))
            returning id into strict v_url_receipt;
            if item.kind = 'course_url' then v_disp := 'ADMITTED'; end if;
          elsif item.kind = 'course_url' then
            v_disp := 'FIELD_ALREADY_FILLED';
          end if;
        end if;
      exception when others then
        v_disp := 'NATIVE_ROW_REFUSED'; v_receipt := null; v_url_receipt := null;
      end;
    end if;
    if v_disp = 'ADMITTED' then v_admitted := array_append(v_admitted, item.course_id); end if;
    v_counts := jsonb_set(v_counts, array[v_disp], to_jsonb(coalesce((v_counts->>v_disp)::int, 0) + 1));
    -- row 1: the link (or the course_url of the course_url kind); row 2: the course_url a new link filled
    insert into pipeline.d74_row_dispositions(batch_id, evidence_id, row_number, course_id, quote, sha256, reason, receipt_id, proof_ok, proposed_value)
    values (v_batch, item.evidence_id, case item.kind when 'course_url' then 3 else 1 end, item.course_id, item.quote, item.sha256, v_disp,
            coalesce(v_receipt, case when item.kind = 'course_url' then v_url_receipt end),
            item.reason in ('ROW_VERIFIED', 'FIELD_ALREADY_FILLED'),
            jsonb_build_object('kind', item.kind, 'url', item.url, 'basis', item.basis))
    on conflict do nothing;
    if v_url_receipt is not null and item.kind <> 'course_url' then
      insert into pipeline.d74_row_dispositions(batch_id, evidence_id, row_number, course_id, quote, sha256, reason, receipt_id, proof_ok, proposed_value)
      values (v_batch, item.evidence_id, 2, item.course_id, item.quote, item.sha256, 'ADMITTED', v_url_receipt, true,
              jsonb_build_object('kind', 'course_url', 'url', item.url, 'basis', item.basis))
      on conflict do nothing;
    end if;
  end loop;
  -- each batch with no receipt is done; the rest wait for their read-back
  update pipeline.d74_field_batches b set state = case when exists (select 1 from pipeline.d74_row_dispositions d where d.batch_id = b.id and d.receipt_id is not null)
                                                       then 'awaiting_readback' else 'done' end,
         completed_at = case when exists (select 1 from pipeline.d74_row_dispositions d where d.batch_id = b.id and d.receipt_id is not null) then null else now() end
   where b.id in (select (x.value #>> '{}')::uuid from jsonb_each(v_batches) x);
  if cardinality(v_admitted) > 0 then
    perform security.gdam_publish_v1(array(select distinct c from unnest(v_admitted) c), 'courses', 'links');
  end if;
  return jsonb_build_object('state', 'done', 'provider_id', p_provider, 'reasons', v_counts, 'layer4', v_l4,
                            'admitted', coalesce((v_counts->>'ADMITTED')::int, 0),
                            'batch_ids', coalesce((select jsonb_agg(x.value) from jsonb_each(v_batches) x), '[]'::jsonb));
end $function$;
comment on function security.d74_link_batch_v1(uuid, integer, integer) is
  'v7.2 UniFinder writers: the one writer of official course links (catalogue.course_links official_course) and an empty courses.course_url, from proven own pages, with pilot_write_v1 receipts and D74 dispositions (field official_link) read back by the write validator. Never takes a link back.';

-- 4. the run: read-backs first, then the universities with work (refused D74 pages first)
CREATE OR REPLACE FUNCTION security.d74_links_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_year integer := security.d74_reporting_year_v1();
  v_started timestamptz := clock_timestamp();
  v_cutoff timestamptz := clock_timestamp() + make_interval(secs => security.pipeline_num_v1('d74.link_tick_seconds', 25));
  v_countries text[] := array(select jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'd74.countries'), '[]'::jsonb)));
  v_qualified text; w record; v_checked jsonb := '[]'::jsonb; v_runs jsonb := '[]'::jsonb; r jsonb;
begin
  if security.pipeline_num_v1('d74.link_enabled', 1) <> 1 then return jsonb_build_object('skipped', 'd74.link_enabled is 0'); end if;
  if not pg_try_advisory_xact_lock(hashtext('d74-official-links-tick')) then return jsonb_build_object('busy', true); end if;
  select q.validator_md5 into v_qualified from pipeline.pilot_write_validator_qualifications q where q.verdict = 'pass' order by q.id desc limit 1;
  if v_qualified is distinct from security.pilot_write_validator_md5_v1() then
    return jsonb_build_object('status', 'held', 'reason', 'VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  for w in select b.id from pipeline.d74_field_batches b where b.field = 'official_link' and b.state = 'awaiting_readback'
            order by b.last_readback_at nulls first, b.created_at limit security.pipeline_num_v1('d74.link_readback_batches', 4)::integer loop
    exit when clock_timestamp() >= v_cutoff;
    v_checked := v_checked || jsonb_build_array(security.d74_validate_pending_v1(w.id, security.pipeline_num_v1('d74.link_readbacks_per_batch', 60)::integer));
  end loop;
  perform set_config('cf.d74_link_deadline', v_cutoff::text, true);
  for w in
    with refused as (
      select b.provider_id, count(distinct d.course_id) n
        from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
       where d.reason = 'OFFICIAL_COURSE_BINDING_MISSING' and b.field <> 'official_link'
         and b.created_at >= now() - make_interval(days => security.pipeline_num_v1('d74.link_refusal_lookback_days', 7)::integer)
       group by b.provider_id),
    last_run as (
      select b.provider_id, max(b.created_at) at from pipeline.d74_field_batches b where b.field = 'official_link' and b.reporting_year = v_year group by b.provider_id),
    gaps as (
      select c.provider_id from catalogue.courses c
       where c.lifecycle_status = 'active'
         and (nullif(btrim(coalesce(c.course_url, '')), '') is null
              or not exists (select 1 from catalogue.course_links l where l.course_id = c.id and l.link_type = 'official_course' and l.status = 'active'))
       group by c.provider_id),
    p as (
      select pr.id, coalesce(rf.n, 0) refused, lr.at last_run
        from catalogue.providers pr join ref.countries k on k.id = pr.country_id and k.iso_alpha2 = any (v_countries)
        left join refused rf on rf.provider_id = pr.id
        left join last_run lr on lr.provider_id = pr.id
       where pr.lifecycle_status = 'active' and (pr.id in (select g.provider_id from gaps g) or rf.n > 0) and security.engine_pick_ok_v1(pr.id))
    select p.id from p
     order by (p.last_run is null or p.last_run < now() - make_interval(hours => security.pipeline_num_v1('d74.link_retry_hours', 24)::integer)) desc,
              (p.refused > 0) desc, p.last_run nulls first, p.refused desc, p.id
     limit security.pipeline_num_v1('d74.link_providers_per_tick', 6)::integer
  loop
    exit when clock_timestamp() >= v_cutoff;
    r := security.d74_link_batch_v1(w.id, v_year, security.pipeline_num_v1('d74.link_rows_per_batch', 100)::integer);
    v_runs := v_runs || jsonb_build_array(r);
  end loop;
  perform security.d74_write_run_record_v1('d74-official-links', v_started, v_runs);
  return jsonb_build_object('runs', v_runs, 'checked', v_checked);
end $function$;
comment on function security.d74_links_tick_v1() is
  'v7.2 UniFinder writers: rollup target d74-official-links: reads back written link batches, then runs the official link writer for the universities with work (refused D74 pages first).';

-- G1: a catalogued rollup target (no cron job)
insert into pipeline.rollup_targets(target_code, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, note, max_age)
values ('d74-official-links', 'select security.d74_links_tick_v1()', md5('select security.d74_links_tick_v1()'), '4-59/5 * * * *', 'A', 6, true, 'live', 30000,
        'v7.2 UniFinder writers (Platform Admin approval 11 Dec 2026 07:15): the one official link writer (links and empty course_url from proven own pages); replaces official-link-admit and course-url-fill.', '01:00:00')
on conflict (target_code) do nothing;
insert into pipeline.automation_catalogue(jobname, area, sort, label, description, control_rank, batch_editable)
values ('d74-official-links', 'Admission', 28, 'Official link writer (D74)',
        'Proves each course''s own page on its stored copy (CRICOS, then the university''s course code, then the exact title; a partial title goes to Layer 4), refuses search, not-found, old-year, query and non-course pages, and writes the official course link and an empty course_url with receipts read back by the write validator. Refused D74 pages first.', 6, true)
on conflict (jobname) do nothing;

-- 5. the old writers switched off in the same change (housekeeping)
update pipeline.rollup_targets set enabled = false, updated_at = now(),
       note = note || ' | switched off by v7.2 UniFinder writers (11 Dec 2026): replaced by d74-official-links (security.d74_links_tick_v1)'
 where target_code = 'official-link-admit' and enabled;
update pipeline.component_register set status = 'retiring', replaced_by = 'security.d74_link_batch_v1 (rollup target d74-official-links; v7.2 UniFinder writers)',
       retire_after = (now() at time zone 'Australia/Melbourne')::date + security.pipeline_num_v1('hygiene.retire_after_days', 14)::integer,
       note = coalesce(note || ' | ', '') || 'v7.2 UniFinder writers 11 Dec 2026: switched off; replaced by the D74 official link writer', updated_at = now()
 where name in ('security.official_link_admit_v1', 'security.feed_link_admit_v1', 'security.course_url_fill_v1', 'official-link-admit', 'course-url-fill')
   and status <> 'retired';
update pipeline.platform_toolset_settings set help = help || ' Retiring (v7.2 UniFinder writers, 11 Dec 2026): the D74 official link writer (d74.link_enabled) fills course_url from proven pages and never takes one back; keep this at 0.',
       updated_at = now()
 where toolset_key = 'pipeline' and key = 'course_url.fill_enabled' and position('Retiring (v7.2' in help) = 0;

do $chk$
begin
  if (select enabled from pipeline.rollup_targets where target_code = 'd74-official-links') is distinct from true then
    raise exception 'v7.2 link writer: rollup target d74-official-links is not live';
  end if;
  if exists (select 1 from pipeline.rollup_targets where target_code = 'official-link-admit' and enabled) then
    raise exception 'v7.2 link writer: official-link-admit is still on';
  end if;
  if (select (value #>> '{}')::numeric from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'course_url.fill_enabled') <> 0 then
    raise exception 'v7.2 link writer: the course_url fill is on';
  end if;
end $chk$;
