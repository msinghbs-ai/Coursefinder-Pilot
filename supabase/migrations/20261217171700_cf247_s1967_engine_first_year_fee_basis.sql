-- CF-247 s1967: Engine-FirstYearFeeBasis (Platform Admin, approval by name under Rule 0, 16 Dec 2026 11:51 AEDT: "I approve
-- Engine-FirstYearFeeBasis for implementation, PR and governed production deployment following independent QA and existing release controls").
-- Rule D-CQU-2 (Programme Control #3163, every provider): a first-year fee is stored, compared and shown as a first-year fee. It is never annual,
-- and never replaces an annual one. Specification: S2-Build-Reader FIRST-YEAR-FEE-FIX-PROPOSAL.md (#3170) with its 11:30 addendum (#3177).
--   1. Proof: an annual reading is unproved when its quote or period quote also prints another period's wording (fees.period_patterns, the
--      university's entries beside the platform's). New security.d74_fee_other_period_v1; security.d74_fee_period_proved_v1 and the proof
--      snapshot read the platform's entries beside the university's (today the university's list replaces the platform's).
--   2. Writer basis: security.fee_annualise_v1 keeps first_year as first_year (was indicative_annual).
--   3. Family: security.fee_basis_family_v1 gives first_year its own family, so it is never compared with, superseded by or superseding an
--      annual fee (FEE_BASIS_CONFLICT holds it beside a live annual row).
--   4. Level check: security.d74_fee_level_reason_v2 checks a first-year fee against the annual band (a first year is one year of study).
--   5. Portal: portal.primary_fee_v1 returns a first-year fee with basis first_year and no per_year amount, only when the course holds no
--      annual or indicative annual option of any year (COORD-S1 12:21, the same rule as Admin); a budget search never counts it as yearly.
--   6. Admin readers: security.course_fee_selected_v1 (Admin course detail) shows a first-year fee only when the course has no active annual or
--      indicative annual fee (S2-Build-Reader #3208, COORD-S1 12:21); security.fee_plausibility_row_v1 (write validator) accepts and names it.
--   6a. Previous-year supersession: security.course_previous_year_supersede_v1 (s1764) retires an older fee only for a new fee of the same basis
--      family, so a 2027 first-year fee never retires a 2026 annual one (S2-Build-Reader #3208, COORD-S1 12:21). A whole-course, semester or
--      other non-annual 2027 fee no longer retires a 2026 annual fee either (accepted by COORD-S1; checked by S3-Release-QA).
--   7. Configuration (fees.allowed_periods, fees.period_patterns, fees.basis_patterns and the mappings) is set by its owner after release (Rule 0).
-- Existing rows are not rewritten: no active row holds first_year today, and equal-amount rows stored as annual are listed for a governed
-- correction of named rows (FE5). Frozen consumer API (G3): no frozen Website or Zoho body (v2, edge or api schema) is edited here.
-- Replaces: security.fee_annualise_v1, security.fee_basis_family_v1, security.d74_fee_level_reason_v2, security.d74_fee_period_proved_v1,
--   security.d74_fee_proofs_v2, security.d74_proof_snapshot_v1 (fees period list), portal.primary_fee_v1, security.course_fee_selected_v1,
--   security.fee_plausibility_row_v1 and security.course_previous_year_supersede_v1 (guarded text edits)
-- Retires: nothing

do $guard$
begin
  if md5(pg_get_functiondef('security.fee_annualise_v1(numeric,text,numeric,numeric)'::regprocedure)) <> '24ce6ac532349396b0efa3fe90559d2a' then raise exception 's1967: security.fee_annualise_v1 is not the reviewed body'; end if;
  if md5(pg_get_functiondef('security.fee_basis_family_v1(text)'::regprocedure)) <> '76596989722f694cc2205b8b76189da1' then raise exception 's1967: security.fee_basis_family_v1 is not the reviewed body'; end if;
  if md5(pg_get_functiondef('security.d74_fee_level_reason_v2(uuid,numeric,text)'::regprocedure)) <> 'eb04adaa46ea644cfcda3fa19d6cac45' then raise exception 's1967: security.d74_fee_level_reason_v2 is not the reviewed body'; end if;
  if md5(pg_get_functiondef('security.d74_fee_period_proved_v1(uuid,text,text,text)'::regprocedure)) <> '64a8e3bef9513cb10b25583532c48b9d' then raise exception 's1967: security.d74_fee_period_proved_v1 is not the reviewed body'; end if;
  if md5(pg_get_functiondef('security.d74_fee_proofs_v2(uuid,uuid,integer)'::regprocedure)) <> 'd99f71d8b770c4b453e590c45f162435' then raise exception 's1967: security.d74_fee_proofs_v2 is not the reviewed body'; end if;
  if md5(pg_get_functiondef('portal.primary_fee_v1(jsonb,numeric,text)'::regprocedure)) <> 'f186be4d9743000fead1eb555e4f943c' then raise exception 's1967: portal.primary_fee_v1 is not the reviewed body'; end if;
  if md5(pg_get_functiondef('security.course_fee_selected_v1(uuid,text,integer)'::regprocedure)) <> '380bb0e266618ba53fb43904023a08fc' then raise exception 's1967: security.course_fee_selected_v1 is not the reviewed body'; end if;
  if md5(pg_get_functiondef('security.fee_plausibility_row_v1(uuid)'::regprocedure)) <> 'bcde738736877ab6acb036982c35a457' then raise exception 's1967: security.fee_plausibility_row_v1 is not the reviewed body'; end if;
  if md5(pg_get_functiondef('security.course_previous_year_supersede_v1(uuid[])'::regprocedure)) <> '62a3bed33daa33ba8b8287f8c0e522c0' then raise exception 's1967: security.course_previous_year_supersede_v1 is not the reviewed body'; end if;
  -- security.d74_proof_snapshot_v1 is also edited by s1964 (#2269): it is guarded by its anchor (found exactly once), not by its whole body
  if exists (select from security.d74_build_drift_v1()) then raise exception 's1967: build drift is not empty before this release'; end if;
end $guard$;

create function pg_temp.edit(p_sig text, p_old text, p_new text) returns void language plpgsql as $f$
declare d text := pg_get_functiondef(p_sig::regprocedure); n int;
begin
  n := (length(d) - length(replace(d, p_old, ''))) / length(p_old);
  if n <> 1 then raise exception '% : anchor found % times: %', p_sig, n, left(p_old, 90); end if;
  execute replace(d, p_old, p_new);
end $f$;

-- 2. writer basis
select pg_temp.edit('security.fee_annualise_v1(numeric,text,numeric,numeric)',
$a$  if v_period in ('year', 'annual', 'first_year') then
    return jsonb_build_object('amount', p_amount, 'basis', case when v_period = 'first_year' then 'indicative_annual' else 'annual' end, 'rule', 'annual');$a$,
$b$  if v_period = 'first_year' then
    -- s1967 Engine-FirstYearFeeBasis (D-CQU-2): a first-year fee is stored as first_year; it is never annual
    return jsonb_build_object('amount', p_amount, 'basis', 'first_year', 'rule', 'first_year');
  elsif v_period in ('year', 'annual') then
    return jsonb_build_object('amount', p_amount, 'basis', 'annual', 'rule', 'annual');$b$);

-- 3. family
select pg_temp.edit('security.fee_basis_family_v1(text)',
$a$'per_year', 'indicative_annual', 'first_year',$a$,
$b$'per_year', 'indicative_annual',  -- s1967: first_year is its own family (D-CQU-2)$b$);

-- 4. level check
select pg_temp.edit('security.d74_fee_level_reason_v2(uuid,numeric,text)',
$a$  select case when coalesce(security.fee_basis_family_v1(p_period), 'annual') = 'annual' then security.d74_fee_level_reason_v1(p_course, p_amount)$a$,
$b$  -- s1967: a first-year fee is the size of one year of study: the annual band
  select case when coalesce(security.fee_basis_family_v1(p_period), 'annual') in ('annual', 'first_year') then security.d74_fee_level_reason_v1(p_course, p_amount)$b$);

-- 1. proof: a dash is a dash and a space a space, whichever character the page prints ("first\2013year"; S3-Release-QA #3218 F8)
create function security.d74_plain_marks_v1(p_text text) returns text language sql immutable set search_path = '' as $fn$
  select translate(p_text, U&'\2010\2011\2012\2013\2014\2015\2212\00A0\2007\2009\202F', '-------    ')
$fn$;
revoke all on function security.d74_plain_marks_v1(text) from public, anon, authenticated;
comment on function security.d74_plain_marks_v1(text) is 'CF-247 s1967: a fee quote with every dash and space character in its plain form, for the period wording. Twin: plainMarks in d74-proof.ts.';
select pg_temp.edit('security.d74_fee_period_proved_v1(uuid,text,text,text)',
$a$v_text text := coalesce(p_quote, '') || ' ' || coalesce(p_period_quote, '');$a$,
$b$v_text text := security.d74_plain_marks_v1(coalesce(p_quote, '') || ' ' || coalesce(p_period_quote, ''));$b$);

-- 1. proof: the platform's period wording beside the university's
select pg_temp.edit('security.d74_fee_period_proved_v1(uuid,text,text,text)',
$a$  for x in select e from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'period_patterns', null)) = 'array'
                                                        then security.reader_rule_v1(p_provider, 'fees', 'period_patterns', null) else '[]'::jsonb end) e
  loop$a$,
$b$  -- s1967 (#3177): the platform's entries are read beside the university's, so a university list naming only part of a period's wording
  -- never leaves the rest unread
  for x in select e from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'period_patterns', null)) = 'array'
                                                        then security.reader_rule_v1(p_provider, 'fees', 'period_patterns', null) else '[]'::jsonb end) e
           union
           select e from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(null, 'fees', 'period_patterns', null)) = 'array'
                                                        then security.reader_rule_v1(null, 'fees', 'period_patterns', null) else '[]'::jsonb end) e
  loop$b$);

