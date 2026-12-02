-- CF-247 s1553 (S1-Build, 3 Dec 2026). The calendar search wording is a Firecrawl setting, and the live-only change of 09:05 is closed.
-- Replaces: public.svc_provider_facts_search_next (in-place edit; live md5 before 26fd25dddaa6c8f3bfa948564a279a47, read at 09:16 AEDT);
--           the pipeline setting central.calendar_search_query (marked retiring; replaced by firecrawl.calendar_search_query).
-- Retires: the calendar search wording written in the function (s1550), and pipeline.central.calendar_search_query (control class retiring).
--
-- Live-first change (Platform Admin 08:44, accepted as an emergency live change 09:18): at 09:05 AEDT the function was replaced by direct SQL so the
-- calendar search wording came from pipeline.central.calendar_search_query (md5 4431a830e327c66a5a4ac50a8f39523b → 26fd25dddaa6c8f3bfa948564a279a47;
-- logged in admin_control_events, target pipeline.central.calendar_search_query). That left a live-only drift. This migration closes it:
--   1. the wording is the Firecrawl setting calendar_search_query (Settings › Toolsets & limits › Firecrawl › Find pages, beside find_query),
--      with a label and help text, defaulting to the wording live now: ("academic calendar {year}" OR "key dates {year}") site:{domain};
--   2. the function reads that setting; the repository holds exactly what is then live (post-check compares the md5);
--   3. the pipeline setting made at 09:05 is marked retiring (nothing is deleted by a migration).
-- Rule (Platform Admin 09:18): direct SQL is for runtime settings only; any future function change goes repository first.

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, unit, sort, section, used_by, reason)
values ('firecrawl', 'calendar_search_query', 'Calendar search wording',
        'The web search a university''s academic calendar is looked for with (provider facts lane). {year} is the next Melbourne year and {domain} the university''s own website host. Change it with a reason; it is used from the next run.',
        'text',
        coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'central.calendar_search_query'),
                 to_jsonb('("academic calendar {year}" OR "key dates {year}") site:{domain}'::text)),
        'search wording', 211, 'Find pages', 'public.svc_provider_facts_search_next (s1553)',
        'CF-247 s1553: calendar search wording as a Firecrawl setting, default the wording live since 3 Dec 2026 09:05 AEDT')
on conflict do nothing;

do $ed$
declare d text := pg_get_functiondef('public.svc_provider_facts_search_next(integer)'::regprocedure); v_md5 text := md5(d);
        o_live text := $o$security.toolset_setting('pipeline', 'central.calendar_search_query')$o$;
        o_s1550 text := $o$else 'academic calendar key dates ' || (extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1)::text || ' site:' || p.search_domain end  -- s1550: the next Melbourne year$o$;
        n_s1550 text := $n$else replace(replace(coalesce(security.toolset_setting('firecrawl', 'calendar_search_query') #>> '{}', 'academic calendar key dates {year} site:{domain}'),
                                 '{year}', (extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1)::text), '{domain}', p.search_domain) end  -- s1553: wording from setting firecrawl.calendar_search_query; {year} is the next Melbourne year$n$;
begin
  if position('''firecrawl'', ''calendar_search_query''' in d) > 0 then
    return;  -- already the committed definition
  elsif v_md5 = '26fd25dddaa6c8f3bfa948564a279a47' then  -- the live-first definition of 3 Dec 09:05
    if (length(d) - length(replace(d, o_live, ''))) / length(o_live) <> 1 then raise exception 's1553: live fragment does not occur exactly once'; end if;
    if (length(d) - length(replace(d, '-- s1553: wording from setting central.calendar_search_query;', ''))) / length('-- s1553: wording from setting central.calendar_search_query;') <> 1 then
      raise exception 's1553: live comment does not occur exactly once';
    end if;
    execute replace(replace(d, o_live, $r$security.toolset_setting('firecrawl', 'calendar_search_query')$r$),
                    '-- s1553: wording from setting central.calendar_search_query;', '-- s1553: wording from setting firecrawl.calendar_search_query;');
  elsif v_md5 = '4431a830e327c66a5a4ac50a8f39523b' then  -- a database without the live-first change (the s1550 definition)
    if (length(d) - length(replace(d, o_s1550, ''))) / length(o_s1550) <> 1 then raise exception 's1553: s1550 fragment does not occur exactly once'; end if;
    execute replace(d, o_s1550, n_s1550);
  else
    raise exception 's1553 pre-check: svc_provider_facts_search_next is not an expected definition (md5 %)', v_md5;
  end if;
end $ed$;

update pipeline.platform_toolset_settings set control_class = 'retiring', updated_at = now(), used_by = 'nothing (replaced by firecrawl.calendar_search_query, s1553)',
       reason = 'CF-247 s1553: replaced by the Firecrawl setting calendar_search_query; made by direct SQL 3 Dec 2026 09:05 AEDT (live-first change, closed by s1553)'
 where toolset_key = 'pipeline' and key = 'central.calendar_search_query' and control_class is distinct from 'retiring';

do $post$
declare d text := pg_get_functiondef('public.svc_provider_facts_search_next(integer)'::regprocedure);
begin
  if position('''firecrawl'', ''calendar_search_query''' in d) = 0 or position('central.calendar_search_query''' in d) > 0 then
    raise exception 's1553 post-check: the function does not read firecrawl.calendar_search_query';
  end if;
  if md5(d) <> '178b4fdb5e3b31fb32379906ee8bdff5' then raise exception 's1553 post-check: the live definition is not the repository definition (md5 %)', md5(d); end if;
  if (select value #>> '{}' from pipeline.platform_toolset_settings where toolset_key = 'firecrawl' and key = 'calendar_search_query') is null then
    raise exception 's1553 post-check: the Firecrawl setting is missing';
  end if;
end $post$;
