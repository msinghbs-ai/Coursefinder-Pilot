-- CF-247 v7.2 close, item 7: where the engine picks "the newest copy" of a course page, it picks the newest copy of the type the reader needs, holding the
-- declared international view.
-- Approval (RULE 0.1): "v7.2 close: reader gaps and self-recovery", approved by name, in writing, by the Platform Admin on 10 Dec 2026 07:52 AEDT
--   ("build today").
-- The picks took the newest stored copy of any evidence type: an extraction input (JSON), a scholarship page, a text extract, or the domestic copy of a page
--   whose international view the university's mapping declares. The fields reader was then sent, or a binding was judged against, a copy it cannot use.
-- Design:
--   - Settings (G2, Settings › Pipeline settings › Stored copies): pages.course_copy_types and pages.course_copy_mimes, the evidence types and media types
--     the course page readers (page_text_v1, fields_v1) read; today's values: source_snapshot, text/html.
--   - security.page_view_declared_v1(provider, address): the address carries the university's declared international view (every pair of a page_view
--     query, or a page_view data_path template), from its active, qualified or module-active mapping versions.
--   - security.page_copy_rank_v1(provider, evidence): 0 best. 0 or 2 by type (a readable course page copy, or not), plus 0 or 1 by view (the copy holds the
--     international view: its fields_v1 reading of the same bytes says so, or its address carries the declared view).
--   - security.course_page_key_v1(provider, address): the page an address shows, with the declared view's query pairs set aside, so a page and its
--     declared international view are one page.
--   - security.course_page_refind_v1: one candidate per page (not per address), the best ranked copy first, then the newest.
--   - security.course_page_link_matches_store_v1: the newest copy of the reader's type (ranked first), not the newest of any type.
--   - security.gap_decide_v1 (in 20261214110500, with its other edits): the stored copy it reads or queues is ranked the same way.
-- Replaces: security.course_page_refind_v1 (pg_get_functiondef md5 2125f50c2aa1ccdc561eb0349be4f87c), security.course_page_link_matches_store_v1
--   (635c8b132aac80feb9017822dde7d3b5): exact edits, each found once.
-- Retires: nothing.
-- Guards: md5 pre-checks, edit points found exactly once, read-back below. G1: no job. G2: the types are settings. G3: no consumer object. No spend. No
--   catalogue value. Nothing is dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $pre$ begin
  if md5(pg_get_functiondef('security.course_page_refind_v1(uuid,text,boolean,text)'::regprocedure)) <> '2125f50c2aa1ccdc561eb0349be4f87c' then
    raise exception 'v7.2 close item 7 pre-check: security.course_page_refind_v1 is not the expected live body';
  end if;
  if md5(pg_get_functiondef('security.course_page_link_matches_store_v1(uuid,uuid)'::regprocedure)) <> '635c8b132aac80feb9017822dde7d3b5' then
    raise exception 'v7.2 close item 7 pre-check: security.course_page_link_matches_store_v1 is not the expected live body';
  end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at)
values
  ('pipeline', 'pages.course_copy_types', 'Stored copies: evidence types a course page reader reads',
   'When several stored copies of a course page exist, the copy of one of these evidence types is picked first (then the one holding the declared international view, then the newest).',
   'list', '["source_snapshot"]'::jsonb, null, null, 'types', 3730, 'CF-247 v7.2 close item 7 (today''s course page copies)', 'Stored copies',
   'security.page_copy_rank_v1 (course_page_refind_v1, course_page_link_matches_store_v1, gap_decide_v1)', now()),
  ('pipeline', 'pages.course_copy_mimes', 'Stored copies: media types a course page reader reads',
   'With the evidence types above: the media types of a stored course page copy the readers read.',
   'list', '["text/html"]'::jsonb, null, null, 'types', 3731, 'CF-247 v7.2 close item 7 (today''s course page copies)', 'Stored copies',
   'security.page_copy_rank_v1 (course_page_refind_v1, course_page_link_matches_store_v1, gap_decide_v1)', now())
on conflict (toolset_key, key) do nothing;