create function security.d74_fee_other_period_v1(p_provider uuid, p_quote text, p_period_quote text)
returns boolean language plpgsql stable security definer set search_path = '' as $fn$
-- s1967 Engine-FirstYearFeeBasis step 1: true when the fee's quote or period quote prints the wording of a period outside the annual family
-- (an entry "period=pattern" of fees.period_patterns, the university's and the platform's). An annual reading of such a quote is unproved:
-- a mapping that says year on a first-year page closes here, with no word in code. A pattern that does not compile proves nothing.
declare x text; v_text text := security.d74_plain_marks_v1(coalesce(p_quote, '') || ' ' || coalesce(p_period_quote, '')); v_name text;
begin
  for x in select e from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'period_patterns', null)) = 'array'
                                                        then security.reader_rule_v1(p_provider, 'fees', 'period_patterns', null) else '[]'::jsonb end) e
           union
           select e from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(null, 'fees', 'period_patterns', null)) = 'array'
                                                        then security.reader_rule_v1(null, 'fees', 'period_patterns', null) else '[]'::jsonb end) e
  loop
    if strpos(x, '=') < 2 or btrim(substr(x, strpos(x, '=') + 1)) = '' then continue; end if;
    v_name := lower(btrim(left(x, strpos(x, '=') - 1)));
    if security.fee_basis_family_v1(v_name) is not distinct from 'annual' then continue; end if;
    begin
      if v_text ~* ('\m(' || substr(x, strpos(x, '=') + 1) || ')\M') then return true; end if;
    exception when invalid_regular_expression then
      continue;
    end;
  end loop;
  return false;
