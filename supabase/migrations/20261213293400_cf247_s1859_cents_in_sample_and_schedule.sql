-- CF-247 s1859 (S1-Build, 8 Dec 2026; S2BUILD-20261208-1915, beside S2-Build's s1861): one rule, one reading for amounts printed with cents.
--   S2-Build's s1861 lets security.d74_fee_proofs_v1 accept "$34,432.50" for an amount held as 34432.5 (trim_scale). The same pattern
--   ("34432[.]5([.]00)?(?![0-9.])", which refuses the trailing 0) is in two more places, so a version's qualification sample and the
--   fee schedule apply would still refuse a cents amount that admission accepts:
--   1. security.mapping_sample_row_rule_v2 (prosrc md5 9e82b47e43181cadd1fa42ed170b4594), the qualification sample check;
--   2. public.svc_fee_schedule_apply_verified_v1 (prosrc md5 3320ad5534aa133608e3e425e11c0226), the fee schedule apply.
--   Both now take S2-Build's rule: an amount with cents also accepts a trailing zero; a whole amount keeps "34432" or "34432.00".
-- Replaces: security.mapping_sample_row_rule_v2 and public.svc_fee_schedule_apply_verified_v1 as live on 8 Dec 2026 (the amount pattern).
-- Retires: nothing.
-- G1: no job. G2: no value. G3: no consumer object (svc_fee_schedule_apply_verified_v1 is a pipeline service call, not a website or Zoho read).
--   Nothing dropped or deleted. No spend.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $e$
declare v_def text; v_a text; v_b text;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.mapping_sample_row_rule_v2(uuid,uuid,integer,jsonb,jsonb,jsonb)'::regprocedure) <> '9e82b47e43181cadd1fa42ed170b4594' then
    raise exception 's1859 pre-check: security.mapping_sample_row_rule_v2 is not the body this change was written for';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure) <> '3320ad5534aa133608e3e425e11c0226' then
    raise exception 's1859 pre-check: public.svc_fee_schedule_apply_verified_v1 is not the body this change was written for';
  end if;

  v_def := pg_get_functiondef('security.mapping_sample_row_rule_v2(uuid,uuid,integer,jsonb,jsonb,jsonb)'::regprocedure);
  v_a := $a$replace(trim_scale(f.amount)::text, '.', '[.]') || '([.]00)?(?![0-9.])'$a$;
  v_b := $a$replace(trim_scale(f.amount)::text, '.', '[.]') || case when f.amount <> trunc(f.amount) /* s1859: cents may print a trailing zero */ then '0?' else '([.]00)?' end || '(?![0-9.])'$a$;
  if (length(v_def) - length(replace(v_def, v_a, ''))) / length(v_a) <> 1 then raise exception 's1859: sample anchor not found exactly once'; end if;
  execute replace(v_def, v_a, v_b);

  v_def := pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure);
  v_a := $a$replace(trim_scale(x.printed_amount)::text,'.','[.]')||'([.]00)?(?![0-9.])'$a$;
  v_b := $a$replace(trim_scale(x.printed_amount)::text,'.','[.]')||case when x.printed_amount <> trunc(x.printed_amount) /* s1859: cents may print a trailing zero */ then '0?' else '([.]00)?' end||'(?![0-9.])'$a$;
  if (length(v_def) - length(replace(v_def, v_a, ''))) / length(v_a) <> 1 then raise exception 's1859: schedule anchor not found exactly once'; end if;
  execute replace(v_def, v_a, v_b);
end $e$;

-- read back: the pattern accepts "34432.50" for 34432.5, keeps "34432" and "34432.00" for 34432, and refuses "34432.55"
do $rb$
declare a numeric := 34432.5; w numeric := 34432;
begin
  if not ('$34432.50' ~ ('[$]' || replace(trim_scale(a)::text, '.', '[.]') || case when a <> trunc(a) then '0?' else '([.]00)?' end || '(?![0-9.])'))
     or not ('$34432.00' ~ ('[$]' || replace(trim_scale(w)::text, '.', '[.]') || case when w <> trunc(w) then '0?' else '([.]00)?' end || '(?![0-9.])'))
     or ('$34432.55' ~ ('[$]' || replace(trim_scale(a)::text, '.', '[.]') || case when a <> trunc(a) then '0?' else '([.]00)?' end || '(?![0-9.])')) then
    raise exception 's1859 read-back: the cents pattern is wrong';
  end if;
  if position('s1859' in pg_get_functiondef('security.mapping_sample_row_rule_v2(uuid,uuid,integer,jsonb,jsonb,jsonb)'::regprocedure)) = 0
     or position('s1859' in pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure)) = 0 then
    raise exception 's1859 read-back: an edit is missing';
  end if;
end $rb$;
