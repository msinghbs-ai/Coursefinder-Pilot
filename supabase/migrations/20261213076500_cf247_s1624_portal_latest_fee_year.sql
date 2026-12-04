-- CF-247 s1624 (S2-Build, 5 Dec 2026; COORD-20261205-011 (6), carrying COORD-20261205-003; portal only, no contract change).
--   The UOW 120535D card showed "A$45,954 per year · 2026 fee" while search.course_documents listed a 2027 fee first. portal.primary_fee_v1 took
--   only basis 'annual' (never 'indicative_annual') and preferred the current calendar year over a later one, so a course holding 2026 and 2027
--   fees showed 2026, and a course holding only an indicative yearly fee showed the regulator amount with no year. The website (v2 and v3,
--   api.website_v2_latest_fee) and Zoho (v3 export, tuition.year from the same item) take the option with the latest fee_year.
--   Now: among the course's yearly options (basis annual or indicative_annual, amount above zero), the latest fee_year is shown; an earlier year
--   only when no later one is held, and the card names its year (portal/src primaryFeeNote). Within one year an exact yearly fee comes before an
--   indicative one, then the most recently checked. The older label 'current indicative annual international tuition' counts as indicative_annual
--   (as the website reads it). Whole-course totals stay out of the yearly card (they show as the course total). Nothing else changes; the consumer
--   APIs are untouched.
-- Replaces: portal.primary_fee_v1(jsonb,numeric,text) (md5 deaac05f…), whole function, same signature, after a live pre-check.
-- Retires: preferring the current calendar year over a later fee year on portal cards; leaving indicative yearly fees out of the portal's fee.
-- No cron, job or setting. Nothing dropped or deleted.

do $pre$
begin
  if md5(pg_get_functiondef('portal.primary_fee_v1(jsonb,numeric,text)'::regprocedure)) <> 'deaac05fc1beff30cd6b2c5508d8fc65' then
    raise exception 's1624 pre-check: portal.primary_fee_v1'; end if;
end $pre$;

create or replace function portal.primary_fee_v1(p_options jsonb, p_amount numeric, p_currency text)
 returns jsonb
 language sql
 stable security definer
 set search_path to ''
as $function$
  select coalesce(
    (select jsonb_build_object('per_year', (o->>'amount')::numeric, 'amount', (o->>'amount')::numeric, 'currency', coalesce(o->>'currency', p_currency),
                               'year', case when o->>'fee_year' ~ '^[0-9]{4}$' then (o->>'fee_year')::int end,
                               'basis', case when o->>'basis' = 'annual' then 'annual' else 'indicative_annual' end)
       from jsonb_array_elements(case when jsonb_typeof(p_options) = 'array' then p_options else '[]'::jsonb end) o
      where o->>'basis' in ('annual', 'indicative_annual', 'current indicative annual international tuition') and (o->>'amount') ~ '^[0-9]+(\.[0-9]+)?$' and (o->>'amount')::numeric > 0
      -- s1624: the latest fee year first (as the website and Zoho choose it); within a year an exact yearly fee, then the most recently checked
      order by case when o->>'fee_year' ~ '^[0-9]{4}$' then (o->>'fee_year')::int end desc nulls last,
               case when o->>'basis' = 'annual' then 0 else 1 end,
               o->>'last_verified_at' desc nulls last
      limit 1),
    case when p_amount is not null and p_amount > 0 then jsonb_build_object('per_year', p_amount, 'amount', p_amount, 'currency', p_currency, 'year', null, 'basis', 'annual') end)
$function$;
comment on function portal.primary_fee_v1(jsonb, numeric, text) is 'CF-247 s1222, s1624: the portal''s one yearly tuition fee: the latest fee year among annual and indicative-annual options (exact before indicative within a year), else the given amount with no year';
