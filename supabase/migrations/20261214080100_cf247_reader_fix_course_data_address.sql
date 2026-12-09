-- CF-247 reader fix, part (b): a university's own course data address as the course's page.
-- Approval (RULE 0.1): approved by name, in writing, by the Platform Admin on 10 Dec 2026 06:00 AEDT: "Reader: space-separated fee amounts and a
--   university's own course data address" (both parts).
-- Some universities draw the international course page in the browser and serve the same course data from their own host at a plain data address
--   (a path that carries a year, the audience, a campus segment and the last path segment of the official course link). D74 binds a stored page
--   to its course only when its address is the official course link (or its declared query view), so readings from the data address are refused
--   OFFICIAL_COURSE_BINDING_MISSING.
-- Design (configuration decides; no address, host, year or word is written here):
--   - A university's mapping may declare page_view {"type": "data_path", "template": "/<segments>"}: a path on the same host as the official link,
--     with {slug} once (the official link's last path segment, after the reader rule all.path_year_segment sets a year segment aside), and {year}
--     (four digits) and {any} (one path segment, or part of one) as needed. Literal text is letters, digits, ".", "_", "~" and "-".
--   - security.page_view_data_path_rx_v1(template, slug): the anchored pattern a template gives for one slug; null when the template is not valid.
--   - security.d74_same_course_page_v2(provider, link, source): v1's test unchanged (the same page, or its declared query view; the path is never
--     loosened), or: the source is on the provider's own host and the link's host, and its path matches a data_path template of the provider's
--     active, qualified or module-active mapping versions (the same versions v1 reads for page_view query), built from the link's slug.
--   - security.d74_course_pages_v1 and security.course_page_refind_v1 call v2 (one exact replacement each). v1 has no caller left and is marked
--     retiring (replaced by v2); it is dropped later by a paste file.
--   - security.uni_adapter_mapping_check_v1 accepts page_view type data_path and refuses a data_path without a valid template.
--   - The fields reader (ondemand.ts internationalView) takes a page at the declared data address as the international view (with the mapping's
--     marker when it names one); its year still comes from year_context and the patterns.
-- Replaces: security.d74_course_pages_v1 (pg_get_functiondef md5 29ebb20026bd33c1cc84de318f8c6050), security.course_page_refind_v1
--   (895126ad22ab105cbb88707d6445b140), security.uni_adapter_mapping_check_v1 (4db28e5899fbd98a4fe0857827a63db3): exact replacements;
--   security.d74_same_course_page_v1 (88bce0244521bd1c40498de039127594) by security.d74_same_course_page_v2.
-- Retires: security.d74_same_course_page_v1 (marked retiring in pipeline.component_register, replaced by security.d74_same_course_page_v2).
-- Guards: each live body is md5-checked first and each edit point must be found exactly once; behaviour is read back. G1: no job. G2: no
--   operational value. G3: no consumer object. No spend. No catalogue value. Nothing is dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $pre$ begin
  if md5(pg_get_functiondef('security.d74_same_course_page_v1(uuid,text,text)'::regprocedure)) <> '88bce0244521bd1c40498de039127594' then
    raise exception 'reader fix (b) pre-check: security.d74_same_course_page_v1 is not the expected live body';
  end if;
  if md5(pg_get_functiondef('security.d74_course_pages_v1(uuid,uuid)'::regprocedure)) <> '29ebb20026bd33c1cc84de318f8c6050' then
    raise exception 'reader fix (b) pre-check: security.d74_course_pages_v1 is not the expected live body';
  end if;
  if md5(pg_get_functiondef('security.course_page_refind_v1(uuid,text,boolean,text)'::regprocedure)) <> '895126ad22ab105cbb88707d6445b140' then
    raise exception 'reader fix (b) pre-check: security.course_page_refind_v1 is not the expected live body';
  end if;
  if md5(pg_get_functiondef('security.uni_adapter_mapping_check_v1(jsonb)'::regprocedure)) <> '4db28e5899fbd98a4fe0857827a63db3' then
    raise exception 'reader fix (b) pre-check: security.uni_adapter_mapping_check_v1 is not the expected live body';
  end if;
  if to_regprocedure('security.d74_same_course_page_v2(uuid,text,text)') is not null then
    raise exception 'reader fix (b) pre-check: security.d74_same_course_page_v2 already exists';
  end if;
end $pre$;

