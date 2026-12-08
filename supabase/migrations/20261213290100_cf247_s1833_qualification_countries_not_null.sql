-- CF-247 s1833 (S2-Build, 8 Dec 2026; fault in s1803, found on the COORD-20261208-450 item 6 re-reads): public.svc_entry_matrix_record wrote an explicit
--   NULL into catalogue.provider_qualification_requirements.applicable_countries (NOT NULL, default '{}') for every qualification row that is global or
--   unresolved, so recording a page that has such a row failed and rolled back whole (CSU job 88c2408d: IB unresolved; Federation job 39d64629: a
--   "COUNTRY: Global" GCE row). Countries are now an empty list for those rows, as the column's default says; rows with printed countries are unchanged.
--   No consumer API object is changed (G3).
-- Replaces: public.svc_entry_matrix_record (36613b38…), by an exact replacement of the applicable_countries expression.
-- Retires: nothing.
-- New: nothing. Not a scheduled job (G1). Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('public.svc_entry_matrix_record(uuid,jsonb,numeric,text)'::regprocedure)) not like '36613b38%' then raise exception 's1833 pre-check: svc_entry_matrix_record'; end if;
end $pre$;

do $e$
declare d text := pg_get_functiondef('public.svc_entry_matrix_record(uuid,jsonb,numeric,text)'::regprocedure);
  o text := $o$              case when v_qx->>'applicability' = 'countries' and jsonb_typeof(v_qx->'applicable_countries') = 'array'
                   then (select array_agg(distinct upper(c) order by upper(c)) from jsonb_array_elements_text(v_qx->'applicable_countries') c where upper(c) ~ '^[A-Z]{2}$') end,$o$;
  n text := $n$              -- s1833: a global or unresolved row keeps the column's empty list (NOT NULL), never NULL
              coalesce(case when v_qx->>'applicability' = 'countries' and jsonb_typeof(v_qx->'applicable_countries') = 'array'
                   then (select array_agg(distinct upper(c) order by upper(c)) from jsonb_array_elements_text(v_qx->'applicable_countries') c where upper(c) ~ '^[A-Z]{2}$') end, '{}'::text[]),$n$;
  k int := (length(d) - length(replace(d, o, ''))) / length(o);
begin
  if k <> 1 then raise exception 's1833: anchor found % times', k; end if;
  execute replace(d, o, n);
end $e$;