-- the address carries the university's declared international view
create or replace function security.page_view_declared_v1(p_provider uuid, p_url text) returns boolean
language sql stable security definer set search_path to ''
as $function$
  with v as (
    select x.mapping->'page_view' pv from pipeline.uni_adapter_mapping_versions x
     where x.provider_id = p_provider and x.mapping#>>'{page_view,type}' in ('query', 'data_path')
       and (x.state in ('active', 'qualified')
            or exists (select 1 from pipeline.mapping_module_state s where s.provider_id = x.provider_id and s.active_version = x.version))
  ), q as (
    select array(select lower(btrim(p)) from unnest(string_to_array(split_part(split_part(coalesce(p_url, ''), '#', 1), '?', 2), '&')) p where btrim(p) <> '') pairs,
           regexp_replace(lower(coalesce(substring(split_part(coalesce(p_url, ''), '#', 1) from '^https?://[^/?#]+(/[^?#]*)'), '')), '/+$', '') upath
  )
  select coalesce(p_url, '') <> '' and exists (
    select 1 from v, q
     where (v.pv->>'type' = 'query' and nullif(btrim(ltrim(btrim(v.pv->>'query'), '?')), '') is not null
            and not exists (select 1 from unnest(string_to_array(lower(btrim(ltrim(btrim(v.pv->>'query'), '?'))), '&')) d
                             where btrim(d) <> ''
                               and not exists (select 1 from unnest(q.pairs) p where p = btrim(d) or (btrim(d) ~ '=$' and p like btrim(d) || '%')))
           )
        or (v.pv->>'type' = 'data_path' and q.upath ~ '/[^/]+$'
            and q.upath ~ coalesce(security.page_view_data_path_rx_v1(v.pv->>'template', substring(q.upath from '/([^/]+)$')), '^$.')))
$function$;
revoke all on function security.page_view_declared_v1(uuid, text) from public, anon, authenticated, service_role;
comment on function security.page_view_declared_v1(uuid, text) is
  'CF-247 v7.2 close item 7: true when the address carries the provider''s declared international view: every pair of a page_view query (a pair written "name=" matches any value) or a page_view data_path template (active, qualified or module-active mapping versions).';

-- 0 is best: a readable course page copy (settings pages.course_copy_types and pages.course_copy_mimes), holding the international view
create or replace function security.page_copy_rank_v1(p_provider uuid, p_evidence uuid) returns integer
language sql stable security definer set search_path to ''
as $function$
  select case when e.id is null then 9  -- fixed: no such copy ranks last
    else (case when e.evidence_type in (select jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'pages.course_copy_types'), '[]'::jsonb)))
                    and coalesce(e.mime_type, '') in (select jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'pages.course_copy_mimes'), '[]'::jsonb)))
               then 0 else 2 end)
       + (case when exists (select 1 from pipeline.reader_job_results r
                             where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from e.content_hash
                               and r.output->'international_view' = 'true'::jsonb)
                 or security.page_view_declared_v1(p_provider, e.source_url)
               then 0 else 1 end)
    end
    from (select 1) one left join pipeline.evidence_artifacts e on e.id = p_evidence
$function$;
revoke all on function security.page_copy_rank_v1(uuid, uuid) from public, anon, authenticated, service_role;
comment on function security.page_copy_rank_v1(uuid, uuid) is
  'CF-247 v7.2 close item 7: the rank of a stored course page copy, 0 best: +0/+2 a copy of the type the readers read (settings pages.course_copy_types, pages.course_copy_mimes), +0/+1 it holds the international view (its fields_v1 reading of the same bytes says so, or its address carries the declared view).';

