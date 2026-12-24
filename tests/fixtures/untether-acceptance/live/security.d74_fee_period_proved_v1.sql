CREATE OR REPLACE FUNCTION security.d74_fee_period_proved_v1(p_provider uuid, p_period text, p_quote text, p_period_quote text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- PR-A A5: true when an entry "period=pattern" of the reader rule fees.period_patterns for this period matches the fee's quote or period quote.
-- A pattern that does not compile proves nothing.
declare x text; v_period text := lower(btrim(coalesce(p_period, ''))); v_text text := security.d74_plain_marks_v1(coalesce(p_quote, '') || ' ' || coalesce(p_period_quote, ''));
begin
  if v_period = '' then return false; end if;
  -- s1967 (#3177): the platform's entries are read beside the university's, so a university list naming only part of a period's wording
  -- never leaves the rest unread
  for x in select e from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'period_patterns', null)) = 'array'
                                                        then security.reader_rule_v1(p_provider, 'fees', 'period_patterns', null) else '[]'::jsonb end) e
           union
           select e from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(null, 'fees', 'period_patterns', null)) = 'array'
                                                        then security.reader_rule_v1(null, 'fees', 'period_patterns', null) else '[]'::jsonb end) e
  loop
    if strpos(x, '=') < 2 or lower(btrim(left(x, strpos(x, '=') - 1))) <> v_period or btrim(substr(x, strpos(x, '=') + 1)) = '' then continue; end if;
    begin
      if v_text ~* ('\m(' || substr(x, strpos(x, '=') + 1) || ')\M') then return true; end if;
    exception when invalid_regular_expression then
      continue;
    end;
  end loop;
  return false;
end $function$