-- the anchored path pattern a data_path template gives for one slug; null when the template is not valid
create or replace function security.page_view_data_path_rx_v1(p_template text, p_slug text) returns text
language sql immutable set search_path to ''
as $function$
  select case
    when p_template is null or length(p_template) > 300  -- fixed: template length
      or p_template !~ '^(/([A-Za-z0-9._~-]|\{(year|any|slug)\})+)+/?$'
      or (length(p_template) - length(replace(p_template, '{slug}', ''))) / length('{slug}') <> 1
      or coalesce(p_slug, '') = '' or p_slug ~ '/'
      then null
    else '^' || replace(replace(replace(
           regexp_replace(regexp_replace(lower(p_template), '/+$', ''), '([.^$*+?()\[\]{}|\\])', '\\\1', 'g'),
           '\{year\}', '[0-9]{4}'), '\{any\}', '[^/]+'),
           '\{slug\}', regexp_replace(lower(p_slug), '([.^$*+?()\[\]{}|\\])', '\\\1', 'g')) || '$'
  end
$function$;
-- a pure function with the same default access as security.pattern_year_anchored_v1, because security.uni_adapter_mapping_check_v1 (not a
-- definer function) calls it
comment on function security.page_view_data_path_rx_v1(text, text) is
  'CF-247 reader fix (b), Platform Admin approval 10 Dec 2026 06:00 AEDT: the anchored, lower-case path pattern of a mapping page_view data_path template for one course slug ({year} four digits, {any} one path segment or part of one, {slug} once). Null when the template is not a valid path template or the slug is empty.';

