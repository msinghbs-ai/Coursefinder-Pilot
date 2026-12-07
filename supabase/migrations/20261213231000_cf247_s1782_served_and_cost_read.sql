-- CF-247 s1782 (S2-Dev-B, 7 Dec 2026; COORD-20261207-313 U-5 and U-6; next-wave plan W2-5 "UI shows the count", W3-2, W3-4): the new Admin
--   Home shows what was admitted but is not served, by university, and the cost per admitted row, read live.
--   public.admin_served_and_cost_v1(p_page integer default 1) returns:
--   - served: every admitted row the website and Zoho are meant to serve (a valid, current write-validator outcome on a catalogue table or
--     scholarship.scholarships, pipeline.pilot_write_outcomes), with what the validator last saw on the website: showing, not_published,
--     not_found or not_checked. Totals, then every university with its rows by field. Pipeline-only targets (locks, review items, fee schedule
--     registrations) are never served and are left out.
--   - cost: for the last cost.window_days (new setting): Firecrawl credits by university (pipeline.coverage_vendor_usage) at
--     ops_cost.fc_usd_per_credit, AI US$ for the whole platform (pipeline.ai_spend_ledger; not attributable to a university), and the rows
--     admitted in the window (distinct targets). Totals give US$ per admitted row, the credits spent at universities that admitted nothing in
--     the window, and the rows admitted at universities that spent no credits (Tier 1, $0). Universities are listed by credits, a page at a
--     time (cost.page_size, new setting), with the total, so nothing is cut unseen (s930).
--   - accuracy: not measured. No independent re-read sample exists yet (W3-2, S2-Build B-8); the read says so instead of showing a figure.
--   Signed Platform Admin (rank 6, the Home spend figures' audience); executable by signed-in users, not by anon; read only.
-- Replaces: nothing.
-- Retires: nothing.
-- One read function, two settings (label, range, unit, used_by) and its component register row. No table, job or write path. Nothing dropped
-- or deleted. Consumer APIs untouched (G3): the website state is read from the validator's own record, never from the consumer API.

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
('pipeline','cost.window_days','Home: cost per admitted row over the last',
  'Firecrawl credits, AI spend and admitted rows on the new Admin Home are counted over this many days.',
  'number','7',1,90,'days',3610,'Cost','public.admin_served_and_cost_v1 (new Admin › Home)','s1782 U-6 COORD-20261207-313'),
('pipeline','cost.page_size','Home: universities a page in the cost table',
  'The cost table lists universities by credits spent, this many a page; Next shows the rest. The totals always cover every university.',
  'number','50',10,500,'universities',3611,'Cost','public.admin_served_and_cost_v1 (new Admin › Home)','s1782 U-6 COORD-20261207-313')
on conflict do nothing;

create or replace function public.admin_served_and_cost_v1(p_page integer default 1)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
declare
  v_days integer;
  v_size integer;
  v_page integer := greatest(1, coalesce(p_page, 1));
  v_price numeric;
  v_since timestamptz;
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then -- fixed: role rule, Platform Admin
    raise exception 'Signed Platform Admin required' using errcode = '42501';
  end if;
  v_days := greatest(1, security.pipeline_num_v1('cost.window_days', 7)::integer);
  v_size := greatest(1, security.pipeline_num_v1('cost.page_size', 50)::integer);
  v_price := security.pipeline_num_v1('ops_cost.fc_usd_per_credit', 0);
  v_since := now() - make_interval(days => v_days);

  return (
    with outcomes as (
      select o.area, o.target_table, o.target_row, o.receipt_at, coalesce(o.consumer ->> 'website', 'not_checked') as website,
             case when o.target_row ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then o.target_row::uuid end as rid,
             case when o.expected ->> 'provider_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then (o.expected ->> 'provider_id')::uuid end as pid,
             case when o.expected ->> 'course_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then (o.expected ->> 'course_id')::uuid end as cid,
             o.superseded_by_event_id
        from pipeline.pilot_write_outcomes o
       where o.state = 'valid'
         and (o.target_table like 'catalogue.%' or o.target_table = 'scholarship.scholarships')
    ), placed as (
      select x.*, coalesce(
               x.pid,
               (select co.provider_id from catalogue.courses co where co.id = x.cid),
               case x.target_table
                 when 'catalogue.courses' then (select co.provider_id from catalogue.courses co where co.id = x.rid)
                 when 'catalogue.course_fees' then (select co.provider_id from catalogue.course_fees f join catalogue.courses co on co.id = f.course_id where f.id = x.rid)
                 when 'catalogue.course_intakes' then (select co.provider_id from catalogue.course_intakes f join catalogue.courses co on co.id = f.course_id where f.id = x.rid)
                 when 'catalogue.course_links' then (select co.provider_id from catalogue.course_links f join catalogue.courses co on co.id = f.course_id where f.id = x.rid)
                 when 'scholarship.scholarships' then (select s.provider_id from scholarship.scholarships s where s.id = x.rid)
               end) as provider_id
        from outcomes x
    ), current_rows as (
      select * from placed where superseded_by_event_id is null
    ), served_by_provider as (
      select c.provider_id, count(*) as admitted,
             count(*) filter (where c.website = 'showing') as showing,
             count(*) filter (where c.website = 'not_published') as not_published,
             count(*) filter (where c.website = 'not_found') as not_found,
             count(*) filter (where c.website not in ('showing', 'not_published', 'not_found')) as not_checked
        from current_rows c group by c.provider_id
    ), served_fields as (
      select c.provider_id, c.area, count(*) as admitted, count(*) filter (where c.website <> 'showing') as not_served
        from current_rows c group by c.provider_id, c.area
    ), window_rows as (
      select p.provider_id, count(distinct p.target_table || ':' || p.target_row) as rows
        from placed p where p.receipt_at > v_since group by p.provider_id
    ), credits as (
      select u.provider_id, sum(u.units) as credits from pipeline.coverage_vendor_usage u where u.at > v_since group by u.provider_id
    ), cost_rows as (
      select coalesce(w.provider_id, k.provider_id) as provider_id, coalesce(w.rows, 0) as rows, coalesce(k.credits, 0) as credits
        from window_rows w full join credits k on k.provider_id = w.provider_id
    ), ai as (
      select coalesce(sum(l.cost_usd), 0) as usd from pipeline.ai_spend_ledger l where l.at > v_since and l.source <> 'opening'
    )
    select jsonb_build_object(
      'observed_at', now(),
      'accuracy', jsonb_build_object('measured', false,
        'reason', 'No independent re-read sample exists yet (next-wave plan W3-2, S2-Build B-8).'),
      'served', jsonb_build_object(
        'totals', (select jsonb_build_object('admitted', count(*), 'showing', count(*) filter (where website = 'showing'),
                     'not_published', count(*) filter (where website = 'not_published'), 'not_found', count(*) filter (where website = 'not_found'),
                     'not_checked', count(*) filter (where website not in ('showing', 'not_published', 'not_found')),
                     'universities', count(distinct provider_id), 'unplaced', count(*) filter (where provider_id is null)) from current_rows),
        'universities', coalesce((
          select jsonb_agg(jsonb_build_object(
                   'provider_id', s.provider_id, 'provider', coalesce(pr.display_name, 'Not placed'),
                   'admitted', s.admitted, 'showing', s.showing, 'not_published', s.not_published, 'not_found', s.not_found, 'not_checked', s.not_checked,
                   'fields', (select jsonb_agg(jsonb_build_object('field', f.area, 'admitted', f.admitted, 'not_served', f.not_served) order by f.not_served desc, f.area)
                                from served_fields f where f.provider_id is not distinct from s.provider_id))
                 order by (s.admitted - s.showing) desc, s.admitted desc, pr.display_name)
            from served_by_provider s left join catalogue.providers pr on pr.id = s.provider_id), '[]'::jsonb)),
      'cost', jsonb_build_object(
        'window_days', v_days, 'usd_per_credit', v_price, 'page', v_page, 'page_size', v_size,
        'totals', (select jsonb_build_object(
                     'credits', coalesce(sum(credits), 0), 'firecrawl_usd', round(coalesce(sum(credits), 0) * v_price, 2),
                     'ai_usd', round((select usd from ai), 2),
                     'rows_admitted', coalesce(sum(rows), 0),
                     'usd_per_row', case when coalesce(sum(rows), 0) > 0 then round((coalesce(sum(credits), 0) * v_price + (select usd from ai)) / sum(rows), 4) end,
                     'universities', count(*),
                     'universities_with_rows', count(*) filter (where rows > 0),
                     'universities_spending', count(*) filter (where credits > 0),
                     'credits_without_rows', coalesce(sum(credits) filter (where rows = 0), 0),
                     'universities_spending_without_rows', count(*) filter (where credits > 0 and rows = 0),
                     'rows_tier1_only', coalesce(sum(rows) filter (where credits = 0), 0),
                     'unplaced_credits', coalesce(sum(credits) filter (where provider_id is null), 0)) from cost_rows),
        'universities', coalesce((
          select jsonb_agg(jsonb_build_object('provider_id', z.provider_id, 'provider', z.provider, 'credits', z.credits,
                   'firecrawl_usd', round(z.credits * v_price, 2), 'rows', z.rows,
                   'usd_per_row', case when z.rows > 0 then round(z.credits * v_price / z.rows, 4) end,
                   'tier', case when z.credits = 0 then 'tier1' else 'tier2' end) order by z.credits desc, z.rows desc, z.provider)
            from (select c.provider_id, coalesce(pr.display_name, 'Not placed') as provider, c.credits, c.rows
                    from cost_rows c left join catalogue.providers pr on pr.id = c.provider_id
                   order by c.credits desc, c.rows desc, coalesce(pr.display_name, 'Not placed')
                   offset (v_page - 1) * v_size limit v_size) z), '[]'::jsonb)))
  );
end $function$;

comment on function public.admin_served_and_cost_v1(integer) is
  'CF-247 s1782 (U-5, U-6): admitted rows not served by university (validator consumer state) and cost per admitted row (Firecrawl by university, AI platform-wide) over cost.window_days; accuracy not measured until W3-2. Signed Platform Admin; read only.';
revoke all on function public.admin_served_and_cost_v1(integer) from public, anon;
grant execute on function public.admin_served_and_cost_v1(integer) to authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('function', 'public.admin_served_and_cost_v1', 'Operations', 'Overview', 'Signed read: admitted but not served by university, and cost per admitted row by university (U-5, U-6)', 'active', 's1782', 'COORD-20261207-313')
on conflict do nothing;