-- the page an address shows: the normalised address with the declared view's query pairs set aside
create or replace function security.course_page_key_v1(p_provider uuid, p_url text) returns text
language sql stable security definer set search_path to ''
as $function$
  with dq as (
    select distinct lower(btrim(x)) pair
      from pipeline.uni_adapter_mapping_versions v
      cross join lateral unnest(string_to_array(btrim(ltrim(btrim(coalesce(v.mapping#>>'{page_view,query}', '')), '?')), '&')) x
     where v.provider_id = p_provider and v.mapping#>>'{page_view,type}' = 'query' and btrim(x) <> ''
       and (v.state in ('active', 'qualified')
            or exists (select 1 from pipeline.mapping_module_state s where s.provider_id = v.provider_id and s.active_version = v.version))
  )
  select security.course_link_norm_v1(split_part(split_part(coalesce(p_url, ''), '#', 1), '?', 1)
           || coalesce('?' || nullif((select string_agg(q, '&' order by o)
                                        from unnest(string_to_array(split_part(split_part(coalesce(p_url, ''), '#', 1), '?', 2), '&')) with ordinality u(q, o)
                                       where q <> '' and not exists (select 1 from dq where dq.pair = lower(q) or (dq.pair ~ '=$' and lower(q) like dq.pair || '%'))), ''), ''))
$function$;
revoke all on function security.course_page_key_v1(uuid, text) from public, anon, authenticated, service_role;
comment on function security.course_page_key_v1(uuid, text) is
  'CF-247 v7.2 close item 7: the normalised address of the page an address shows (security.course_link_norm_v1), with the provider''s declared page_view query pairs set aside, so a page and its declared international view are one page.';

-- exact edits, each found once
do $edit$
declare e record; v_def text;
begin
  for e in select * from (values
    ('security.course_page_refind_v1(uuid,text,boolean,text)',
     $o$                                               'key', security.course_link_norm_v1(x.url), 'code_in_address', x.addr_code)$o$,
     $n$                                               'key', security.course_link_norm_v1(x.url), 'code_in_address', x.addr_code,
                                               -- v7.2 close item 7: the page the address shows, and the copy's rank (reader type, international view)
                                               'page_key', security.course_page_key_v1(v_pid, x.url), 'copy_rank', security.page_copy_rank_v1(v_pid, x.evidence_id))$n$),
    ('security.course_page_refind_v1(uuid,text,boolean,text)',
     $o$    from (select distinct on (c->>'key') c from jsonb_array_elements(v_cands) c where c->>'proof' = v_cands->0->>'proof' order by c->>'key', c->>'captured_at' desc) z;$o$,
     $n$    -- v7.2 close item 7: one per page (a page and its declared international view are one), the best ranked copy, then the newest
    from (select distinct on (c->>'page_key') c from jsonb_array_elements(v_cands) c where c->>'proof' = v_cands->0->>'proof'
           order by c->>'page_key', (c->>'copy_rank')::int, c->>'captured_at' desc) z;$n$),
    ('security.course_page_link_matches_store_v1(uuid,uuid)',
     $o$     order by e.captured_at desc nulls last, e.id limit 1)$o$,
     $n$     -- v7.2 close item 7: the newest copy of the type the readers read, holding the international view, first
     order by security.page_copy_rank_v1(p_provider, e.id), e.captured_at desc nulls last, e.id limit 1)$n$)
  ) x(sig, old_text, new_text)
  loop
    v_def := pg_get_functiondef(e.sig::regprocedure);
    if (length(v_def) - length(replace(v_def, e.old_text, ''))) / length(e.old_text) <> 1 then
      raise exception 'v7.2 close item 7: an edit point of % is not found exactly once: %', e.sig, left(e.old_text, 80);
    end if;
    execute replace(v_def, e.old_text, e.new_text);
    if position(e.new_text in pg_get_functiondef(e.sig::regprocedure)) = 0 then raise exception 'v7.2 close item 7: edit not applied to %', e.sig; end if;
  end loop;
end $edit$;

-- read back (in this transaction): a page and its declared query view are one page; the types are today's
do $post$
declare v_p uuid; v_q text; v_link text;
begin
  select v.provider_id, btrim(ltrim(btrim(v.mapping#>>'{page_view,query}'), '?')) into v_p, v_q from pipeline.uni_adapter_mapping_versions v
   where v.mapping#>>'{page_view,type}' = 'query' and v.state in ('active', 'qualified') and btrim(v.mapping#>>'{page_view,query}') ~ '^[?]?[a-z0-9_.-]+=[a-z0-9_.-]+$'
   order by v.provider_id limit 1;
  if v_p is not null then
    select l.url into v_link from catalogue.course_links l join catalogue.courses c on c.id = l.course_id
     where c.provider_id = v_p and l.status = 'active' and l.link_type = 'official_course' and l.url !~ '[?#]' limit 1;
    if v_link is not null and (security.course_page_key_v1(v_p, v_link || '?' || v_q) is distinct from security.course_page_key_v1(v_p, v_link)
                               or not security.page_view_declared_v1(v_p, v_link || '?' || v_q) or security.page_view_declared_v1(v_p, v_link)) then
      raise exception 'v7.2 close item 7 read-back: a page and its declared view are not one page';
    end if;
  end if;
  if security.page_copy_rank_v1(null, null) <> 9 then raise exception 'v7.2 close item 7 read-back: the rank of no copy'; end if;
end $post$;
