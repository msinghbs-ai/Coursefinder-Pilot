-- CF-247 v7.2 close, item 3: a fee list whose amount column header names the currency, and whose cells print bare amounts.
-- Approval (RULE 0.1): "v7.2 close: reader gaps and self-recovery", approved by name, in writing, by the Platform Admin on 10 Dec 2026 07:52 AEDT
--   ("build today").
-- public.svc_fee_schedule_apply_verified_v1 proves each row's amount only as "$<amount>" in the row's quote. Some universities' own fee lists print the
--   currency once, in the amount column's header, and bare amounts in the cells ("55,100"): every row was refused.
-- Design (the D-4 proofs otherwise unchanged: registration, qualified own source, stored copy by sha-256, year and audience, CRICOS in the quote, the amount
--   form, manual locks, no newer fee):
--   - pipeline.fee_schedule_registrations.amount_header_quote: the amount column header as the list prints it. Set with bare_amounts = true through
--     security.fee_schedule_registration_amount_header_set_v1 (logged, reversible). Configuration per list; none is written here.
--   - The reader (fee-schedule-etl) sends, with each row, the header it found printed on the same stored document (amount_header); a list whose header is
--     not printed sends none.
--   - The apply reads a row's amount without "$" only when the registration declares bare amounts and a header, every row carries that same header
--     (printed), and the header names the currency by the provider's reader rule fees.schedule_currency_header_patterns and names no foreign currency
--     (fees.foreign_currency_codes): security.fee_schedule_header_currency_ok_v1. The amount must still stand alone (no digit or point before it, the
--     amount form after it). The header goes into each receipt.
-- COORD addition (same writer path, inside the approved scope, 10 Dec 2026): public.svc_fee_schedule_apply, which the verified apply calls, failed with
--   42702 "column reference r.* is ambiguous": its loop variable `r record` and the table alias `r` of its registration read clash, so no verified fee-list
--   write ever succeeded (seen live on a 2027 on-campus list: source qualified, 5 new fees refused). The registration read's alias is renamed; nothing else.
-- COORD addition (iii), same path (10 Dec 2026): the fees qualifier row rule (security.mapping_sample_row_rule_v2) required fees.basis_patterns even for a
--   per-period fee; it now proves a period outside the annual family as D74 does (security.d74_fee_period_proved_v1, reader rule fees.period_patterns).
--   And the fee list's source agreement (security.fee_schedule_source_register_v1) compares an annual admitted fee with a per-period list fee through the
--   registration's periods_per_year (within 1, as its other comparisons), for the agreement check only: fees stay as printed.
-- COORD addition (B): the row rule proved a fee's year with security.d74_year_source_v1 (no reader job), so mapping_year_context never proved it; it now
--   uses security.d74_year_source_v2 with the sample's reader job, the same year proof as D74.
-- Replaces: security.mapping_sample_row_rule_v2 (pg_get_functiondef md5 6d5b4803d79928765d3ecae8e9a212ad), security.fee_schedule_source_register_v1
--   (481db74d9338ece5cc60d7202f63bb5b): one exact edit each.
-- Replaces: public.svc_fee_schedule_apply_verified_v1 (pg_get_functiondef md5 627c0b6028016934d387db40680877f1), public.svc_fee_schedule_registrations_v2
--   (d56fa23f9d9f0c4809383b05ee1ffbb0), public.svc_fee_schedule_apply (8f8efc0ebc943498ec054629f69cd49f): exact edits, each found once.
-- Retires: nothing.
-- Guards: md5 pre-checks, edit points found exactly once, read-back below. G1: no job. G2: no operational value. G3: no consumer object. No spend. No
--   catalogue value (no list, header, currency word or amount). Nothing is dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $pre$ begin
  if md5(pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure)) <> '627c0b6028016934d387db40680877f1' then
    raise exception 'v7.2 close item 3 pre-check: public.svc_fee_schedule_apply_verified_v1 is not the expected live body';
  end if;
  if md5(pg_get_functiondef('public.svc_fee_schedule_registrations_v2(boolean)'::regprocedure)) <> 'd56fa23f9d9f0c4809383b05ee1ffbb0' then
    raise exception 'v7.2 close item 3 pre-check: public.svc_fee_schedule_registrations_v2 is not the expected live body';
  end if;
  if md5(pg_get_functiondef('security.mapping_sample_row_rule_v2(uuid,uuid,integer,jsonb,jsonb,jsonb)'::regprocedure)) <> '6d5b4803d79928765d3ecae8e9a212ad' then
    raise exception 'v7.2 close item 3 pre-check: security.mapping_sample_row_rule_v2 is not the expected live body';
  end if;
  if md5(pg_get_functiondef('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure)) <> '481db74d9338ece5cc60d7202f63bb5b' then
    raise exception 'v7.2 close item 3 pre-check: security.fee_schedule_source_register_v1 is not the expected live body';
  end if;
  if md5(pg_get_functiondef('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure)) <> '8f8efc0ebc943498ec054629f69cd49f' then
    raise exception 'v7.2 close item 3 pre-check: public.svc_fee_schedule_apply is not the expected live body';
  end if;
end $pre$;

alter table pipeline.fee_schedule_registrations add column if not exists amount_header_quote text
  constraint fee_schedule_registrations_amount_header_len check (amount_header_quote is null or length(amount_header_quote) between 4 and 300);
comment on column pipeline.fee_schedule_registrations.amount_header_quote is
  'CF-247 v7.2 close item 3: the amount column header exactly as the list prints it, when the header names the currency and the cells print bare amounts (with bare_amounts = true). Set by security.fee_schedule_registration_amount_header_set_v1.';

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('fees', 'schedule_currency_header_patterns', 'Fee list currency header',
        'Regular expressions (case ignored). A registered fee list whose amount column header (amount_header_quote) matches one names its currency there, so its cells may print bare amounts. No value: a bare amount is never read.',
        'regex_list', null, 0, 'patterns', 'public.svc_fee_schedule_apply_verified_v1 (security.fee_schedule_header_currency_ok_v1)', true, 21, 'v7.2 close item 3')
on conflict (field, rule_key) do nothing;

-- the declared header is the printed one, names the currency by the provider's rule and names no foreign currency
create or replace function security.fee_schedule_header_currency_ok_v1(p_provider uuid, p_declared text, p_printed text) returns boolean
language sql stable security definer set search_path to ''
as $function$
  select coalesce(btrim(p_declared), '') <> '' and p_printed is not null
     and regexp_replace(btrim(p_printed), '\s+', ' ', 'g') = regexp_replace(btrim(p_declared), '\s+', ' ', 'g')
     and exists (select 1 from jsonb_array_elements_text(
                   case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'schedule_currency_header_patterns', null)) = 'array'
                        then security.reader_rule_v1(p_provider, 'fees', 'schedule_currency_header_patterns', null) else '[]'::jsonb end) r
                  where btrim(r) <> '' and p_declared ~* r)
     and not coalesce(p_declared ~* security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'foreign_currency_codes', null), 'literal_words'), false)
