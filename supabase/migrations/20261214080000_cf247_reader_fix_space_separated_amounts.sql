-- CF-247 reader fix, part (a): fee amounts printed with a space or a no-break space as the thousands separator.
-- Approval (RULE 0.1): approved by name, in writing, by the Platform Admin on 10 Dec 2026 06:00 AEDT: "Reader: space-separated fee amounts and a
--   university's own course data address" (both parts).
-- Some universities print an amount as "A$12 345" (a space, or a no-break space, between the thousands). The fields reader took only a comma as a
--   separator, so Number("12 345") was not a number and the fee was never read; and the three amount proofs (security.d74_fee_proofs_v2,
--   security.mapping_sample_row_rule_v2, public.svc_fee_schedule_apply_verified_v1) remove only commas from the quote before matching the printed
--   forms of the amount, so a read "12 345" would still be refused AUD_VALUE_NOT_IN_QUOTE.
-- Engine side (general, no catalogue value): the reader (supabase/functions/coverage-sweep/ondemand.ts feeAmount, shared byte for byte by the edge
--   engine and the reader container) and security.fee_amount_forms_rx_v1 accept a space, a no-break space (U+00A0) or a narrow no-break space
--   (U+202F) between a digit and a group of exactly three digits of the amount's whole part. The printed forms stay the reader rule
--   fees.amount_forms ({trim}, {whole}, {cents2}); only the digits a placeholder puts in may carry the separator, never the template's own text
--   or the cents. A comma is still removed by each caller first, as before.
-- Replaces: security.fee_amount_forms_rx_v1 (pg_get_functiondef md5 e435b59d0281447c6ee6a7a3a630ccc4, as left by PR-B B2), whole; its three
--   callers are unchanged and take the new forms.
-- Retires: nothing.
-- Guards: the live body is md5-checked first and the result is read back. G1: no job. G2: no operational value. G3: no consumer object. No spend.
--   No catalogue value. Nothing is dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $pre$ begin
  if md5(pg_get_functiondef('security.fee_amount_forms_rx_v1(numeric,uuid)'::regprocedure)) <> 'e435b59d0281447c6ee6a7a3a630ccc4' then
    raise exception 'reader fix (a) pre-check: security.fee_amount_forms_rx_v1 is not the expected live body';
  end if;
end $pre$;

-- the printed forms of an amount, as one regular expression: (?:form|form)(?![0-9.]); null when the rule has no usable form. The whole-part digits a
-- placeholder puts in are grouped by three from the right (chr(1) marks a group boundary until the form is escaped), and each boundary accepts an
-- optional space, no-break space or narrow no-break space.
create or replace function security.fee_amount_forms_rx_v1(p_amount numeric, p_provider uuid) returns text
language sql stable security definer set search_path to ''
as $function$
  select '(?:' || string_agg(replace(regexp_replace(
           replace(replace(replace(f, '{trim}', g.trim_g), '{whole}', g.whole_g),
                   '{cents2}', lpad(((abs(p_amount) * 100)::bigint % 100)::text, 2, '0')),
           '([.^$*+?()\[\]{}|\\])', '\\\1', 'g'), chr(1), '[ ' || chr(160) || chr(8239) || ']?'), '|' order by o) || ')(?![0-9.])'
    from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'amount_forms', null)) = 'array'
                                        then security.reader_rule_v1(p_provider, 'fees', 'amount_forms', null) else '[]'::jsonb end) with ordinality t(f, o)
   cross join lateral (
     -- reader fix (a): a boundary before every group of three whole-part digits; digits after a decimal point are never grouped
     select regexp_replace(trim_scale(p_amount)::text, '(?<![.][0-9]{0,20})([0-9])(?=(?:[0-9]{3})+(?![0-9]))', '\1' || chr(1), 'g') trim_g,
            regexp_replace(trunc(p_amount)::bigint::text, '([0-9])(?=(?:[0-9]{3})+(?![0-9]))', '\1' || chr(1), 'g') whole_g
   ) g
   where p_amount is not null and (strpos(f, '{trim}') > 0 or strpos(f, '{whole}') > 0)
  having count(*) > 0
$function$;
revoke all on function security.fee_amount_forms_rx_v1(numeric,uuid) from public,anon,authenticated,service_role;
comment on function security.fee_amount_forms_rx_v1(numeric,uuid) is
  'CF-247 PR-B B2; reader fix (a), Platform Admin approval 10 Dec 2026 06:00 AEDT: the printed forms of a fee amount from reader rule fees.amount_forms ({trim}, {whole}, {cents2}), escaped and joined, followed by no further digit; the whole-part digits accept a space, no-break space or narrow no-break space between groups of three. Null when no rule row or no usable template.';

-- read back: with two test forms (the rule's own row is not used), every separator matches, two numbers side by side do not, and the cents are kept
do $post$
declare
  f constant text[] := array['{trim}', '{trim}.00', '{whole}.{cents2}'];
  rx text; ok boolean := true;
begin
  -- the function body as written (no rule read): the same expression built from the test forms
  select '(?:' || string_agg(replace(regexp_replace(
           replace(replace(replace(x, '{trim}', regexp_replace(trim_scale(a)::text, '(?<![.][0-9]{0,20})([0-9])(?=(?:[0-9]{3})+(?![0-9]))', '\1' || chr(1), 'g')),
                           '{whole}', regexp_replace(trunc(a)::bigint::text, '([0-9])(?=(?:[0-9]{3})+(?![0-9]))', '\1' || chr(1), 'g')),
                   '{cents2}', lpad(((abs(a) * 100)::bigint % 100)::text, 2, '0')),
           '([.^$*+?()\[\]{}|\\])', '\\\1', 'g'), chr(1), '[ ' || chr(160) || chr(8239) || ']?'), '|' order by o) || ')(?![0-9.])'
    into rx from unnest(f) with ordinality u(x, o), (select 12345::numeric a) n;  -- a test amount, not any university's
  ok := ok and 'A$12 345' ~ ('A[$]' || rx) and ('A$12' || chr(160) || '345') ~ ('A[$]' || rx) and 'A$12345' ~ ('A[$]' || rx)
           and 'A$12 345.00 per year' ~ ('A[$]' || rx) and not 'A$1 2345' ~ ('A[$]' || rx) and not 'A$12 3450' ~ ('A[$]' || rx);
  if not ok then raise exception 'reader fix (a) post-check: the separator forms are not as designed (%)', rx; end if;
  if position('chr(8239)' in (select prosrc from pg_proc where oid = 'security.fee_amount_forms_rx_v1(numeric,uuid)'::regprocedure)) = 0 then
    raise exception 'reader fix (a) post-check: the new body is not live';
  end if;
  -- the live rule (when set): a space-separated amount is proven with the rule's own forms
  rx := security.fee_amount_forms_rx_v1(12345, null);
  if rx is not null and not (replace('A$12 345', ',', '') ~ ('A[$]' || rx) and replace('A$12,345', ',', '') ~ ('A[$]' || rx)) then
    raise exception 'reader fix (a) post-check: the live rule forms refuse a separated amount (%)', rx;
  end if;
end $post$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('function', 'security.fee_amount_forms_rx_v1(numeric,uuid)', 'L4 admit', 'Admission',
   'Printed forms of a fee amount (reader rule fees.amount_forms); thousands separated by a comma, space or no-break space', 'active',
   '20261214020100', 'Reader fix (a) 20261214080000: space and no-break space separators (Platform Admin approval 10 Dec 2026 06:00 AEDT)')
on conflict (kind, name) do update set purpose = excluded.purpose, note = excluded.note, updated_at = now();
