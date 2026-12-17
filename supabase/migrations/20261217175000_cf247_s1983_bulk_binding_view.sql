-- CF-247 s1983 Engine-BulkBindingView: the bulk binding check accepts the bound page in its configured international view.
-- Approved by name: Platform Admin 17 Dec 2026 15:11 AEDT (Rule 0; COORD-S1 #3421; analysis #3420 §1; P0 #3423).
-- The fault: security.bulk_admit_v1 raised BULK_NOT_BOUND_OFFICIAL_PAGE unless the evidence address equalled the bound coverage page byte for byte, so the
--   university's own international view of the same page (a configured view query) or the same page with a trailing slash was held as not bound.
-- Change (security.bulk_admit_v1 only, one guarded text edit): the check also passes when security.bulk_bound_page_v1 says the evidence address and the
--   bound coverage page (status bound, read_status read, unchanged) are the same page after two steps:
--   a. a trailing slash is folded on both sides (scheme and host compared in lower case; the path otherwise exact);
--   b. the evidence's query string is exactly the international view the university's active adapter configures (page_view type query: the declared query,
--      or, when the declared query ends with "=", that query and one value with no further parameter), or both sides carry the same query.
--   Still held: any other query (a domestic view, a different major=), a different path or host, a coverage page that is not read.
-- No catalogue value: the view comes from the active adapter (configuration). Effective at deploy; held rows are re-judged on the next bulk run.
-- Not changed: proof rules, the D74 equivalence gate, the writers, the consumer API.
-- Replaces: security.bulk_admit_v1 (live md5 2fc040c3e19eb706e9f4effe07f06c6b; one guarded text edit). New: security.bulk_bound_page_v1.
-- Retires: nothing

create or replace function security.bulk_bound_page_v1(p_provider uuid, p_bound text, p_source text)
returns boolean language sql stable security definer set search_path = '' as $f$
  with v as (  -- the active adapter's international view query (fees module first, then any active module)
    select btrim(ltrim(m.mapping#>>'{page_view,query}', '?')) q
      from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions m on (m.provider_id, m.version) = (s.provider_id, s.active_version)
     where s.provider_id = p_provider and m.mapping#>>'{page_view,type}' = 'query' and nullif(btrim(m.mapping#>>'{page_view,query}'), '') is not null
     order by (s.module = 'fees') desc, s.active_version desc limit 1
  ), u as (
    select x.which,
           lower(substring(split_part(x.u, '#', 1) from '^([a-z]+://[^/?#]+)')) || regexp_replace(coalesce(substring(split_part(split_part(x.u, '#', 1), '?', 1) from '^[a-zA-Z]+://[^/?#]+(/.*)$'), ''), '/+$', '') page,
           split_part(split_part(x.u, '#', 1), '?', 2) query
      from (values ('bound', p_bound), ('source', p_source)) x(which, u)
  )
  select p_bound is not null and p_source is not null
     and (select page from u where which = 'bound') is not null
     and (select page from u where which = 'bound') = (select page from u where which = 'source')
     and ((select query from u where which = 'bound') = (select query from u where which = 'source')
          or exists (select 1 from v where (select query from u where which = 'source') = v.q
                        or (right(v.q, 1) = '=' and (select query from u where which = 'source') like v.q || '%'
                            and substr((select query from u where which = 'source'), length(v.q) + 1) ~ '^[^&=]+$')))
$f$;
revoke all on function security.bulk_bound_page_v1(uuid, text, text) from public, anon, authenticated;
comment on function security.bulk_bound_page_v1(uuid, text, text) is 'CF-247 s1983: the evidence address is the bound coverage page after folding a trailing slash, with no query, the same query, or exactly the international view the active adapter configures (page_view query).';

do $e$
declare d text := replace(pg_get_functiondef('security.bulk_admit_v1(jsonb,text)'::regprocedure), chr(13), '');
        a_old constant text := $o$        case when not exists (select 1 from pipeline.coverage_course_pages b where b.course_id = m.course_id and b.status = 'bound' and b.read_status = 'read'
                                and b.url = m.source_url) then 'BULK_NOT_BOUND_OFFICIAL_PAGE' end,$o$;
        a_new constant text := $n$        case when not exists (select 1 from pipeline.coverage_course_pages b where b.course_id = m.course_id and b.status = 'bound' and b.read_status = 'read'
                                and (b.url = m.source_url or security.bulk_bound_page_v1(m.provider_id, b.url, m.source_url))) then 'BULK_NOT_BOUND_OFFICIAL_PAGE' end,  -- s1983$n$;
begin
  if md5(pg_get_functiondef('security.bulk_admit_v1(jsonb,text)'::regprocedure)) <> '2fc040c3e19eb706e9f4effe07f06c6b' then
    raise exception 's1983: security.bulk_admit_v1 is not the reviewed body';
  end if;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's1983: anchor not found once'; end if;
  execute replace(d, a_old, a_new);
end $e$;

do $rb$
begin
  if pg_get_functiondef('security.bulk_admit_v1(jsonb,text)'::regprocedure) !~ 'security\.bulk_bound_page_v1\(m\.provider_id, b\.url, m\.source_url\)' then raise exception 's1983 read-back'; end if;
end $rb$;