$function$;
revoke all on function security.fee_schedule_header_currency_ok_v1(uuid, text, text) from public, anon, authenticated, service_role;
comment on function security.fee_schedule_header_currency_ok_v1(uuid, text, text) is
  'CF-247 v7.2 close item 3: true when a fee list''s declared amount column header is the one printed on the stored document, names the currency by the provider''s reader rule fees.schedule_currency_header_patterns and names no foreign currency code.';

-- the route that sets a list's header (and bare_amounts), logged and reversible
create or replace function security.fee_schedule_registration_amount_header_set_v1(p_schedule text, p_header text, p_reason text) returns jsonb
language plpgsql security definer set search_path to ''
as $function$
declare v_before jsonb; v_after jsonb; v_h text := nullif(regexp_replace(btrim(coalesce(p_header, '')), '\s+', ' ', 'g'), '');
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then  -- fixed: role rule
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  select jsonb_build_object('bare_amounts', r.bare_amounts, 'amount_header_quote', r.amount_header_quote) into v_before
    from pipeline.fee_schedule_registrations r where r.schedule_key = p_schedule for update;
  if v_before is null then raise exception 'INVALID_INPUT: no such fee list registration' using errcode = '22023'; end if;
  update pipeline.fee_schedule_registrations r
     set amount_header_quote = v_h, bare_amounts = (v_h is not null) or (r.bare_amounts and r.amount_header_quote is null), updated_at = now(),
         reason = left(btrim(p_reason), 500)
   where r.schedule_key = p_schedule
  returning jsonb_build_object('bare_amounts', r.bare_amounts, 'amount_header_quote', r.amount_header_quote) into v_after;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('fees', 'fee_schedule_amount_header', p_schedule,
          jsonb_build_object('before', v_before, 'after', v_after, 'reason', btrim(p_reason), 'change_ref', 'CF-247 v7.2 close item 3',
                             'reverse', format('select security.fee_schedule_registration_amount_header_set_v1(%L, %L, <reason>)', p_schedule, v_before->>'amount_header_quote')),
          auth.uid());
  return jsonb_build_object('ok', true, 'schedule', p_schedule, 'before', v_before, 'after', v_after);