end $fn$;
revoke all on function security.d74_fee_other_period_v1(uuid, text, text) from public, anon, authenticated;
comment on function security.d74_fee_other_period_v1(uuid, text, text) is 'CF-247 s1967 Engine-FirstYearFeeBasis: true when a fee quote or period quote prints another period''s wording (fees.period_patterns, university and platform); an annual reading of it is unproved. Twin: otherPeriodWording in d74-proof.ts.';

select pg_temp.edit('security.d74_fee_proofs_v2(uuid,uuid,integer)',
$a$      -- PR-A A5: the annual family is proved by fees.basis_patterns; any other printed period by its own fees.period_patterns wording$a$,
$b$      -- s1967 Engine-FirstYearFeeBasis step 1: an annual reading whose quote or period quote prints another period's wording is unproved
      when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual'
        and security.d74_fee_other_period_v1(p_provider,f.quote,f.fee_period_quote) then 'FEE_BASIS_UNPROVED'
      -- PR-A A5: the annual family is proved by fees.basis_patterns; any other printed period by its own fees.period_patterns wording$b$);

create function security.d74_period_quote_owned_v1(p_page text, p_quote text, p_period_quote text, p_aud_rx text)
returns boolean language plpgsql immutable set search_path = '' as $fn$
-- s1967 (S3-Release-QA #3291 F10): the period words belong to this fee's own amount, not to another amount on the page. They are inside the quote;
-- or before it, with no amount and no sentence end between, and not closing an earlier amount's clause; or after it in the same clause, with no
-- amount of their own. Anything else is unproved. chr(1) marks a line end; positions are the same in both folded texts. Twin: periodQuoteOwned.
declare
  v_marked text := lower(regexp_replace(regexp_replace(replace(coalesce(p_page, ''), ',', ''), '[ \t\r\f\v]*\n[ \t\n\r\f\v]*', chr(1), 'g'), '[ \t\r\f\v]+', ' ', 'g'));
  v_flat text := replace(v_marked, chr(1), ' ');
  q text := lower(regexp_replace(replace(btrim(coalesce(p_quote, ''), E' \t\n\r\f\v'), ',', ''), '[ \t\n\r\f\v]+', ' ', 'g'));
  p text := lower(regexp_replace(replace(btrim(coalesce(p_period_quote, ''), E' \t\n\r\f\v'), ',', ''), '[ \t\n\r\f\v]+', ' ', 'g'));
  v_amount text := case when p_aud_rx is null then '' else '(' || p_aud_rx || ')[0-9]|' end
    || '[$] ?[0-9]|(^|[^0-9a-z])[0-9]{5,}([^0-9a-z]|$)|(^|[^0-9])[0-9]{1,3} [0-9]{3}([^0-9]|$)';
  v_clause text := chr(1) || '|[.!?](?= |' || chr(1) || '|$)|[;:|]';
  v_sentence text := '[.!?](?= |' || chr(1) || '|$)|;';
  w constant int := 200;  -- fixed: the reader's own label window (periodByLabel)
  qs int; qe int; ps int; pe int; v_at int; v_gap text; v_parts text[]; n int := 0; v_lab text; v_own text; v_peer boolean;
begin
  if q = '' or p = '' then return false; end if;
  qs := strpos(v_flat, q);
  while qs > 0 and n < 50 loop  -- fixed: bound on repeats of one quote
    qe := qs + length(q);  -- the character after the quote
    v_at := greatest(1, qs - w - length(p));
    loop
      ps := strpos(substr(v_flat, v_at), p);
      exit when ps = 0;
      ps := v_at + ps - 1; pe := ps + length(p);
      exit when ps > qe + w;
      if pe > qs and ps < qe then return true; end if;
      if pe <= qs then
        v_gap := substr(v_marked, pe, qs - pe);
        v_parts := regexp_split_to_array(substr(v_marked, greatest(1, ps - w), ps - greatest(1, ps - w)), v_clause);
        -- #3317 F12 rows: across a line end the label is a heading (alone on its line) or a common header, never a row of its own whose text starts
        -- with the same first word as the fee's own line (twin: peerRow)
        v_lab := btrim(regexp_replace(substr(v_marked, 1, ps - 1), '^.*' || chr(1), '') || ' ' || regexp_replace(substr(v_marked, pe), chr(1) || '.*$', ''));
        v_own := regexp_replace(substr(v_marked, 1, qs - 1), '^.*' || chr(1), '');
        v_peer := strpos(v_gap, chr(1)) > 0 and v_lab ~ '[a-z0-9]' and coalesce(substring(v_lab from '[a-z0-9]+'), '') <> ''
                  and substring(v_lab from '[a-z0-9]+') = coalesce(substring(v_own from '[a-z0-9]+'), '');
        if v_gap !~* v_amount and v_gap !~ v_sentence and v_parts[cardinality(v_parts)] !~* v_amount and not v_peer then return true; end if;
      else
        v_gap := substr(v_marked, qe, ps - qe);
        v_parts := regexp_split_to_array(substr(v_marked, pe, w), v_clause || '|[)]');
        if v_gap !~* v_amount and v_gap !~ v_clause and v_parts[1] !~* v_amount then return true; end if;
      end if;
      v_at := ps + 1;
    end loop;
    n := n + 1;
    ps := strpos(substr(v_flat, qs + 1), q);
    qs := case when ps = 0 then 0 else qs + ps end;
  end loop;
  return false;
end $fn$;
revoke all on function security.d74_period_quote_owned_v1(text, text, text, text) from public, anon, authenticated;
comment on function security.d74_period_quote_owned_v1(text, text, text, text) is 'CF-247 s1967: true when the period words printed beside a fee belong to that fee''s own amount (page, quote, period words, Australian dollar marker). Twin: periodQuoteOwned in d74-proof.ts.';

-- a period quote proves a period outside the annual family only when it belongs to this fee's own amount on the page (#3291 F10) and the fee's own quote does not name a yearly fee (#3218 F2, F3)
select pg_temp.edit('security.d74_fee_proofs_v2(uuid,uuid,integer)',
$a$security.d74_fee_period_proved_v1(p_provider,f.fee_period_read,f.quote,f.fee_period_quote)$a$,
$b$security.d74_fee_period_proved_v1(p_provider,f.fee_period_read,f.quote,
          case when coalesce(security.gdam_printed_v1(f.printed,f.fee_period_quote),false) and security.d74_period_quote_owned_v1(f.printed,f.quote,f.fee_period_quote,cfg.aud_rx)
            and not coalesce(f.quote ~* cfg.basis_rx,false) then f.fee_period_quote end)$b$);

-- and an annual fee takes its basis from a period quote only when those words belong to its own amount (#3291 F12)
select pg_temp.edit('security.d74_fee_proofs_v2(uuid,uuid,integer)',
$a$coalesce(f.fee_period_quote ~* cfg.basis_rx and security.gdam_printed_v1(f.printed,f.fee_period_quote),false)$a$,
$b$coalesce(f.fee_period_quote ~* cfg.basis_rx and security.gdam_printed_v1(f.printed,f.fee_period_quote)
          and security.d74_period_quote_owned_v1(f.printed,f.quote,f.fee_period_quote,cfg.aud_rx),false)$b$);

-- the proof snapshot (TS twin): the platform's period wording beside the university's
select pg_temp.edit('security.d74_proof_snapshot_v1(uuid,integer,jsonb)',
$a$      'period_patterns', case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'period_patterns', null)) = 'array'
                              then security.reader_rule_v1(p_provider, 'fees', 'period_patterns', null) else '[]'::jsonb end),$a$,
$b$      'period_patterns', (select coalesce(jsonb_agg(u.e order by u.e), '[]'::jsonb) from (  -- s1967: the platform's entries beside the university's
                              select e from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'period_patterns', null)) = 'array'
                                                                           then security.reader_rule_v1(p_provider, 'fees', 'period_patterns', null) else '[]'::jsonb end) e
                              union
                              select e from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(null, 'fees', 'period_patterns', null)) = 'array'
                                                                           then security.reader_rule_v1(null, 'fees', 'period_patterns', null) else '[]'::jsonb end) e) u)),$b$);

