CREATE OR REPLACE FUNCTION security.fee_annualise_v1(p_amount numeric, p_period text, p_periods_per_year numeric, p_course_years numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
-- s1567 (C26); PR-A A5 (9 Dec 2026): a fee is never converted to another period (D78 and C44 superseded 8 Dec). A fee per study period is kept
-- as printed, with its own period as its basis; p_periods_per_year is no longer read. An annual or first-year amount keeps its annual basis
-- (s1829), a whole-course amount is 'total'.
declare v_period text := lower(btrim(coalesce(p_period, '')));
begin
  if p_amount is null or p_amount <= 0 then return jsonb_build_object('amount', null, 'basis', null, 'held', 'no_amount'); end if;
  if v_period = 'first_year' then
    -- s1967 Engine-FirstYearFeeBasis (D-CQU-2): a first-year fee is stored as first_year; it is never annual
    return jsonb_build_object('amount', p_amount, 'basis', 'first_year', 'rule', 'first_year');
  elsif v_period in ('year', 'annual') then
    return jsonb_build_object('amount', p_amount, 'basis', 'annual', 'rule', 'annual');
  elsif v_period in ('total', 'course') then
    return jsonb_build_object('amount', p_amount, 'basis', 'total', 'rule', 'whole_course');
  elsif v_period ~ '^[a-z][a-z_]{1,39}$' then
    return jsonb_build_object('amount', p_amount, 'basis', v_period, 'rule', 'as_printed');
  end if;
  return jsonb_build_object('amount', null, 'basis', null, 'held', 'fee_period_unknown');
end $function$
