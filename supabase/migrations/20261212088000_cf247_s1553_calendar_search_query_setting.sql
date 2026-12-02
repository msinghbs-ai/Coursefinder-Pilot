-- CF-247 s1553 (S1-Build, 3 Dec 2026; Platform Admin 08:44: calendar search yield 5 of 40, tighten the query as runtime configuration).
-- Replaces: public.svc_provider_facts_search_next (in-place edit of the s1550 query line; live md5 before 4431a830e327c66a5a4ac50a8f39523b).
-- Retires: the calendar search wording written in the function (it is now the setting central.calendar_search_query).
--
-- Applied live first on 3 Dec 2026 09:05 AEDT by direct SQL (Platform Admin allowed; logged in admin_control_events, target
-- pipeline.central.calendar_search_query; function md5 after 26fd25dddaa6c8f3bfa948564a279a47). This migration commits the same change so the
-- repository matches the live system: it is a no-op where the live function already reads the setting.
-- The query wording is the setting central.calendar_search_query; {year} is the next Melbourne year and {domain} the university's own host.
-- Value: ("academic calendar {year}" OR "key dates {year}") site:{domain}.

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, unit, sort, section, used_by, reason)
values ('pipeline', 'central.calendar_search_query', 'Calendar search: query wording',
        'The web search a university''s calendar is looked for with. {year} is the next Melbourne year and {domain} the university''s own website host.',
        'text', to_jsonb('("academic calendar {year}" OR "key dates {year}") site:{domain}'::text), 'text', 3470, 'Provider facts', 'public.svc_provider_facts_search_next (s1553)',
        'CF-247 s1553 (Platform Admin 3 Dec 2026 08:44): calendar search yield 5 of 40; tighten to the university''s own domain plus "academic calendar <year>" or "key dates <year>"')
on conflict do nothing;

do $ed$
declare d text := pg_get_functiondef('public.svc_provider_facts_search_next(integer)'::regprocedure);
        o text := $o$else 'academic calendar key dates ' || (extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1)::text || ' site:' || p.search_domain end  -- s1550: the next Melbourne year$o$;
        n text := $n$else replace(replace(coalesce(security.toolset_setting('pipeline', 'central.calendar_search_query') #>> '{}', 'academic calendar key dates {year} site:{domain}'),
                                 '{year}', (extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1)::text), '{domain}', p.search_domain) end  -- s1553: wording from setting central.calendar_search_query; {year} is the next Melbourne year$n$;
begin
  if position('central.calendar_search_query' in d) > 0 then
    if md5(d) <> '26fd25dddaa6c8f3bfa948564a279a47' then raise exception 's1553: the function reads the setting but is not the expected definition'; end if;
    return;  -- already live (applied 3 Dec 09:05 by direct SQL)
  end if;
  if md5(d) <> '4431a830e327c66a5a4ac50a8f39523b' then raise exception 's1553 pre-check: svc_provider_facts_search_next is not the expected definition'; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1553: fragment does not occur exactly once'; end if;
  execute replace(d, o, n);
end $ed$;

do $post$
begin
  if md5(pg_get_functiondef('public.svc_provider_facts_search_next(integer)'::regprocedure)) <> '26fd25dddaa6c8f3bfa948564a279a47' then
    raise exception 's1553 post-check: svc_provider_facts_search_next is not the committed definition';
  end if;
  if (select value #>> '{}' from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'central.calendar_search_query') is null then
    raise exception 's1553 post-check: the query setting is missing';
  end if;
end $post$;
