-- CF-247 v7.2 PR-D item D3 (approved by name by the Platform Admin, 9 Dec 2026 17:45 AEDT; Portal feedback decision 8 Dec 2026: the fee year
-- label is the year the university prints next to the amount). Portal reads only.
-- The Portal's instant results (the in-browser course index, public.portal_search_index_v1) showed a yearly fee with no year, so a fee of an
-- earlier year looked current. The index gains one field at the end, fee_year: the latest fee year of the course's annual or indicative-annual
-- tuition options whose amount is the amount the index already shows (the same options and order portal.primary_fee_v1 uses). No such option
-- means no year (null), and the Portal says the year is not stated. Every existing field keeps its place: the index names its fields, and
-- the Portal reads each one by name.
-- Guards: the live body is md5-checked first and each edit must be found exactly once. G1: no job. G2: no operational value. G3: no consumer
-- object (Portal reads only). No spend. Nothing is dropped or deleted.
-- Replaces: public.portal_search_index_v1 (prosrc md5 a23d2bad51f3fe059706b0d3b21e4890): each row gains fee_year (last field)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $do$
declare
  v_def text;
  v_old1 constant text := $o$'delivery', 'fee', 'currency', 'intake', 'code'),$o$;
  v_rep1 constant text := $n$'delivery', 'fee', 'currency', 'intake', 'code', 'fee_year'),  /* PR-D D3 */$n$;
  v_old2 constant text := $o$d.delivery_modes, d.provider_annual_tuition_amount, d.provider_annual_tuition_currency, d.earliest_intake_date, d.course_code))$o$;
  v_rep2 constant text := $n$d.delivery_modes, d.provider_annual_tuition_amount, d.provider_annual_tuition_currency, d.earliest_intake_date, d.course_code,
                     (select max((o->>'fee_year')::int)
                        from jsonb_array_elements(case when jsonb_typeof(d.provider_tuition_options) = 'array' then d.provider_tuition_options else '[]'::jsonb end) o
                       where o->>'basis' in ('annual', 'indicative_annual', 'current indicative annual international tuition')
                         and o->>'fee_year' ~ '^[0-9]{4}$' and (o->>'amount') ~ '^[0-9]+(\.[0-9]+)?$'
                         and (o->>'amount')::numeric = d.provider_annual_tuition_amount)))  /* PR-D D3: the year of the fee shown (fixed: a four-digit year) */$n$;
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.portal_search_index_v1()'::regprocedure) <> 'a23d2bad51f3fe059706b0d3b21e4890' then
    raise exception 'PR-D D3: public.portal_search_index_v1 is not the expected live body';
  end if;
  v_def := pg_get_functiondef('public.portal_search_index_v1()'::regprocedure);
  if (length(v_def) - length(replace(v_def, v_old1, ''))) / length(v_old1) <> 1 then raise exception 'PR-D D3: edit point 1 not found exactly once'; end if;
  if (length(v_def) - length(replace(v_def, v_old2, ''))) / length(v_old2) <> 1 then raise exception 'PR-D D3: edit point 2 not found exactly once'; end if;
  execute replace(replace(v_def, v_old1, v_rep1), v_old2, v_rep2);
  if (select prosrc from pg_proc where oid = 'public.portal_search_index_v1()'::regprocedure) not like '%''code'', ''fee_year'')%' then
    raise exception 'PR-D D3: edit not applied';
  end if;
end
$do$;