-- 5. portal: a first-year fee is shown as first_year, never as a yearly fee
create or replace function portal.primary_fee_v1(p_options jsonb, p_amount numeric, p_currency text)
 returns jsonb language sql stable security definer set search_path to '' as $function$
  select coalesce(
    (select jsonb_build_object('per_year', case when o->>'basis' = 'first_year' then null else (o->>'amount')::numeric end,
                               'amount', (o->>'amount')::numeric, 'currency', coalesce(o->>'currency', p_currency),
                               'year', case when o->>'fee_year' ~ '^[0-9]{4}$' then (o->>'fee_year')::int end,
                               'basis', case when o->>'basis' = 'annual' then 'annual' when o->>'basis' = 'first_year' then 'first_year' else 'indicative_annual' end)
       from jsonb_array_elements(case when jsonb_typeof(p_options) = 'array' then p_options else '[]'::jsonb end) o
      where o->>'basis' in ('annual', 'indicative_annual', 'current indicative annual international tuition', 'first_year')
        and (o->>'amount') ~ '^[0-9]+(\.[0-9]+)?$' and (o->>'amount')::numeric > 0
        -- s1967 (COORD-S1 12:21): a first-year fee only when the course holds no annual or indicative annual option of any year (as Admin)
        and (o->>'basis' <> 'first_year' or not exists (
              select from jsonb_array_elements(case when jsonb_typeof(p_options) = 'array' then p_options else '[]'::jsonb end) y
               where y->>'basis' in ('annual', 'indicative_annual', 'current indicative annual international tuition')
                 and (y->>'amount') ~ '^[0-9]+(\.[0-9]+)?$' and (y->>'amount')::numeric > 0))
      -- s1624: the latest fee year first (as the website and Zoho choose it); within a year an exact yearly fee, then an indicative yearly fee,
      -- then (s1967, D-CQU-2) a first-year fee, shown as first_year with no per_year amount; then the most recently checked
      order by case when o->>'fee_year' ~ '^[0-9]{4}$' then (o->>'fee_year')::int end desc nulls last,
               case o->>'basis' when 'annual' then 0 when 'first_year' then 2 else 1 end,
               o->>'last_verified_at' desc nulls last
      limit 1),
    case when p_amount is not null and p_amount > 0 then jsonb_build_object('per_year', p_amount, 'amount', p_amount, 'currency', p_currency, 'year', null, 'basis', 'annual') end)
