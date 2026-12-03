-- CF-247 s1590 (S1-Build, 3 Dec 2026). Qualification of intakes against pilot evidence that holds month-only labels (consolidated handover B2, B7).
-- The pilot's parse records some universities' intakes as months with no year or date (Swinburne "March", Adelaide "February"), while the reader
-- reads dated rows or D11 page-year rows ("Semester 1, 2027-02-22"). Compared as period|year the two can never agree, so every page counted as
-- "mapping only". From s1590 a page whose pilot intakes all lack a year is compared by start month: the pilot's months against the months of the
-- reader's rows for the target year (a month row by the month the page names, which a calendar date can differ from; any other row by its date, or
-- the month its quote names). Pages whose pilot intakes carry a year are compared as before.
-- Replaces: security.uni_adapter_mapping_qualify_v1 (the intake comparison only; in place, md5-checked).
-- Retires: nothing.
-- No cron, job or switch. Nothing dropped or deleted.

do $pre$
begin
  if md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v1(uuid,integer,uuid,text)'::regprocedure)) <> '4002161ed4ad40e28a6594230c905b50' then
    raise exception 's1590 pre-check: uni_adapter_mapping_qualify_v1 is not the expected definition'; end if;
end $pre$;

do $edit$
declare d text := pg_get_functiondef('security.uni_adapter_mapping_qualify_v1(uuid,integer,uuid,text)'::regprocedure);
  o text := $o$  i as (select f.evidence_id,
               (select coalesce(array_agg(distinct (z->>'period') || '|' || (z->>'year') order by (z->>'period') || '|' || (z->>'year')), '{}') from jsonb_array_elements(coalesce(f.o->'intakes', '[]'::jsonb)) z
                 where (z->>'year')::int = v_year) ci,
               (select coalesce(array_agg(distinct (z->>'label') || '|' || (z->>'year') order by (z->>'label') || '|' || (z->>'year')), '{}') from jsonb_array_elements(coalesce(f.pv->'intakes', '[]'::jsonb)) z
                 where nullif(z->>'year', '')::int = v_year and not (lower(coalesce(z->>'location', '')) = any (v_skip))) pi
          from f)$o$;
  n text := $n$  i as (select f.evidence_id,
               case when f.pm then  -- s1590: pilot months without a year: compare start months for the target year
                 (select coalesce(array_agg(q.m order by q.m), '{}') from (select distinct 'm' || lpad(coalesce(case when z->>'kind' = 'month' then array_position(array['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'],
                          lower(left(coalesce(z->>'quote', ''), 3))) end, extract(month from nullif(z->>'date', '')::date)::int,
                          array_position(array['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'], lower(left(coalesce(z->>'quote', ''), 3))))::text, 2, '0') m
                    from jsonb_array_elements(coalesce(f.o->'intakes', '[]'::jsonb)) z where (z->>'year')::int = v_year) q where q.m is not null)
               else
               (select coalesce(array_agg(distinct (z->>'period') || '|' || (z->>'year') order by (z->>'period') || '|' || (z->>'year')), '{}') from jsonb_array_elements(coalesce(f.o->'intakes', '[]'::jsonb)) z
                 where (z->>'year')::int = v_year) end ci,
               case when f.pm then
                 (select coalesce(array_agg(q.m order by q.m), '{}') from (select distinct 'm' || lpad(coalesce(nullif(z->>'month', '')::int,
                          array_position(array['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'], lower(left(coalesce(z->>'label', ''), 3))))::text, 2, '0') m
                    from jsonb_array_elements(coalesce(f.pv->'intakes', '[]'::jsonb)) z where not (lower(coalesce(z->>'location', '')) = any (v_skip))) q where q.m is not null)
               else
               (select coalesce(array_agg(distinct (z->>'label') || '|' || (z->>'year') order by (z->>'label') || '|' || (z->>'year')), '{}') from jsonb_array_elements(coalesce(f.pv->'intakes', '[]'::jsonb)) z
                 where nullif(z->>'year', '')::int = v_year and not (lower(coalesce(z->>'location', '')) = any (v_skip))) end pi
          from (select f0.*, (jsonb_array_length(coalesce(f0.pv->'intakes', '[]'::jsonb)) > 0
                              and not exists (select 1 from jsonb_array_elements(f0.pv->'intakes') z0 where nullif(z0->>'year', '') is not null)) pm from f f0) f)$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1590: intake comparison fragment does not occur exactly once'; end if;
  execute replace(d, o, n);
end $edit$;

do $post$
begin
  if position('s1590: pilot months without a year' in pg_get_functiondef('security.uni_adapter_mapping_qualify_v1(uuid,integer,uuid,text)'::regprocedure)) = 0 then
    raise exception 's1590 post-check: the month comparison is missing'; end if;
end $post$;
