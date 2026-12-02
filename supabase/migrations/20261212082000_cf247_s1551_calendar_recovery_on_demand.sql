-- CF-247 s1551 (S1-Build, 3 Dec 2026; intakes go-ahead). The calendar recovery run is opened as on-demand work.
-- Replaces: nothing.
-- Retires: nothing.
--
-- Found (rolled-back probe, 3 Dec 2026 07:37 AEDT): after s1550 the provider-facts lane ran (07:20, 07:30) but every calendar search and read
-- was refused by the scheduled Firecrawl limits: central group target_list_refused 123 and day_total 82 today. The 453 queued calendar searches
-- and the three seeded official pages stayed queued. Firecrawl left on the plan: 45,657 credits.
-- Fix (CLAUDE.md, on demand is not held by toolset limits; D1 of the overnight build): the recovery run is opened with
-- security.on_demand_open_v1('claude_session', …) for the universities it covers, scoped to the Firecrawl purpose group 'central' (provider
-- facts search and scrape), with an estimate and a Firecrawl cap (cap_firecrawl_units) so scheduled limits apply again once it is used.
-- batch.provider_facts_search goes from 12 to 40 a run (the worker's own call bound) while the recovery queue drains.
-- The request expires after ondemand.window_hours and is closed with security.on_demand_close_v1 when the run is done.
-- No canonical change. Locks, G3 75/48 and the cron row count are checked.

create temp table s1551_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows;

do $od$
declare v_ids uuid[]; v jsonb;
begin
  select array_agg(distinct p) into v_ids from (
    select s.provider_id p from pipeline.provider_fact_search s where s.kind = 'intake_calendar' and s.state in ('queued', 'sent')
    union
    select f.provider_id from pipeline.provider_fact_sources f where f.kind = 'intake_calendar' and f.status in ('found', 'reading')) z;
  if coalesce(cardinality(v_ids), 0) = 0 then raise exception 's1551: no university to cover'; end if;
  v := security.on_demand_open_v1('claude_session',
         'S1-Build calendar recovery (intakes go-ahead, Platform Admin 3 Dec 2026 06:31; D1): find, fetch and read official academic calendars for universities with undated intakes or held calendars',
         v_ids,
         jsonb_build_object('firecrawl_units', 3000, 'cap_firecrawl_units', 4000, 'searches', (select count(*) from pipeline.provider_fact_search where kind = 'intake_calendar' and state = 'queued'),
                            'reads_at_most', 3 * cardinality(v_ids), 'note', 'search 2 credits, scrape 1 to 5 credits'));
  perform security.on_demand_scope_v1((v->>'id')::uuid, array['central']);
  raise notice 's1551: on-demand request % for % universities, credit left before: %', v->>'id', cardinality(v_ids), v->'credit_left_before';
end $od$;

update pipeline.platform_toolset_settings set value = to_jsonb(40), updated_at = now(),
       reason = 'CF-247 s1551: calendar recovery (intakes go-ahead 3 Dec 2026): 40 calendar searches a run while the recovery queue drains (worker call bound 40)'
 where toolset_key = 'pipeline' and key = 'batch.provider_facts_search' and value <> to_jsonb(40);

do $post$
declare b record; v jsonb := security.consumer_api_check_v1();
begin
  select * into b from s1551_before;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 's1551 post-check: consumer API changed'; end if;
  if (select count(*) from pipeline.manual_locks) < b.locks then raise exception 's1551 post-check: a manual lock was lost'; end if;
  if (select count(*) from cron.job) <> b.cron_rows then raise exception 's1551 post-check: a cron job row was added or removed'; end if;
  if not exists (select 1 from pipeline.on_demand_requests r where r.state = 'open' and r.requested_via = 'claude_session' and r.reason like 'S1-Build calendar recovery%' and r.purpose_groups = array['central']) then
    raise exception 's1551 post-check: the on-demand request is not open and scoped';
  end if;
  if security.pipeline_num_v1('batch.provider_facts_search', 0) <> 40 then raise exception 's1551 post-check: the search batch is not 40'; end if;
end $post$;
