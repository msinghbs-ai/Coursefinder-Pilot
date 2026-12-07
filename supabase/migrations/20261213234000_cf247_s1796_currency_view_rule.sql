-- CF-247 s1796 (S1-Build, 7 Dec 2026; LINK-20261207-146 item 2, the currency validator's international-view rule).
--   s1790 applied a university's declared page view (page_view type click, cookie or local_storage, or a query or intl_url suffix the
--   address lacks) to every official link of the university. A mapping's page view belongs to the pages its url_pattern names (for
--   example Macquarie: the click on mq.edu.au/study/find-a-course course pages), so links of another kind (Macquarie, UNSW and ANU
--   handbook pages) carried LINK_NOT_INTERNATIONAL wrongly: 233 at Macquarie.
--   Now the declared-view rules apply only to a link that matches the mapping's url_pattern ({year} read as the reporting year), or to every
--   link when the mapping names no pattern. The evidence rules (the stored page read as the local view; the stored text lacks the marker)
--   are unchanged. Notes that no longer apply close at the next validator run (passed): after deploy S1-Build runs the validator for the
--   universities whose open LINK_NOT_INTERNATIONAL notes came from the declared view.
-- Replaces: security.currency_validate_v1 (a9938d2f…, s1790), four exact replacements.
-- Retires: nothing.
-- One function replaced. No table, setting, job or consumer API change (G3). Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.currency_validate_v1(uuid,text)'::regprocedure)) not like 'a9938d2f%' then raise exception 's1796 pre-check: currency validate'; end if;
end $pre$;

do $validate$
declare
  d text := pg_get_functiondef('security.currency_validate_v1(uuid,text)'::regprocedure);
  o1 text := $o$    select a.provider_id, v.mapping->'page_view' pv
      from pipeline.uni_adapters a join pipeline.uni_adapter_mapping_versions v on v.provider_id = a.provider_id and v.version = a.mapping_version$o$;
  n1 text := $n$    select a.provider_id, v.mapping->'page_view' pv, nullif(btrim(coalesce(v.mapping->>'url_pattern', '')), '') pat
      from pipeline.uni_adapters a join pipeline.uni_adapter_mapping_versions v on v.provider_id = a.provider_id and v.version = a.mapping_version$n$;
  o2 text := $o$    select lk.course_id, lk.provider_id, lk.url, mp.pv,$o$;
  n2 text := $n$    select lk.course_id, lk.provider_id, lk.url, mp.pv,
           -- s1796: the declared page view belongs to the pages the mapping's url_pattern names ({year} is the reporting year)
           case when mp.pat is null then true
                when security.pg_regex_valid_v1(replace(mp.pat, '{year}', v_rep::text)) then lk.url ~* replace(mp.pat, '{year}', v_rep::text)
                else false end on_pattern,$n$;
  o3 text := $o$             when ev.pv->>'type' in ('cookie', 'click', 'local_storage') then 'view_needs_choice'$o$;
  n3 text := $n$             when ev.pv->>'type' in ('cookie', 'click', 'local_storage') and ev.on_pattern then 'view_needs_choice'$n$;
  o4 text := $o$             when ev.pv->>'type' = 'query' and nullif(btrim(ltrim(ev.pv->>'query', '?')), '') is not null$o$;
  n4 text := $n$             when ev.pv->>'type' = 'query' and ev.on_pattern and nullif(btrim(ltrim(ev.pv->>'query', '?')), '') is not null$n$;
  o5 text := $o$             when ev.pv->>'type' = 'intl_url' and nullif(btrim(ev.pv->>'suffix'), '') is not null$o$;
  n5 text := $n$             when ev.pv->>'type' = 'intl_url' and ev.on_pattern and nullif(btrim(ev.pv->>'suffix'), '') is not null$n$;
  o6 text := $o$    select ev.course_id, ev.provider_id, ev.url, ev.eid, ev.pv->>'type' pv_type,$o$;
  n6 text := $n$    select ev.course_id, ev.provider_id, ev.url, ev.eid, ev.pv->>'type' pv_type, ev.on_pattern,$n$;
begin
  if (length(d) - length(replace(d, o1, ''))) / length(o1) <> 1 then raise exception 's1796: the mapping read is not the expected one'; end if;
  if (length(d) - length(replace(d, o2, ''))) / length(o2) <> 1 then raise exception 's1796: the evidence read is not the expected one'; end if;
  if (length(d) - length(replace(d, o3, ''))) / length(o3) <> 1 then raise exception 's1796: the choice rule is not the expected one'; end if;
  if (length(d) - length(replace(d, o4, ''))) / length(o4) <> 1 then raise exception 's1796: the query rule is not the expected one'; end if;
  if (length(d) - length(replace(d, o5, ''))) / length(o5) <> 1 then raise exception 's1796: the suffix rule is not the expected one'; end if;
  if (length(d) - length(replace(d, o6, ''))) / length(o6) <> 1 then raise exception 's1796: the view list is not the expected one'; end if;
  execute replace(replace(replace(replace(replace(replace(d, o1, n1), o2, n2), o3, n3), o4, n4), o5, n5), o6, n6);
end $validate$;

insert into pipeline.release_records (release, migration_version, functions)
select 's1796', '20261213234000', jsonb_object_agg(f, md5(pg_get_functiondef(f::regprocedure)))
  from unnest(array['security.currency_validate_v1(uuid,text)']) f;
