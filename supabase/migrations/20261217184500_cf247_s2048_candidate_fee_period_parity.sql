-- CF-247 s2048 Engine-CandidateFeePeriodParity (Platform Admin approval by name, 18 Dec 2026, Admin #3721 PC-V743-AU53-29).
-- The container-candidate fee proof skipped the configured period checks whenever the quote carried first-year wording (fees.first_year_patterns).
-- The protected D74 proof (security.d74_fee_proofs_v2) applies them to every row: the read period must be one of fees.allowed_periods; an annual reading
-- must not print another period's wording (s1967); a period outside the annual family must be proved by fees.period_patterns (PR-A A5). Control:
-- UTS job 938c78b3, five first-year rows: D74 FEE_BASIS_UNPROVED (no first_year entry in fees.period_patterns), candidate ROW_VERIFIED.
-- Now the candidate path applies the same three checks, in D74's order (after the companion check), with the same rule functions. The candidate carries
-- no period quote, so a period proved only by D74's owned period quote stays unproved here (fail closed). Nothing is annualised; the period returned is
-- unchanged; no provider setting changes; the D74 fallback and every other check are unchanged.
-- Replaces: security.d74_fee_proofs_from_candidates_v1(uuid, uuid, integer) (live md5 11ca52c4db72fc6abd4662db5fb6dd31; guarded edits)
-- Retires: nothing
do $g$
declare d text; md text; n int;
begin
  d := pg_get_functiondef('security.d74_fee_proofs_from_candidates_v1(uuid,uuid,integer)'::regprocedure); md := md5(d);
  if md <> '11ca52c4db72fc6abd4662db5fb6dd31' then raise exception 's2048: d74_fee_proofs_from_candidates_v1 changed (md5 %)', md; end if;
  select count(*) into n from (values
    ($o$    select security.reader_rule_v1(p_provider, 'fees', 'on_filled', null) #>> '{}' on_filled$o$),
    ($o$      when f.companion and not f.first_year then 'FEE_BASIS_UNPROVED'  -- s1997: a companion amount is first-year by its own wording, or held$o$)) a(x)
   where (length(d) - length(replace(d, a.x, ''))) / length(a.x) = 1;
  if n <> 2 then raise exception 's2048: anchors found once: % of 2', n; end if;
  d := replace(d, $o$    select security.reader_rule_v1(p_provider, 'fees', 'on_filled', null) #>> '{}' on_filled$o$,
                  $o$    select security.reader_rule_v1(p_provider, 'fees', 'on_filled', null) #>> '{}' on_filled,
      -- CF-247 s2048: the configured periods, read as the protected D74 proof reads them
      array(select jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'allowed_periods', null)) = 'array'
                                                  then security.reader_rule_v1(p_provider, 'fees', 'allowed_periods', null) else '[]'::jsonb end)) periods$o$);
  d := replace(d, $o$      when f.companion and not f.first_year then 'FEE_BASIS_UNPROVED'  -- s1997: a companion amount is first-year by its own wording, or held$o$,
                  $o$      when f.companion and not f.first_year then 'FEE_BASIS_UNPROVED'  -- s1997: a companion amount is first-year by its own wording, or held
      -- CF-247 s2048 Engine-CandidateFeePeriodParity: D74's configured period checks, for every row (first-year wording does not skip them)
      when not (f.fee_period_read = any (cfg.periods)) then 'FEE_BASIS_UNPROVED'
      when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual'
        and security.d74_fee_other_period_v1(p_provider, f.quote, null) then 'FEE_BASIS_UNPROVED'
      when security.fee_basis_family_v1(f.fee_period_read) is distinct from 'annual'
        and not security.d74_fee_period_proved_v1(p_provider, f.fee_period_read, f.quote, null) then 'FEE_BASIS_UNPROVED'$o$);
  execute d;
end $g$;