end $function$;
revoke all on function security.fee_schedule_registration_amount_header_set_v1(text, text, text) from public, anon, authenticated, service_role;
comment on function security.fee_schedule_registration_amount_header_set_v1(text, text, text) is
  'CF-247 v7.2 close item 3: sets (or, with null, clears) a fee list registration''s amount column header and bare_amounts, logged with before, after, reason and the reverse.';

-- exact edits, each found once
do $edit$
declare e record; v_def text;
begin
  for e in select * from (values
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)',
     $o$  courses uuid[];
begin
$o$,
     $n$  courses uuid[];
  v_hdr_ok boolean := false;  -- v7.2 close item 3: the list's declared currency header is printed and names the currency
begin
$n$),
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)',
     $o$  with inputs as (
$o$,
     $n$  -- v7.2 close item 3: a registration that declares bare amounts under a currency header reads a row's amount without "$" only when every row carries
  -- the header the reader found printed on the same stored document (amount_header), equal to the declared one, and it names the currency by the
  -- provider's reader rule fees.schedule_currency_header_patterns and names no foreign currency code
  v_hdr_ok := coalesce(reg.bare_amounts, false) and reg.amount_header_quote is not null
    and coalesce(security.fee_schedule_header_currency_ok_v1(fee_source.provider_id, reg.amount_header_quote,
          (select min(x->>'amount_header') from jsonb_array_elements(p_rows) x
            having count(distinct x->>'amount_header') = 1 and count(x->>'amount_header') = count(*))), false);
  with inputs as (
$n$),
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)',
     $o$  where x.quote ~ ('\m'||x.course_cricos||'\M') and replace(x.quote,',','') ~
    ('[$][[:space:]]*'||security.fee_amount_forms_rx_v1(x.printed_amount,fee_source.provider_id))
$o$,
     $n$  where x.quote ~ ('\m'||x.course_cricos||'\M') and (replace(x.quote,',','') ~
    ('[$][[:space:]]*'||security.fee_amount_forms_rx_v1(x.printed_amount,fee_source.provider_id))
    -- v7.2 close item 3: a bare amount standing alone, under the declared and printed currency header
    or (v_hdr_ok and replace(x.quote,',','') ~ ('(^|[^0-9.])'||security.fee_amount_forms_rx_v1(x.printed_amount,fee_source.provider_id))))
$n$),
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)',
     $o$      'quote',f.into_witness,'year_context',p_year_context,
$o$,
     $n$      'quote',f.into_witness,'year_context',p_year_context,'amount_header',case when v_hdr_ok then reg.amount_header_quote end,  -- v7.2 close item 3
