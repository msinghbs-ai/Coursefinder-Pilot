-- CF-247 s1556 (S1-Build, 3 Dec 2026). Calendar search yield: one retry with the provider type's own wording, then a typed hold.
-- Replaces: public.svc_provider_facts_search_next(integer) (in-place edit; live md5 178b4fdb5e3b31fb32379906ee8bdff5, the s1553 definition);
--           public.svc_provider_facts_search_record(uuid, text, integer, jsonb, text) (in-place edit; live md5 5408b24cb9f14a12ebf0d6b0498dad2d).
-- Retires: re-searching an intake calendar that the first wording did not find (a search that finds nothing ends in a typed hold).
--
-- S1-Monitor FAIL MT-20261203-0930-calendar-yield (09:45): with the s1553 wording, 101 of 160 searches returned no source. University wording works
-- (9 of 10 universities found sources), but private VET colleges and higher education institutes mostly publish no "academic calendar" or "key dates" page.
--   1. a search that finds nothing is tried once more, on the same host, with the second wording: Firecrawl setting calendar_search_query_second
--      (default: intake dates, term dates, course start dates, important dates);
--   2. after that the search is "none" with the typed hold no_published_calendar (trigger new_season), searched again from the first wording after
--      calendar.no_published_revisit_days (pipeline setting, default 90). No page-change trigger exists for a university with no calendar page;
--   3. calendar searches are taken focus countries first (enrich.focus_countries, AU now; security.provider_in_focus_country_v1 from s1555);
--   4. catch-up: every intake calendar search that is "none" now is queued once with the second wording.
-- Spend: about one search credit each from the central share (1,500 a day). No new cron. Nothing dropped.

alter table pipeline.provider_fact_search
  add column if not exists wording_try smallint not null default 1,
  add column if not exists hold_reason text,
  add column if not exists hold_trigger text,
  add column if not exists revisit_after timestamptz;
comment on column pipeline.provider_fact_search.wording_try is 'CF-247 s1556: 1 = first wording (firecrawl.calendar_search_query), 2 = second wording (firecrawl.calendar_search_query_second).';
comment on column pipeline.provider_fact_search.hold_reason is 'CF-247 s1556: typed hold when both wordings found nothing (no_published_calendar).';
comment on column pipeline.provider_fact_search.hold_trigger is 'CF-247 s1556: what lifts the hold (new_season: searched again after calendar.no_published_revisit_days).';
comment on column pipeline.provider_fact_search.revisit_after is 'CF-247 s1556: when a held search is taken again, from the first wording.';

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, unit, sort, section, used_by, reason)
values ('firecrawl', 'calendar_search_query_second', 'Calendar search wording, second try',
        'Used once when the calendar search wording finds nothing on a university''s own website: colleges and institutes often publish intake or term dates rather than an academic calendar. {year} is the next Melbourne year and {domain} the website host. Empty turns the second try off. Change it with a reason; it is used from the next run.',
        'text', to_jsonb('("intake dates {year}" OR "term dates {year}" OR "course start dates" OR "important dates {year}") site:{domain}'::text),
        'search wording', 212, 'Find pages', 'public.svc_provider_facts_search_next, public.svc_provider_facts_search_record (s1556)',
        'CF-247 s1556: calendar search yield FAIL (S1-Monitor 09:45); second wording for colleges and institutes')
on conflict do nothing;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, unit, min_value, max_value, sort, section, used_by, reason)
values ('pipeline', 'calendar.no_published_revisit_days', 'Intake calendars: search again after "no published calendar"',
        'When both calendar search wordings find nothing on a university''s own website, the search is held as "no published calendar" and taken again from the first wording after this many days (a new season).',
        'number', to_jsonb(90), 'days', 14, 365, 1016, 'Intake dates', 'public.svc_provider_facts_search_next, public.svc_provider_facts_search_record (s1556)',
        'CF-247 s1556: typed hold instead of re-searching (S1-Monitor 09:45)')
on conflict do nothing;

create or replace function pg_temp.s1556_edit(p_fn regprocedure, p_md5 text, p_old text[], p_new text[]) returns void
language plpgsql as $fn$
declare d text := pg_get_functiondef(p_fn); i int;
begin
  if position('s1556' in d) > 0 then return; end if;  -- already the committed definition
  if md5(d) <> p_md5 then raise exception 's1556 pre-check: % is not the expected definition (md5 %)', p_fn, md5(d); end if;
  for i in 1 .. cardinality(p_old) loop
    if (length(d) - length(replace(d, p_old[i], ''))) / length(p_old[i]) <> 1 then
      raise exception 's1556: fragment % of % does not occur exactly once', i, p_fn;
    end if;
    d := replace(d, p_old[i], p_new[i]);
  end loop;
  execute d;
end $fn$;

