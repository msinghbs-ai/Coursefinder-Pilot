-- CF-247 s1962: Engine-CardFeeYearParity (Platform Admin by name, 15 Dec 2026, Programme Control #2733: "Approve both for implementation and PR only").
-- Build-UI found the cause (Admin evidence build-ui/2026-12-15/FEE-YEAR-CARD-SPEC.md): s1496 pasted portal.primary_fee_v1 into
-- catalogue.portal_course_search_v2 for speed; s1624 then corrected portal.primary_fee_v1 (indicative yearly fees accepted, the latest fee year first)
-- but not the pasted copy, and search v2 overrides the card's fee with its own. So a card showed an older or year-less amount that course details
-- did not. Two edits, together, in this one function:
--   1. the fee with no year asked is portal.primary_fee_v1 itself; the fee of an asked year accepts the same yearly bases that function accepts;
--   2. the budget test accepts 'indicative_annual' beside 'annual', so indicative yearly fees stay in budget searches.
-- No screen, response shape, other filter, consumer API (G3) object or data changes. Guarded by the live body checksum; read back after.
-- Replaces: the inline fee expression and the annual-only budget basis in catalogue.portal_course_search_v2 (guarded text edit)
-- Retires: the s1496 inline copy of portal.primary_fee_v1

do $guard$
begin
  if (select md5(prosrc) from pg_proc where oid = 'catalogue.portal_course_search_v2(jsonb)'::regprocedure) <> '2a9799d347a2007c5a004040d0f959c5' then
    raise exception 's1962: catalogue.portal_course_search_v2 is not the reviewed body';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'portal.primary_fee_v1(jsonb,numeric,text)'::regprocedure) <> '3d6c028fa31ff76829bec21568c697df' then
    raise exception 's1962: portal.primary_fee_v1 is not the reviewed body';
  end if;
end $guard$;

do $edit$
declare v_def text; v_old text; v_new text; v_ob text; v_nb text;
begin
  v_old := $o$    cross join lateral (select case when v_fee_year is null then  -- s1496: portal.primary_fee_v1, word for word, read inline (it was called once per course in scope)
                                      coalesce(
                                        (select jsonb_build_object('per_year', (o->>'amount')::numeric, 'amount', (o->>'amount')::numeric, 'currency', coalesce(o->>'currency', d.provider_annual_tuition_currency),
                                                                   'year', (o->>'fee_year')::int, 'basis', 'annual')
                                           from jsonb_array_elements(case when jsonb_typeof(d.provider_tuition_options) = 'array' then d.provider_tuition_options else '[]'::jsonb end) o
                                          where o->>'basis' = 'annual' and (o->>'amount') ~ '^[0-9]+(\.[0-9]+)?$' and (o->>'amount')::numeric > 0
                                          order by case when (o->>'fee_year')::int = v_mel_year then 0 when (o->>'fee_year')::int > v_mel_year then 1 else 2 end,
                                                   case when (o->>'fee_year')::int > v_mel_year then (o->>'fee_year')::int else -(o->>'fee_year')::int end nulls last,
                                                   o->>'last_verified_at' desc nulls last
                                          limit 1),
                                        case when d.provider_annual_tuition_amount is not null and d.provider_annual_tuition_amount > 0
                                             then jsonb_build_object('per_year', d.provider_annual_tuition_amount, 'amount', d.provider_annual_tuition_amount, 'currency', d.provider_annual_tuition_currency, 'year', null, 'basis', 'annual') end)
                                    else (select jsonb_build_object('per_year', (o->>'amount')::numeric, 'amount', (o->>'amount')::numeric, 'currency', o->>'currency', 'year', (o->>'fee_year')::int, 'basis', 'annual')
                                            from jsonb_array_elements(case when jsonb_typeof(d.provider_tuition_options) = 'array' then d.provider_tuition_options else '[]'::jsonb end) o
                                           where o->>'basis' = 'annual' and (o->>'fee_year')::int = v_fee_year and (o->>'amount') ~ '^[0-9]+(\.[0-9]+)?$' and (o->>'amount')::numeric > 0
                                           order by case when o->>'currency' = coalesce(v_budget_cur, o->>'currency') then 0 else 1 end, (o->>'amount')::numeric limit 1) $o$;
  v_new := $n$    cross join lateral (select case when v_fee_year is null then  -- s1962 (Engine-CardFeeYearParity): portal.primary_fee_v1 itself, as course details and the card builder read it
                                      portal.primary_fee_v1(d.provider_tuition_options, d.provider_annual_tuition_amount, d.provider_annual_tuition_currency)
                                    else (select jsonb_build_object('per_year', (o->>'amount')::numeric, 'amount', (o->>'amount')::numeric, 'currency', o->>'currency', 'year', (o->>'fee_year')::int,
                                                                    'basis', case when o->>'basis' = 'annual' then 'annual' else 'indicative_annual' end)
                                            from jsonb_array_elements(case when jsonb_typeof(d.provider_tuition_options) = 'array' then d.provider_tuition_options else '[]'::jsonb end) o
                                           where o->>'basis' in ('annual', 'indicative_annual', 'current indicative annual international tuition')  -- s1962: the yearly bases portal.primary_fee_v1 accepts
                                             and o->>'fee_year' ~ '^[0-9]{4}$' and (o->>'fee_year')::int = v_fee_year and (o->>'amount') ~ '^[0-9]+(\.[0-9]+)?$' and (o->>'amount')::numeric > 0
                                           order by case when o->>'currency' = coalesce(v_budget_cur, o->>'currency') then 0 else 1 end, case when o->>'basis' = 'annual' then 0 else 1 end, (o->>'amount')::numeric limit 1) $n$;
  v_ob := $o$and f.fee->>'basis' = 'annual'$o$;
  v_nb := $n$and f.fee->>'basis' in ('annual', 'indicative_annual')  /* s1962 */$n$;
  v_def := pg_get_functiondef('catalogue.portal_course_search_v2(jsonb)'::regprocedure);
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1962: the fee expression is not found exactly once'; end if;
  if (length(v_def) - length(replace(v_def, v_ob, ''))) / length(v_ob) <> 1 then raise exception 's1962: the budget basis test is not found exactly once'; end if;
  execute replace(replace(v_def, v_old, v_new), v_ob, v_nb);
end $edit$;

do $rb$
declare v text := (select prosrc from pg_proc where oid = 'catalogue.portal_course_search_v2(jsonb)'::regprocedure);
begin
  if position('portal.primary_fee_v1(d.provider_tuition_options, d.provider_annual_tuition_amount, d.provider_annual_tuition_currency)' in v) = 0
     or position($q$f.fee->>'basis' in ('annual', 'indicative_annual')$q$ in v) = 0 then
    raise exception 's1962 read-back: the edit is not in the live body';
  end if;
  -- the guard Build-UI asked for: search v2 holds no fee order of its own (the order is portal.primary_fee_v1's)
  if position('(o->>''fee_year'')::int = v_mel_year' in v) > 0 then raise exception 's1962 read-back: search v2 still orders fees by its own rule'; end if;
end $rb$;
