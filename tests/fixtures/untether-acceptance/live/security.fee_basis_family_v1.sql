CREATE OR REPLACE FUNCTION security.fee_basis_family_v1(p_basis text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  -- PR-A A5: the annual family is the bases security.fee_annualise_v1 writes for a year (and the legacy annual wording); total for a whole course;
  -- any other basis is its own period
  select case when lower(btrim(coalesce(p_basis, ''))) in ('annual', 'year', 'per_year', 'indicative_annual',  -- s1967: first_year is its own family (D-CQU-2)
                                                            'current indicative annual international tuition') then 'annual'
              when lower(btrim(coalesce(p_basis, ''))) in ('total', 'course', 'total_indicative') then 'total'
              else nullif(lower(btrim(coalesce(p_basis, ''))), '') end
$function$
