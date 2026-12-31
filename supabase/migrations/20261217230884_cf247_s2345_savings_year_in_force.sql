-- CF-247 s2345 Savings-YearInForce (COORD-S1 release 533 section 2: savings on awards by the year in force, a separate small change after #2722, v3 only; UPDATE-CYCLE-V743.md section 4). Database only.
-- Generic engine: no university, award, course, amount or year is written here.
--   #2722 shows the fee of the year a student would start, with next year's beside it. The saving of an award is stored once for each course and is worked out from the newest fee. So a course that holds both
--   years shows this year's fee and next year's saving. From here the v3 feeds work the saving out from the fee they show:
--   (1) security.scholarship_saving_in_force_v1: only where the stored saving stands on a university's yearly fee of a year later than the year in force, the award names no year of its own, and a live
--       yearly fee of the year in force or before is held. The same percentage, on that fee. Two amounts for that year, or another currency: no saving is shown, as the stored rule does.
--   (2) every v3 course answer takes it through security.course_v3_fee_in_force_v1 (course, search, sync, Zoho course, courses, sync, export), and the award's own page through public.website_v3_scholarship.
--   Every other saving is given as stored, byte for byte. The stored savings are not changed, so the frozen v2 answers stay as they are (G3).
-- Consumer API: v3 only, the same keys; v2 untouched (G3). Nothing dropped or deleted. No job, setting, rule row, screen or access. No temporary objects. Nothing is admitted. Spend: none.
-- Replaces: in place, security.course_v3_fee_in_force_v1(jsonb,uuid) and public.website_v3_scholarship(text,jsonb), one line each
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2345-savings-year-in-force-contract.spec.mjs; rolled-back database test supabase/tests/s2345_savings_year_in_force.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

create function security.scholarship_saving_in_force_v1(p_scholarship uuid, p_course uuid, p_year integer)
returns table (saving numeric, currency text, basis text)
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2345: a row only where the stored saving stands on a later year's fee than the year in force and a yearly fee of that year or before is live; no row: the stored saving stands
  with f as (select x.* from scholarship.course_financial_calculations x where x.scholarship_id = p_scholarship and x.course_id = p_course and x.calculation_status = 'calculated' order by x.fee_year desc nulls last limit 1),
       g as (select y.fee_year, min(y.amount) amount, count(distinct y.amount) amounts, min(y.currency_code) currency, count(distinct y.currency_code) currencies from f join catalogue.course_fees y on y.course_id = f.course_id
              where f.fee_type = 'provider_current_tuition' and f.fee_year > p_year and f.metadata->>'academic_year' is null and f.award_percentage is not null
                and y.audience = 'international' and y.fee_type = 'provider_current_tuition' and security.fee_basis_family_v1(y.basis) = 'annual' and y.amount > 0 and coalesce(y.status, 'active') = 'active' and y.fee_year <= p_year
              group by y.fee_year order by y.fee_year desc limit 1)
  select case when g.amounts = 1 and g.currencies = 1 and g.currency = f.currency_code then round(g.amount * (f.award_percentage / 100.0), 2) end,
         case when g.amounts = 1 and g.currencies = 1 and g.currency = f.currency_code then f.currency_code::text end, case when g.amounts = 1 and g.currencies = 1 and g.currency = f.currency_code then f.fee_basis end from f cross join g
$function$;
comment on function security.scholarship_saving_in_force_v1(uuid, uuid, integer) is 'CF-247 s2345: an award''s saving on the fee of the year in force, only where the stored saving stands on a later year''s fee; no row otherwise';

create function security.scholarship_savings_in_force_v1(p_list jsonb, p_course uuid, p_year integer)
returns jsonb
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2345: the awards of one course item, each saving on the fee of the year in force
  select coalesce(jsonb_agg(case when s.hit then q.x || jsonb_build_object('saving_per_year', s.saving, 'saving_currency', s.currency) else q.x end order by q.n), p_list)
    from jsonb_array_elements(p_list) with ordinality q(x, n)
    left join lateral (select true hit, z.saving, z.currency from scholarship.scholarships k cross join lateral security.scholarship_saving_in_force_v1(k.id, p_course, p_year) z where k.stable_key = q.x->>'scholarship_id' limit 1) s on true
$function$;
comment on function security.scholarship_savings_in_force_v1(jsonb, uuid, integer) is 'CF-247 s2345: the awards of a v3 course item with each saving on the fee of the year in force';

create function security.scholarship_linked_savings_in_force_v1(p_list jsonb, p_scholarship uuid)
returns jsonb
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2345: the linked courses of one award, each saving on the fee of that course's year in force
  select coalesce(jsonb_agg(case when s.hit then q.x || jsonb_build_object('saving_per_year', s.saving, 'saving_currency', s.currency, 'saving_basis', s.basis) else q.x end order by q.n), p_list)
    from jsonb_array_elements(p_list) with ordinality q(x, n)
    left join lateral (select true hit, z.saving, z.currency, z.basis from search.course_documents d cross join lateral security.scholarship_saving_in_force_v1(p_scholarship, d.course_id, security.course_year_in_force_v1(d.course_id)) z
                        where d.course_stable_key = q.x->>'course_id' limit 1) s on true
$function$;
comment on function security.scholarship_linked_savings_in_force_v1(jsonb, uuid) is 'CF-247 s2345: the linked courses of a v3 award page with each saving on the fee of that course''s year in force';
revoke all on function security.scholarship_saving_in_force_v1(uuid, uuid, integer), security.scholarship_savings_in_force_v1(jsonb, uuid, integer), security.scholarship_linked_savings_in_force_v1(jsonb, uuid) from public, anon, authenticated, service_role;

do $edit$
declare x record; d text;
begin
  for x in select * from (values
    ('security.course_v3_fee_in_force_v1(jsonb,uuid)', $a$  if security.fee_basis_family_v1(t->>'basis_label') = 'first_year' then t := t || jsonb_build_object('basis', 'first_year'); end if;$a$,
     $b$  -- CF-247 s2345: a fee of the year in force is shown in place of a later one, so each saving stands on it too
  if v_in is not null and jsonb_typeof(p_item->'scholarships') = 'array' then p_item := jsonb_set(p_item, '{scholarships}', security.scholarship_savings_in_force_v1(p_item->'scholarships', v_course, v_yif)); end if;
  if security.fee_basis_family_v1(t->>'basis_label') = 'first_year' then t := t || jsonb_build_object('basis', 'first_year'); end if;$b$),
    ('public.website_v3_scholarship(text,jsonb)', $a$  return jsonb_set(v, '{item}', (v->'item') || jsonb_build_object('linked_courses_total', v_total,$a$,
     $b$  -- CF-247 s2345: each saving on the fee of that course's year in force
  if jsonb_typeof(v #> '{item,linked_courses}') = 'array' then v := jsonb_set(v, '{item,linked_courses}', security.scholarship_linked_savings_in_force_v1(v #> '{item,linked_courses}', v_id)); end if;
  return jsonb_set(v, '{item}', (v->'item') || jsonb_build_object('linked_courses_total', v_total,$b$)) v(fn, a, b) loop
    d := pg_get_functiondef(x.fn::regprocedure);
    if (length(d) - length(replace(d, x.a, ''))) / length(x.a) <> 1 then raise exception 's2345: the line to change is not found exactly once in %', x.fn; end if;
    execute replace(d, x.a, x.b);
  end loop;
end $edit$;

do $post$
declare f text;
begin
  foreach f in array string_to_array('security.scholarship_saving_in_force_v1(uuid,uuid,integer) security.scholarship_savings_in_force_v1(jsonb,uuid,integer) security.scholarship_linked_savings_in_force_v1(jsonb,uuid) security.course_v3_fee_in_force_v1(jsonb,uuid)', ' ') loop
    if has_function_privilege('anon', f, 'execute') or has_function_privilege('authenticated', f, 'execute') or has_function_privilege('service_role', f, 'execute') then raise exception 's2345 read-back: % is open', f; end if;
  end loop;
  if has_function_privilege('anon', 'public.website_v3_scholarship(text,jsonb)', 'execute') or not has_function_privilege('service_role', 'public.website_v3_scholarship(text,jsonb)', 'execute') then raise exception 's2345 read-back: the access of the award page is not as before'; end if;
end $post$;
