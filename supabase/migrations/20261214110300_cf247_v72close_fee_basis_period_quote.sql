-- CF-247 v7.2 close, item 6: D74 proves an annual fee basis from the reader's period quote when it is printed on the same stored page.
-- Approval (RULE 0.1): "v7.2 close: reader gaps and self-recovery", approved by name, in writing, by the Platform Admin on 10 Dec 2026 07:52 AEDT
--   ("build today").
-- security.d74_fee_proofs_v2 proved an annual fee only from the fee quote's own basis words (reader rule fees.basis_patterns). Where the page prints the
--   basis beside the fee table (the reader's fee.period_quote, for example a heading "indicative annual tuition fee (per calendar year)"), every row was held
--   FEE_BASIS_UNPROVED although the basis is printed on the stored page.
-- Design: the annual family is proved by the fee quote's basis words, or by the reader's period quote when that quote carries the basis words (the same
--   rule fees.basis_patterns) and is printed on the same stored page text (security.gdam_printed_v1, the test QUOTE_NOT_ON_PAGE uses). Every other proof
--   is unchanged (year, view, binding, amount, AUD marker, the period read being an allowed period, already filled, band, conflict).
-- Replaces: security.d74_fee_proofs_v2 (pg_get_functiondef md5 935a361ebbb90541947b0ce9222107e6): one exact edit.
-- Retires: nothing.
-- Guards: md5 pre-check, the edit point found exactly once, read back. G1: no job. G2: no operational value. G3: no consumer object. No spend. No
--   catalogue value. Nothing is dropped or deleted. The D74 build key changes with this body, so D74 judges each provider's reader jobs once again.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $edit$
declare
  v_sig constant text := 'security.d74_fee_proofs_v2(uuid,uuid,integer)';
  v_def text := pg_get_functiondef(v_sig::regprocedure);
  v_old constant text := $o$      when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual' and not coalesce(f.quote ~* cfg.basis_rx,false) then 'FEE_BASIS_UNPROVED'
$o$;
  v_new constant text := $n$      -- v7.2 close item 6: or the reader's period quote (fee.period_quote), printed on the same stored page, carries the basis wording
      when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual' and not coalesce(f.quote ~* cfg.basis_rx,false)
        and not coalesce(f.fee_period_quote ~* cfg.basis_rx and security.gdam_printed_v1(f.printed,f.fee_period_quote),false) then 'FEE_BASIS_UNPROVED'
$n$;
begin
  if md5(v_def) <> '935a361ebbb90541947b0ce9222107e6' then
    raise exception 'v7.2 close item 6 pre-check: % is not the expected live body', v_sig;
  end if;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
    raise exception 'v7.2 close item 6: the edit point of % is not found exactly once', v_sig;
  end if;
  execute replace(v_def, v_old, v_new);
  if position(v_new in pg_get_functiondef(v_sig::regprocedure)) = 0 then raise exception 'v7.2 close item 6: edit not applied to %', v_sig; end if;
end $edit$;