$function$;

-- 6. Admin readers
select pg_temp.edit('security.course_fee_selected_v1(uuid,text,integer)',
$a$and f.basis in ('annual', 'indicative_annual') and f.amount > 0;$a$,
$b$and f.amount > 0 and (f.basis in ('annual', 'indicative_annual')
       -- s1967 (S2-Build-Reader #3208, COORD-S1 12:21): a first-year fee is shown and named only when the course has no active annual or indicative annual fee
       or f.basis = 'first_year' and not exists (select from catalogue.course_fees y where y.course_id = f.course_id and y.status = 'active' and y.fee_type = f.fee_type
            and coalesce(y.audience, p_audience) = p_audience and y.basis in ('annual', 'indicative_annual') and y.amount > 0));$b$);
select pg_temp.edit('security.course_fee_selected_v1(uuid,text,integer)',
$a$'kind', case when basis = 'annual' then 'provider_published' else 'calculated_equivalent' end,$a$,
$b$'kind', case when basis = 'annual' then 'provider_published' when basis = 'first_year' then 'first_year' else 'calculated_equivalent' end,$b$);
select pg_temp.edit('security.fee_plausibility_row_v1(uuid)',
$a$  if l.basis in ('annual', 'indicative_annual', 'total_indicative') and l.amount = trunc(l.amount)$a$,
$b$  if l.basis in ('annual', 'indicative_annual', 'total_indicative', 'first_year') and l.amount = trunc(l.amount)$b$);
select pg_temp.edit('security.fee_plausibility_row_v1(uuid)',
$a$  if l.basis in ('annual', 'indicative_annual') then$a$,
$b$  if l.basis in ('annual', 'indicative_annual', 'first_year') then  -- s1967: a first-year fee is checked as one year$b$);

-- 6a. previous-year supersession by basis family (S2-Build-Reader #3208; COORD-S1 12:21): both places that match an older fee to a new one
select pg_temp.edit('security.course_previous_year_supersede_v1(uuid[])',
$a$n.audience is not distinct from f.audience
                   and n.status = 'active' and n.fee_year = v_year);$a$,
$b$n.audience is not distinct from f.audience
                   and security.fee_basis_family_v1(n.basis) is not distinct from security.fee_basis_family_v1(f.basis)  -- s1967: same basis family only
                   and n.status = 'active' and n.fee_year = v_year);$b$);
