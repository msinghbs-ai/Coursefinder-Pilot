-- CF-247 s1416 (30 Nov 2026, S2-Build, PC-20261130-WEEKEND-24X7-DELIVERY; S3-Scholarship referral W24-B02 in the S2-Build M3 Chats document): the GDAM
-- scholarship admitter (S2-Build's s1403 security.gdam_scholarship_admit_v1) proves a stated value by finding the same number in its proved quote. A quote
-- that prints a range ("a tuition reduction of 10–50%", "AUD 2,000 – 5,000", "between $2,000 and $5,000") therefore "proved" either end as the award's
-- value: a 50% candidate passed the value check on "10–50%". A range end is not a value the award gives, not an earned tier and not a guaranteed maximum
-- (S3 Dynamite 50235/50236). The existing audience gate held those two candidates, so nothing wrong was admitted; this closes the value check itself.
-- One helper, security.gdam_value_unranged_v1(text), blanks printed percentage and money ranges; the three value checks (fixed amount, percentage, full
-- tuition) read the quote through it, and a value printed only as a range end holds with HELD:VALUE_RANGE (a person decides). Single values, "up to"
-- maxima and discrete lists ("20% and 30%", "$5,000 and $10,000") are unchanged. One md5-guarded, exact-text edit of S2-Build's own function; nothing
-- else changes (the audience, offered, date, level and course checks, the writer and Layer 4 are as they were).
-- Replaces: nothing
-- Retires: nothing
-- Consumer API: no frozen object changes.

create or replace function security.gdam_value_unranged_v1(p_quote text)
returns text language sql immutable parallel safe set search_path = pg_catalog as $f$
  -- fixed: the shape of a printed range, not an operational value
  select regexp_replace(
           regexp_replace(coalesce(p_quote, ''),
             '\mbetween\s+[0-9][0-9,]*(?:\.[0-9]+)?(?:\s?(?:%|per\s?cent|percent))?\s+and\s+[0-9][0-9,]*(?:\.[0-9]+)?\s?(?:%|per\s?cent|percent)'
             || '|[0-9][0-9,]*(?:\.[0-9]+)?(?:\s?(?:%|per\s?cent|percent))?\s*(?:–|—|-|\mto\M)\s*[0-9][0-9,]*(?:\.[0-9]+)?\s?(?:%|per\s?cent|percent)',
             ' ', 'gi'),
           '\mbetween\s+(?:A\$|AU\$|AUD\s?|NZ\$|NZD\s?|CA\$|C\$|CAD\s?|US\$|USD\s?|\$|£|€)\s?[0-9][0-9,]*(?:\.[0-9]+)?\s+and\s+(?:A\$|AU\$|AUD\s?|NZ\$|NZD\s?|CA\$|C\$|CAD\s?|US\$|USD\s?|\$|£|€)?\s?[0-9][0-9,]*(?:\.[0-9]+)?'
           || '|(?:A\$|AU\$|AUD\s?|NZ\$|NZD\s?|CA\$|C\$|CAD\s?|US\$|USD\s?|\$|£|€)\s?[0-9][0-9,]*(?:\.[0-9]+)?\s*(?:–|—|-|\mto\M)\s*(?:A\$|AU\$|AUD\s?|NZ\$|NZD\s?|CA\$|C\$|CAD\s?|US\$|USD\s?|\$|£|€)?\s?[0-9][0-9,]*(?:\.[0-9]+)?',
           ' ', 'gi')
$f$;
comment on function security.gdam_value_unranged_v1(text) is 'CF-247 s1416: the quote with printed percentage and money ranges blanked, so a range end never proves a scholarship value (security.gdam_scholarship_admit_v1).';
revoke all on function security.gdam_value_unranged_v1(text) from public, anon, authenticated;

do $w$
declare d text; a text[]; b text[]; i int;
begin
  d := pg_get_functiondef('security.gdam_scholarship_admit_v1(uuid,jsonb)'::regprocedure);
  if md5(d) <> 'd6cc04f74a90e88be77d0f417e3da40c' then raise exception 'CF-247 s1416: gdam_scholarship_admit_v1 is not the live definition this edit was written against'; end if;
  a := array[
    $o$regexp_matches(replace(coalesce(q_val, ''), ',', ''),$o$,
    $o$regexp_matches(coalesce(q_val, ''), '([0-9]+(\.[0-9]+)?)\s?(%|per cent|percent)'$o$,
    $o$k_val := q_val ~* '(full|100\s?%|100 per cent)\s+(tuition|course fees?)';$o$,
    $o$if not k_val then return jsonb_build_object('status', 'held', 'reason', 'HELD:VALUE_NOT_IN_QUOTE: the stated value is not printed in its proved quote'); end if;$o$];
  b := array[
    $o$regexp_matches(replace(security.gdam_value_unranged_v1(q_val), ',', ''),$o$,
    $o$regexp_matches(security.gdam_value_unranged_v1(q_val), '([0-9]+(\.[0-9]+)?)\s?(%|per cent|percent)'$o$,
    $o$k_val := security.gdam_value_unranged_v1(q_val) ~* '(full|100\s?%|100 per cent)\s+(tuition|course fees?)';$o$,
    $o$if not k_val then return jsonb_build_object('status', 'held', 'reason', case when security.gdam_value_unranged_v1(q_val) <> coalesce(q_val, '')  -- s1416
      then 'HELD:VALUE_RANGE: the stated value is printed only as one end of a range; a range is not a value the award gives (a person decides)'
      else 'HELD:VALUE_NOT_IN_QUOTE: the stated value is not printed in its proved quote' end); end if;$o$];
  for i in 1 .. array_length(a, 1) loop
    if (length(d) - length(replace(d, a[i], ''))) / length(a[i]) <> 1 then raise exception 'CF-247 s1416: edit point % not found exactly once', i; end if;
    d := replace(d, a[i], b[i]);
  end loop;
  execute d;
end $w$;

do $p$
declare d text := pg_get_functiondef('security.gdam_scholarship_admit_v1(uuid,jsonb)'::regprocedure);
begin
  if (length(d) - length(replace(d, 'security.gdam_value_unranged_v1(q_val)', ''))) / length('security.gdam_value_unranged_v1(q_val)') <> 4 then raise exception 'post-check: the value checks do not all read the unranged quote'; end if;
  if security.gdam_value_unranged_v1('A tuition fee reduction of 10–50% for international students') ~ '50' then raise exception 'post-check: a percentage range end still proves a value'; end if;
  if security.gdam_value_unranged_v1('between $2,000 and $5,000') ~ '[0-9]' then raise exception 'post-check: a money range end still proves a value'; end if;
  if security.gdam_value_unranged_v1('scholarships of 20% and 30% of tuition') <> 'scholarships of 20% and 30% of tuition' then raise exception 'post-check: a discrete list was blanked'; end if;
  if security.gdam_value_unranged_v1('up to AUD5,000 for international diploma students') <> 'up to AUD5,000 for international diploma students' then raise exception 'post-check: an up-to maximum was blanked'; end if;
  if pg_catalog.has_function_privilege('anon', 'security.gdam_value_unranged_v1(text)'::regprocedure, 'execute')
     or pg_catalog.has_function_privilege('authenticated', 'security.gdam_value_unranged_v1(text)'::regprocedure, 'execute') then
    raise exception 'post-check: a client role can execute the helper';
  end if;
end $p$;
