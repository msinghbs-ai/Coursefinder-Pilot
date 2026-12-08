-- CF-247 s1861 (S2-Build, 8 Dec 2026; COORD-20261208 16:46 item 4, from FB-FIX-A-1505 B1).
--   security.d74_fee_proofs_v1 refused an amount printed with cents: the amount is held as 34432.5 (trim_scale), so the pattern was
--   "34432[.]5([.]00)?(?![0-9.])", and "$34,432.50" failed on its trailing 0 (Swinburne 061755G, evidence e9d439e5: AUD_VALUE_NOT_IN_QUOTE).
--   An amount with cents now also accepts a trailing zero ("34432.5" or "34432.50"); a whole amount keeps "34432" or "34432.00".
--   Nothing else in the proof changes. The sample check (security.mapping_sample_row_rule_v2), the retiring v1 and
--   public.svc_fee_schedule_apply_verified_v1 print the same pattern; they are other lanes' functions and are flagged to COORD, not edited here.
--   d74_fee_proofs_v1 is not part of security.pilot_write_validator_md5_v1, so the read-back validator qualification is unchanged.
-- Replaces: the amount pattern of security.d74_fee_proofs_v1 (0cf302f0...).
-- Retires: nothing.
-- New: nothing (no table, no setting, no job). Nothing dropped or deleted. Not the consumer API.

do $e$
declare d text; o text; nw text; k int;
begin
  d := pg_get_functiondef('security.d74_fee_proofs_v1(uuid,uuid,integer)'::regprocedure);
  if md5(d) not like '0cf302f0%' then raise exception 's1861 pre-check: security.d74_fee_proofs_v1'; end if;
  o := $o$replace(trim_scale(f.amount)::text,'.','[.]')||'([.]00)?(?![0-9.])'$o$;
  nw := $n$replace(trim_scale(f.amount)::text,'.','[.]')||case when f.amount <> trunc(f.amount) then '0?' else '([.]00)?' end||'(?![0-9.])'$n$;  -- s1861: cents may print a trailing zero
  k := (length(d) - length(replace(d, o, ''))) / length(o);
  if k <> 1 then raise exception 's1861: anchor found % times', k; end if;
  execute replace(d, o, nw);
end $e$;