select pg_temp.edit('security.course_previous_year_supersede_v1(uuid[])',
$a$n.audience is not distinct from f.audience
                     and n.status = 'active' and n.fee_year = v_year)$a$,
$b$n.audience is not distinct from f.audience
                     and security.fee_basis_family_v1(n.basis) is not distinct from security.fee_basis_family_v1(f.basis)  -- s1967: same basis family only
                     and n.status = 'active' and n.fee_year = v_year)$b$);

-- build identity: declare this release's own security.d74_* bodies (key kept); refuse any other drift
do $declare$
declare v_unexpected text;
begin
  select string_agg(fn, ', ' order by fn) into v_unexpected from security.d74_build_drift_v1()
   where fn not like 'd74_fee_level_reason_v2(%' and fn not like 'd74_fee_period_proved_v1(%' and fn not like 'd74_fee_other_period_v1(%' and fn not like 'd74_plain_marks_v1(%' and fn not like 'd74_period_quote_owned_v1(%'
     and fn not like 'd74_fee_proofs_v2(%' and fn not like 'd74_proof_snapshot_v1(%'
     and fn <> '#validator';  -- security.fee_plausibility_row_v1 is part of the write validator: its fingerprint changes with step 6
  if v_unexpected is not null then raise exception 's1967: build drift holds bodies this release did not change: %', v_unexpected; end if;
  perform security.d74_build_declare_v1('s1967 Engine-FirstYearFeeBasis release: declares its own security.d74_* bodies; key kept', false);
  if exists (select from security.d74_build_drift_v1()) then raise exception 's1967 read-back: build drift is not empty after the declaration'; end if;