$n$),
    ('public.svc_fee_schedule_registrations_v2(boolean)',
     $o$'bareAmounts', case when r.bare_amounts then true end,$o$,
     $n$'bareAmounts', case when r.bare_amounts then true end, 'amountHeader', r.amount_header_quote,$n$),
    -- COORD addition (iii): a per-period fee in the qualifier's sample is proved by fees.period_patterns, as D74 proves it
    ('security.mapping_sample_row_rule_v2(uuid,uuid,integer,jsonb,jsonb,jsonb)',
     $o$        when not (f.per_raw = any (v_periods)) or not coalesce(f.q ~* v_basis_rx, false)
$o$,
     $n$        when not (f.per_raw = any (v_periods))
          or (security.fee_basis_family_v1(f.per_raw) is not distinct from 'annual' and not coalesce(f.q ~* v_basis_rx, false))
          -- v7.2 close (COORD addition iii): a period outside the annual family is proved by its own wording (fees.period_patterns), as D74 does
          or (security.fee_basis_family_v1(f.per_raw) is distinct from 'annual' and not coalesce(security.d74_fee_period_proved_v1(p_provider, f.per_raw, f.q, null), false))
$n$),
    -- COORD addition (iii): the source agreement compares an annual admitted fee with a per-period list fee through periods_per_year
    ('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)',
     $o$       (f.amount=b.amount or abs(f.amount-b.amount*y.years)<=1))),false)) agreed$o$,
     $n$       (f.amount=b.amount or abs(f.amount-b.amount*y.years)<=1))
    -- v7.2 close (COORD addition iii): an annual admitted fee and a per-period list fee agree through the registration's periods_per_year (the check only;
    -- fees stay as printed)
    or (security.fee_basis_family_v1(f.basis)='annual' and security.fee_basis_family_v1(reg.fee_period) is distinct from 'annual'
        and coalesce(reg.periods_per_year,0)>0 and abs(f.amount-b.amount*reg.periods_per_year)<=1)),false)) agreed$n$),
    -- COORD addition (B): the row rule proves the year as D74 does (with the reader job, so mapping_year_context counts)
    ('security.mapping_sample_row_rule_v2(uuid,uuid,integer,jsonb,jsonb,jsonb)',
     $o$security.d74_year_source_v1(p_provider, p_year, v_year_sources, f.q, f.url, f.t) is null then 'target_year_unproved'$o$,
     $n$security.d74_year_source_v2(p_provider, p_job, p_year, v_year_sources, f.q, f.url, f.t) is null then 'target_year_unproved'$n$),
    -- COORD addition: the registration read's alias no longer shadows the loop variable r (42702)
    ('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)',
     $o$  select r.* into v_reg from pipeline.fee_schedule_registrations r where r.schedule_key=p_schedule and r.fee_year=p_fee_year
     and upper(btrim(r.provider_cricos))=upper(btrim(p_provider_cricos));
$o$,
     $n$  select fr.* into v_reg from pipeline.fee_schedule_registrations fr where fr.schedule_key=p_schedule and fr.fee_year=p_fee_year
     and upper(btrim(fr.provider_cricos))=upper(btrim(p_provider_cricos));  -- v7.2 close (COORD addition): alias fr, not the loop variable r (42702)
$n$)
  ) x(sig, old_text, new_text)
  loop
    v_def := pg_get_functiondef(e.sig::regprocedure);
    if (length(v_def) - length(replace(v_def, e.old_text, ''))) / length(e.old_text) <> 1 then
      raise exception 'v7.2 close item 3: an edit point of % is not found exactly once: %', e.sig, left(e.old_text, 80);
    end if;
    execute replace(v_def, e.old_text, e.new_text);
    if position(e.new_text in pg_get_functiondef(e.sig::regprocedure)) = 0 then raise exception 'v7.2 close item 3: edit not applied to %', e.sig; end if;
  end loop;
end $edit$;

-- read back (in this transaction): no rule row, no bare amount; the printed header must equal the declared one; a foreign code is refused
do $post$
declare v_p uuid;
begin
  select p.id into v_p from catalogue.providers p
   where security.reader_rule_v1(p.id, 'fees', 'schedule_currency_header_patterns', null) is null order by p.id limit 1;
  if security.fee_schedule_header_currency_ok_v1(v_p, 'Fee (X)', 'Fee (X)') then
    raise exception 'v7.2 close item 3 read-back: a header is accepted with no currency header rule';
  end if;
  if exists (select 1 from pipeline.fee_schedule_registrations r where r.amount_header_quote is not null) then
    raise exception 'v7.2 close item 3 read-back: a registration has a header before configuration';
  end if;
  -- the writer runs past its registration read (it stops later, at the missing source, not at 42702); nothing is written (savepoint)
  begin
    perform public.svc_fee_schedule_apply('00000Z', 1900, 'x', 'https://x.invalid/', repeat('0', 64), 'v72close_probe', '[]'::jsonb);
  exception when others then
    if sqlstate = '42702' or sqlerrm not like 'no qualified fee schedule source for provider %' then
      raise exception 'v7.2 close item 3 read-back: public.svc_fee_schedule_apply still fails at its registration read (% %)', sqlstate, sqlerrm;
    end if;
  end;
end $post$;