select pg_temp.s1556_edit('public.svc_provider_facts_search_next(integer)'::regprocedure, '178b4fdb5e3b31fb32379906ee8bdff5',
  array[
    $o$and (s.state = 'queued' or (s.state = 'sent' and s.sent_at < now() - interval '20 minutes' and s.attempts < security.pipeline_num_v1('retry.provider_facts_attempts', 3)))$o$,
    $o$order by (s.kind <> 'fee_schedule'), s.queued_at, s.provider_id limit$o$,
    $o$update pipeline.provider_fact_search s set state = 'sent', sent_at = now(), attempts = s.attempts + 1,$o$,
    $o$else replace(replace(coalesce(security.toolset_setting('firecrawl', 'calendar_search_query') #>> '{}', 'academic calendar key dates {year} site:{domain}'),$o$
  ],
  array[
    $n$and (s.state = 'queued' or (s.state = 'sent' and s.sent_at < now() - interval '20 minutes' and s.attempts < security.pipeline_num_v1('retry.provider_facts_attempts', 3))
            -- s1556: a search held as "no published calendar" is taken again after its revisit time, from the first wording
            or (s.state = 'none' and s.hold_reason is not null and s.revisit_after <= now()))$n$,
    $n$order by (s.kind <> 'fee_schedule'), not security.provider_in_focus_country_v1(s.provider_id), s.queued_at, s.provider_id /* s1556: focus countries first */ limit$n$,
    $n$update pipeline.provider_fact_search s set state = 'sent', sent_at = now(), attempts = s.attempts + 1,
           wording_try = case when s.state = 'none' then 1 else s.wording_try end, hold_reason = null, hold_trigger = null, revisit_after = null,  -- s1556$n$,
    $n$else replace(replace(coalesce(case when s.wording_try >= 2 and s.state <> 'none' then nullif(security.toolset_setting('firecrawl', 'calendar_search_query_second') #>> '{}', '') end,  -- s1556: second wording
                                          security.toolset_setting('firecrawl', 'calendar_search_query') #>> '{}', 'academic calendar key dates {year} site:{domain}'),$n$
  ]);

select pg_temp.s1556_edit('public.svc_provider_facts_search_record(uuid, text, integer, jsonb, text)'::regprocedure, '5408b24cb9f14a12ebf0d6b0498dad2d',
  array[
    $o$declare v_dom text; v_n int := 0;$o$,
    $o$  update pipeline.provider_fact_search set state = case when v_n > 0 or exists (select 1 from pipeline.provider_fact_sources f where f.provider_id = p_provider_id and f.kind = p_kind) then 'done' else 'none' end,
         done_at = now() where provider_id = p_provider_id and kind = p_kind;$o$
  ],
  array[
    $n$declare v_dom text; v_n int := 0; v_found boolean; v_retry boolean; v_hold boolean;$n$,
    $n$  -- s1556 (S1-Monitor FAIL 09:45): an intake calendar search that finds nothing is tried once more with the second wording
  -- (firecrawl.calendar_search_query_second); after that it is the typed hold no_published_calendar, taken again after calendar.no_published_revisit_days
  v_found := v_n > 0 or exists (select 1 from pipeline.provider_fact_sources f where f.provider_id = p_provider_id and f.kind = p_kind);
  v_retry := not v_found and p_kind = 'intake_calendar'
             and coalesce((select s.wording_try from pipeline.provider_fact_search s where s.provider_id = p_provider_id and s.kind = p_kind), 1) < 2
             and nullif(security.toolset_setting('firecrawl', 'calendar_search_query_second') #>> '{}', '') is not null;
  v_hold := not v_found and not v_retry and p_kind = 'intake_calendar';
  update pipeline.provider_fact_search
     set state = case when v_found then 'done' when v_retry then 'queued' else 'none' end,
         wording_try = case when v_retry then 2 else wording_try end,
         queued_at = case when v_retry then now() else queued_at end,
         hold_reason = case when v_hold then 'no_published_calendar' end,
         hold_trigger = case when v_hold then 'new_season' end,
         revisit_after = case when v_hold then now() + make_interval(days => security.pipeline_num_v1('calendar.no_published_revisit_days', 90)::int) end,
         done_at = now()
   where provider_id = p_provider_id and kind = p_kind;$n$
  ]);

-- catch-up: every intake calendar search that found nothing is tried once with the second wording (focus countries first, by the order above)
update pipeline.provider_fact_search
   set state = 'queued', wording_try = 2, queued_at = now(), hold_reason = null, hold_trigger = null, revisit_after = null
 where kind = 'intake_calendar' and state = 'none' and wording_try = 1;

do $post$
declare a text := pg_get_functiondef('public.svc_provider_facts_search_next(integer)'::regprocedure);
        b text := pg_get_functiondef('public.svc_provider_facts_search_record(uuid, text, integer, jsonb, text)'::regprocedure);
begin
  if position('calendar_search_query_second' in a) = 0 or position('calendar_search_query_second' in b) = 0 or position('no_published_calendar' in b) = 0 then
    raise exception 's1556 post-check: a function edit is missing';
  end if;
  if (select value #>> '{}' from pipeline.platform_toolset_settings where toolset_key = 'firecrawl' and key = 'calendar_search_query_second') is null then
    raise exception 's1556 post-check: the second wording setting is missing';
  end if;
  raise notice 's1556 post-check: next md5 %, record md5 %, queued with the second wording %', md5(a), md5(b),
    (select count(*) from pipeline.provider_fact_search where kind = 'intake_calendar' and state = 'queued' and wording_try = 2);
end $post$;