end $declare$;

-- read-back
do $rb$
begin
  if security.fee_annualise_v1(30000, 'first_year', null, null)->>'basis' is distinct from 'first_year' then raise exception 's1967 read-back: first_year is still annualised'; end if;
  if security.fee_annualise_v1(30000, 'year', null, null)->>'basis' is distinct from 'annual' then raise exception 's1967 read-back: an annual fee is no longer annual'; end if;
  if security.fee_basis_family_v1('first_year') is distinct from 'first_year' then raise exception 's1967 read-back: first_year is still in the annual family'; end if;
  if security.fee_basis_family_v1('indicative_annual') is distinct from 'annual' then raise exception 's1967 read-back: indicative_annual left the annual family'; end if;
  if portal.primary_fee_v1('[{"basis":"first_year","amount":30000,"fee_year":"2027"}]'::jsonb, null, 'AUD') is distinct from
     '{"per_year": null, "amount": 30000, "currency": "AUD", "year": 2027, "basis": "first_year"}'::jsonb then raise exception 's1967 read-back: portal shows a first-year fee as yearly'; end if;
  if portal.primary_fee_v1('[{"basis":"first_year","amount":30000,"fee_year":"2027"},{"basis":"annual","amount":45000,"fee_year":"2027"}]'::jsonb, null, 'AUD')->>'basis' is distinct from 'annual' then
    raise exception 's1967 read-back: a first-year fee is shown in place of an annual fee of the same year'; end if;
  if portal.primary_fee_v1('[{"basis":"first_year","amount":30000,"fee_year":"2027"},{"basis":"annual","amount":45000,"fee_year":"2026"}]'::jsonb, null, 'AUD')->>'basis' is distinct from 'annual' then
    raise exception 's1967 read-back: a 2027 first-year fee is shown in place of a 2026 annual fee'; end if;
  if (select (length(d) - length(replace(d, 'fee_basis_family_v1(n.basis) is not distinct from security.fee_basis_family_v1(f.basis)', ''))) / length('fee_basis_family_v1(n.basis) is not distinct from security.fee_basis_family_v1(f.basis)')
        from pg_get_functiondef('security.course_previous_year_supersede_v1(uuid[])'::regprocedure) d) <> 2
    then raise exception 's1967 read-back: the previous-year rule does not compare basis families in both places'; end if;
end $rb$;
