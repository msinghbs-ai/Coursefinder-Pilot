-- CF-247 PR-B item B2 (9 Dec 2026, S2-Build; COORD-20261209-020 and -023; PR-B approved by name by the Platform Admin 9 Dec 17:45 AEDT).
-- The fee amount block. Three fee checks proved an amount in its quote with a pattern written into code: the amount without trailing zeros,
-- optionally followed by ".00" ('([.]00)?'). So an amount printed with cents ("$34,432.50" for 34432.5) could never be proven, and how an
-- amount may be printed was engine code. The printed forms are now the reader rule fees.amount_forms (templates with {trim}, {whole} and
-- {cents2}), read by one helper, security.fee_amount_forms_rx_v1, for the D74 fee proof, the mapping sample check and the verified schedule
-- apply (PR-A A5 moved the D74 fee proof into security.d74_fee_proofs_v2; security.d74_fee_proofs_v1 now only reads it). Today's behaviour is the value ["{trim}", "{trim}.00"], which COORD sets as the global row before this deploys; cents are accepted
-- when COORD adds "{whole}.{cents2}". No row: no amount is proven (the row is held, never written).
-- Supersedes S1-Build's closed #2154 and #2156 (the same fix written as code).
-- Guards: each live body is md5-checked and each edit point must be found exactly once. G1: no job. G2: no operational value. G3: no consumer
-- object. No spend. No catalogue value. Nothing is dropped or deleted.
-- Replaces: security.d74_fee_proofs_v2 (prosrc md5 d5f5330d3f139179d225e9c5488045f8, as left by PR-A A5), security.mapping_sample_row_rule_v2
--   (9e82b47e43181cadd1fa42ed170b4594), public.svc_fee_schedule_apply_verified_v1 (cb96201cb487c8d3e1e2b2fa3e53a19e, as left by PR-A A5): the written-in '([.]00)?' amount form gives way to fees.amount_forms
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

-- the printed forms of an amount, as one regular expression: (?:form|form)(?![0-9.]); null when the rule has no usable form
create or replace function security.fee_amount_forms_rx_v1(p_amount numeric, p_provider uuid) returns text
language sql stable security definer set search_path to ''
as $function$
  select '(?:' || string_agg(regexp_replace(
           replace(replace(replace(f, '{trim}', trim_scale(p_amount)::text), '{whole}', trunc(p_amount)::bigint::text),
                   '{cents2}', lpad(((abs(p_amount) * 100)::bigint % 100)::text, 2, '0')),
           '([.^$*+?()\[\]{}|\\])', '\\\1', 'g'), '|' order by o) || ')(?![0-9.])'
    from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'amount_forms', null)) = 'array'
                                        then security.reader_rule_v1(p_provider, 'fees', 'amount_forms', null) else '[]'::jsonb end) with ordinality t(f, o)
   where p_amount is not null and (strpos(f, '{trim}') > 0 or strpos(f, '{whole}') > 0)
  having count(*) > 0
$function$;
revoke all on function security.fee_amount_forms_rx_v1(numeric,uuid) from public,anon,authenticated,service_role;
comment on function security.fee_amount_forms_rx_v1(numeric,uuid) is
  'CF-247 PR-B B2: the printed forms of a fee amount from reader rule fees.amount_forms ({trim}, {whole}, {cents2}), escaped and joined, followed by no further digit. Null when no rule row or no usable template.';

do $do$
declare
  e record; v_def text; v_new text;
begin
  for e in select * from (values
    ('security.d74_fee_proofs_v2(uuid,uuid,integer)','d5f5330d3f139179d225e9c5488045f8',
      $o$(cfg.aud_rx||replace(trim_scale(f.amount)::text,'.','[.]')||'([.]00)?(?![0-9.])')$o$,
      $n$(cfg.aud_rx||security.fee_amount_forms_rx_v1(f.amount,p_provider))$n$),
    ('security.mapping_sample_row_rule_v2(uuid,uuid,integer,jsonb,jsonb,jsonb)','9e82b47e43181cadd1fa42ed170b4594',
      $o$(v_aud_rx || replace(trim_scale(f.amount)::text, '.', '[.]') || '([.]00)?(?![0-9.])')$o$,
      $n$(v_aud_rx || security.fee_amount_forms_rx_v1(f.amount, p_provider))$n$),
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)','cb96201cb487c8d3e1e2b2fa3e53a19e',
      $o$('[$][[:space:]]*'||replace(trim_scale(x.printed_amount)::text,'.','[.]')||'([.]00)?(?![0-9.])')$o$,
      $n$('[$][[:space:]]*'||security.fee_amount_forms_rx_v1(x.printed_amount,fee_source.provider_id))$n$)
  ) x(sig, md, old_text, new_text)
  loop
    if (select md5(prosrc) from pg_proc where oid = e.sig::regprocedure) <> e.md then
      raise exception 'B2: % is not the expected live body', e.sig;
    end if;
    v_def := pg_get_functiondef(e.sig::regprocedure);
    if (length(v_def) - length(replace(v_def, e.old_text, ''))) / length(e.old_text) <> 1 then
      raise exception 'B2: the edit point of % is not found exactly once', e.sig;
    end if;
    v_new := replace(v_def, e.old_text, e.new_text);
    execute v_new;
    if position('security.fee_amount_forms_rx_v1(' in (select prosrc from pg_proc where oid = e.sig::regprocedure)) = 0 then
      raise exception 'B2: edit not applied to %', e.sig;
    end if;
  end loop;
end
$do$;