create or replace function security.d74_same_course_page_v2(p_provider uuid, p_link text, p_source text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1754: the same official course page, or its declared international view; the path is never loosened
  -- reader fix (b), Platform Admin approval 10 Dec 2026 06:00 AEDT: or the university's own course data address its mapping declares
  -- (page_view data_path): the same own host as the link, and a path that matches the template built from the link's last path segment
  with views as (
    select v.mapping#>>'{page_view,type}' t, v.mapping#>>'{page_view,query}' q, v.mapping#>>'{page_view,template}' tpl
      from pipeline.uni_adapter_mapping_versions v
     where v.provider_id = p_provider and v.mapping#>>'{page_view,type}' in ('query', 'data_path')
       and (v.state in ('active', 'qualified')
            or exists (select 1 from pipeline.mapping_module_state s where s.provider_id = v.provider_id and s.active_version = v.version))
  ), drops as (
    select coalesce(array_agg(distinct lower(btrim(ltrim(views.q, '?')))), '{}'::text[]) d
      from views where views.t = 'query' and nullif(btrim(views.q), '') is not null
  ), yr as (
    -- s1814 (item 13): the reader rule all.path_year_segment (exact, or ignored for a year-at-a-time handbook)
    select coalesce(security.reader_rule_v1(p_provider, 'all', 'path_year_segment', to_jsonb('exact'::text)) #>> '{}', 'exact') y
  ), canon as (
    select x.which,
           (select case when yr.y = 'ignored' then regexp_replace(b.p, '/20[0-9]{2}$', '') else b.p end  -- fixed: a year path segment is four digits
              from yr, (select regexp_replace(regexp_replace(lower(split_part(split_part(x.u, '#', 1), '?', 1)), '^https?://(www[.])?', 'https://'), '/+$', '') p) b) path,
           coalesce((select string_agg(lower(q), '&' order by lower(q)) from unnest(string_to_array(split_part(split_part(x.u, '#', 1), '?', 2), '&')) q
                      where q <> '' and (x.which = 'link' or lower(q) <> all (select x from drops, unnest(drops.d) x))), '') query,
           lower(regexp_replace(coalesce(substring(x.u from '^https?://([^/?#:]+)'), ''), '^www[.]', '', 'i')) host,
           regexp_replace(lower(coalesce(substring(split_part(x.u, '#', 1) from '^https?://[^/?#]+(/[^?#]*)'), '')), '/+$', '') upath
      from (values ('link', p_link), ('source', p_source)) x(which, u)
  ), slug as (
    select substring((select case when yr.y = 'ignored' then regexp_replace(c.upath, '/20[0-9]{2}$', '') else c.upath end from yr)  -- fixed: a year path segment is four digits
                     from '/([^/]+)$') s
      from canon c where c.which = 'link'
  )
  select p_link = p_source
      or (p_link is not null and p_source is not null
          and (select path from canon where which = 'link') = (select path from canon where which = 'source')
          and (select query from canon where which = 'link') = (select query from canon where which = 'source'))
      or (p_link is not null and p_source is not null
          and (select host from canon where which = 'link') <> ''
          and (select host from canon where which = 'link') = (select host from canon where which = 'source')
          and security.provider_page_host_v1(p_provider, p_source) = 'own'
          and exists (select 1 from views, slug
                       where views.t = 'data_path'
                         and (select upath from canon where which = 'source') ~ security.page_view_data_path_rx_v1(views.tpl, slug.s)))
$function$;
revoke all on function security.d74_same_course_page_v2(uuid, text, text) from public, anon, authenticated, service_role;
comment on function security.d74_same_course_page_v2(uuid, text, text) is
  'CF-247 reader fix (b), Platform Admin approval 10 Dec 2026 06:00 AEDT: v1 (the same official course page, or its declared query view; reader rule all.path_year_segment), or the course data address the provider''s active, qualified or module-active mapping declares (page_view data_path) on the link''s own host, built from the link''s last path segment.';

-- callers move to v2 and the mapping check accepts data_path (exact replacements, each found once)
do $edit$
declare
  e record; v_def text;
begin
  for e in select * from (values
    ('security.d74_course_pages_v1(uuid,uuid)',
      $o$security.d74_same_course_page_v1(p_provider,l.url,e.source_url)$o$,
      $n$security.d74_same_course_page_v2(p_provider,l.url,e.source_url)$n$),
    ('security.course_page_refind_v1(uuid,text,boolean,text)',
      $o$security.d74_same_course_page_v1(v_pid, g.url, v_best->>'url')$o$,
      $n$security.d74_same_course_page_v2(v_pid, g.url, v_best->>'url')$n$),
    ('security.uni_adapter_mapping_check_v1(jsonb)',
      $o$  if coalesce(p->'page_view'->>'type', '') not in ('none', 'intl_url', 'query', 'cookie', 'local_storage', 'click', 'not_found') then v_err := v_err || 'page_view.type'::text; end if;
$o$,
      $n$  if coalesce(p->'page_view'->>'type', '') not in ('none', 'intl_url', 'query', 'cookie', 'local_storage', 'click', 'not_found', 'data_path') then v_err := v_err || 'page_view.type'::text; end if;
  -- reader fix (b), Platform Admin approval 10 Dec 2026 06:00 AEDT: the university's own course data address, a path template with {slug} once
  if p->'page_view'->>'type' = 'data_path' and security.page_view_data_path_rx_v1(p->'page_view'->>'template', 'slug') is null then
    v_err := v_err || 'page_view.template is a path from / with {slug} once, and {year} or {any} as needed (letters, digits, . _ ~ -)'::text;
  end if;
$n$)
  ) x(sig, old_text, new_text)
  loop
    v_def := pg_get_functiondef(e.sig::regprocedure);
    if (length(v_def) - length(replace(v_def, e.old_text, ''))) / length(e.old_text) <> 1 then
      raise exception 'reader fix (b): the edit point of % is not found exactly once', e.sig;
    end if;
    execute replace(v_def, e.old_text, e.new_text);
    if position(e.new_text in pg_get_functiondef(e.sig::regprocedure)) = 0 then
      raise exception 'reader fix (b): edit not applied to %', e.sig;
    end if;
  end loop;
end $edit$;

-- the reader rule key that v1 read is read by v2 now
update pipeline.reader_rule_keys set used_by = 'security.d74_same_course_page_v2'
 where field = 'all' and rule_key = 'path_year_segment' and used_by = 'security.d74_same_course_page_v1';

-- read back
do $post$
declare
  t constant text := '/data/{year}/intl/{any}/{slug}';  -- a test template (not any university's)
  bad text[]; n int;
begin
  -- the pattern: a matching path, another year, another slug, another segment count, an invalid template
  if not ('/data/1234/intl/bu/a-course' ~ security.page_view_data_path_rx_v1(t, 'a-course'))
     or '/data/12/intl/bu/a-course' ~ security.page_view_data_path_rx_v1(t, 'a-course')
     or '/data/1234/intl/bu/b-course' ~ security.page_view_data_path_rx_v1(t, 'a-course')
     or '/data/1234/intl/a-course' ~ security.page_view_data_path_rx_v1(t, 'a-course')
     or security.page_view_data_path_rx_v1('/data/{year}', 'a') is not null
     or security.page_view_data_path_rx_v1('/data/{slug}/{slug}', 'a') is not null
     or security.page_view_data_path_rx_v1('data/{slug}', 'a') is not null
     or security.page_view_data_path_rx_v1('/data/(x)/{slug}', 'a') is not null
     or security.page_view_data_path_rx_v1('/data/{slug}.json', 'a.b') <> '^/data/a\.b\.json$' then
    raise exception 'reader fix (b) post-check: the data path pattern is not as designed';
  end if;
  -- the mapping check: data_path with a valid template passes the page_view test, without or with a bad template it is refused
  bad := array(select jsonb_array_elements_text(security.uni_adapter_mapping_check_v1(jsonb_build_object('page_view', jsonb_build_object('type', 'data_path', 'template', t)))->'errors'));
  if 'page_view.type' = any (bad) or exists (select 1 from unnest(bad) b where b like 'page_view.template%') then
    raise exception 'reader fix (b) post-check: the mapping check refuses a valid data_path (%)', bad;
  end if;
  bad := array(select jsonb_array_elements_text(security.uni_adapter_mapping_check_v1('{"page_view": {"type": "data_path"}}'::jsonb)->'errors'));
  if not exists (select 1 from unnest(bad) b where b like 'page_view.template%') then
    raise exception 'reader fix (b) post-check: the mapping check accepts a data_path without a template';
  end if;
  -- v2 gives v1's answer wherever no data_path is declared: every active official link against its own address and against the evidence of
  -- each bound page of the same provider (a sample of the live pairs)
  select count(*) into n from (
    select l.url link, e.source_url src, c.provider_id p
      from catalogue.course_links l
      join catalogue.courses c on c.id = l.course_id
      join pipeline.evidence_artifacts e on e.id = l.evidence_id
     where l.status = 'active' and l.link_type in ('official_course', 'official')
       and not exists (select 1 from pipeline.uni_adapter_mapping_versions v where v.provider_id = c.provider_id and v.mapping#>>'{page_view,type}' = 'data_path')
     limit 2000  -- fixed: read-back sample size
  ) s
  where security.d74_same_course_page_v1(s.p, s.link, s.src) is distinct from security.d74_same_course_page_v2(s.p, s.link, s.src)
     or coalesce(security.d74_same_course_page_v2(s.p, s.link, s.link), false) is distinct from true;
  if n > 0 then raise exception 'reader fix (b) post-check: v2 differs from v1 on % live pair(s) with no data_path declared', n; end if;
  if position('d74_same_course_page_v1' in (select prosrc from pg_proc where oid = 'security.d74_course_pages_v1(uuid,uuid)'::regprocedure)) > 0
     or position('d74_same_course_page_v1' in (select prosrc from pg_proc where oid = 'security.course_page_refind_v1(uuid,text,boolean,text)'::regprocedure)) > 0 then
    raise exception 'reader fix (b) post-check: a caller still reads v1';
  end if;
end $post$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('function', 'security.d74_same_course_page_v2(uuid,text,text)', 'L4 admit', 'Admission',
   'D74 binding: the same official course page, its declared query view, or the course data address the mapping declares (page_view data_path)',
   'active', '20261214080100', 'Reader fix (b), Platform Admin approval 10 Dec 2026 06:00 AEDT'),
  ('function', 'security.page_view_data_path_rx_v1(text,text)', 'L4 admit', 'Admission',
   'The path pattern of a mapping page_view data_path template for one course slug', 'active', '20261214080100',
   'Reader fix (b), Platform Admin approval 10 Dec 2026 06:00 AEDT')
on conflict (kind, name) do update set purpose = excluded.purpose, status = excluded.status, note = excluded.note, updated_at = now();
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaced_by, introduced_in, retire_after, note)
values ('function', 'security.d74_same_course_page_v1(uuid,text,text)', 'L4 admit', 'Admission',
        'D74 binding: the same official course page or its declared query view', 'retiring', 'security.d74_same_course_page_v2(uuid,text,text)',
        '20261214080100 (marked retiring)', current_date + 14,
        'Reader fix (b): no caller after d74_course_pages_v1 and course_page_refind_v1 moved to v2; dropped later by a paste file')
on conflict (kind, name) do update set status = 'retiring', replaced_by = excluded.replaced_by, retire_after = excluded.retire_after,
  note = excluded.note, updated_at = now();
