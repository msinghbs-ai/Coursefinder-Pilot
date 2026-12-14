CREATE OR REPLACE FUNCTION security.d74_rule_b_v1(p_provider uuid, p_year integer, p_kind text, p_period text, p_quote text, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_quote text := lower(regexp_replace(replace(coalesce(p_quote, ''), ',', ' '), '\s+', ' ', 'g'));
  v_period text := lower(regexp_replace(btrim(coalesce(p_period, '')), '\s+', ' ', 'g'));
  v_month boolean := lower(coalesce(p_kind, '')) = 'month';
  v_printed boolean;
  v_n integer;
  m record;
  v_sources jsonb;
  v_labels text[];  -- s1841
begin
  if p_date is null then return jsonb_build_object('reason', 'RULE_B_NO_MATCHING_START'); end if;
  -- s1801 (R9): the calendars Rule B may use are a reader rule (intakes.calendar_sources: approved_decision, rule_qualified)
  v_sources := coalesce(security.reader_rule_v1(p_provider, 'intakes', 'calendar_sources', null), '[]'::jsonb);
  if not exists (select from pipeline.calendar_qualify_decisions d where d.provider_id = p_provider and d.withdrawn_at is null and d.edition_year = p_year
                   and (d.verdict = 'approved' and (v_sources ? 'approved_decision' or v_sources ? 'rule_qualified')
                        or v_sources ? 'rule_qualified' and d.verdict = 'held' and d.reason = 'adds_no_new_value'))
     and not (v_sources ? 'approved_decision' and exists (select from security.calendar_approved_proposal_starts_v1(p_provider, p_year))) then  -- PR-A A6
    return jsonb_build_object('reason', 'RULE_B_APPROVED_CALENDAR_REQUIRED');
  end if;
  if v_month then
    v_printed := v_quote ~ ('(^|[^0-9a-z])(' || lower(to_char(p_date, 'FMMonth')) || '|' || lower(to_char(p_date, 'Mon')) || ')([^0-9a-z]|$)');
  else
    v_printed := v_period <> '' and v_quote ~ ('(^|[^0-9a-z])' || regexp_replace(v_period, '([^a-z0-9 ])', '\\\1', 'g') || '([^0-9a-z]|$)');
  end if;
  -- s1841 (COORD-20261208-451, -453): the provider's intakes.period_aliases, "page phrase=calendar label", matched both ways and exactly.
  -- The period, or one of its aliases, must be printed in the quote; the calendar is looked up under the period or its aliases.
  select array_agg(distinct l) into v_labels from (
    select v_period l
    union all
    select case when a.p = v_period then a.c when a.c = v_period then a.p end
      from (select lower(regexp_replace(btrim(split_part(x, '=', 1)), '\s+', ' ', 'g')) p, lower(regexp_replace(btrim(split_part(x, '=', 2)), '\s+', ' ', 'g')) c
              from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', '[]'::jsonb)) = 'array'
                                                  then security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', '[]'::jsonb) else '[]'::jsonb end) x) a
     where v_period <> '' and (a.p = v_period or a.c = v_period)) z
   where l is not null and l <> '';
  if not v_printed and not v_month and cardinality(v_labels) > 1 then
    v_printed := exists (select 1 from unnest(v_labels) l
                          where v_quote ~ ('(^|[^0-9a-z])' || regexp_replace(l, '([^a-z0-9 ])', '\\\1', 'g') || '([^0-9a-z]|$)'));
  end if;
  if not v_printed then return jsonb_build_object('reason', 'RULE_B_PERIOD_NOT_IN_QUOTE'); end if;
  with cal as (
    select d.proposal_id, d.source_url, d.decided_at, (q->>'date')::date dt, q->>'quote' cq,
           lower(regexp_replace(btrim(coalesce(q->>'period', '')), '\s+', ' ', 'g')) per
      from pipeline.calendar_qualify_decisions d
      cross join jsonb_array_elements(case when jsonb_typeof(d.quotes) = 'array' then d.quotes else '[]'::jsonb end) q
     where d.provider_id = p_provider and d.withdrawn_at is null and d.edition_year = p_year
       and (d.verdict = 'approved' and (v_sources ? 'approved_decision' or v_sources ? 'rule_qualified')
            or v_sources ? 'rule_qualified' and d.verdict = 'held' and d.reason = 'adds_no_new_value')
       and pg_input_is_valid(q->>'date', 'date') and extract(year from (q->>'date')::date) = p_year
    union all  -- PR-A A6: the full-date starts of an approved proposal without a decision row (a day is never inferred from a month)
    select a.proposal_id, a.source_url, a.decided_at, a.dt, a.quote, a.period
      from security.calendar_approved_proposal_starts_v1(p_provider, p_year) a where v_sources ? 'approved_decision'),
  hit as (
    select * from cal
     where case when v_month then extract(month from cal.dt) = extract(month from p_date) and (v_period = '' or cal.per = any (v_labels))
                else cal.per = any (v_labels) end)  -- s1841: the period or its alias
  select (select count(distinct h.dt) from hit h) n,
         (select h.dt from hit h order by h.decided_at desc, h.proposal_id limit 1) dt,
         (select h.proposal_id from hit h order by h.decided_at desc, h.proposal_id limit 1) proposal_id,
         (select h.cq from hit h order by h.decided_at desc, h.proposal_id limit 1) cq,
         (select h.source_url from hit h order by h.decided_at desc, h.proposal_id limit 1) url
    into m;
  if coalesce(m.n, 0) = 0 then return jsonb_build_object('reason', 'RULE_B_NO_MATCHING_START'); end if;
  if m.n > 1 then return jsonb_build_object('reason', 'RULE_B_AMBIGUOUS_START'); end if;
  if m.dt is distinct from p_date then return jsonb_build_object('reason', 'RULE_B_DATE_CONFLICT', 'calendar_date', m.dt); end if;
  return jsonb_build_object('reason', null, 'basis', case when v_month then 'month' else 'period' end, 'proposal_id', m.proposal_id,
                            'calendar_date', m.dt, 'calendar_quote', m.cq, 'calendar_url', m.url, 'period', nullif(v_period, ''));
end $function$
