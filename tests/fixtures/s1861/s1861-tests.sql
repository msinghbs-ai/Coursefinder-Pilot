-- CF-247 s1861 executed cases. Runs only inside a rolled-back rehearsal after 20261213293500.
create temp table s1861_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare r record; prov uuid := '349da14b-66b1-4c57-9dfd-6f9c36412432'; job uuid := '306b9798-fe68-444c-a0b3-d3c66fe19b4b';
begin
  select p.reason, p.amount into r from security.d74_fee_proofs_v1(prov, job, 2027) p where p.evidence_id = 'e9d439e5-abfd-4583-a6e3-a19b85b3c73e';
  insert into s1861_t values (1, 'Swinburne 061755G: "$34,432.50" now proves 34432.5 (no longer AUD_VALUE_NOT_IN_QUOTE)',
    r.reason is distinct from 'AUD_VALUE_NOT_IN_QUOTE', jsonb_build_object('reason', r.reason, 'amount', r.amount));
  insert into s1861_t values (2, 'the other rows of the same job keep their reasons apart from cents amounts (none newly refused)',
    not exists (select 1 from security.d74_fee_proofs_v1(prov, job, 2027) p where p.reason = 'AUD_VALUE_NOT_IN_QUOTE' and p.amount = trunc(p.amount)
                  and replace(p.quote, ',', '') ~ (trunc(p.amount)::text || '(?![0-9])')),
    (select jsonb_object_agg(coalesce(reason, 'ok'), c) from (select p.reason, count(*) c from security.d74_fee_proofs_v1(prov, job, 2027) p group by 1) z));
  insert into s1861_t values (3, 'the pattern: 34432.5 matches "$34432.50" and "$34432.5", not "$34432.55"; 34432 matches "$34432.00", not "$34432.50"',
    '$34432.50' ~* ('[$]' || '34432[.]5' || '0?' || '(?![0-9.])') and '$34432.5' ~* ('[$]34432[.]50?(?![0-9.])') and not ('$34432.55' ~* '[$]34432[.]50?(?![0-9.])')
    and '$34432.00' ~* '[$]34432([.]00)?(?![0-9.])' and not ('$34432.50' ~* '[$]34432([.]00)?(?![0-9.])'), '{}'::jsonb);
end $t$;
