-- CF-247 s2016: preview of the Newcastle central term deadline proofs on the jobs that read the C1 course pages (rolled back)
do $test$
declare v jsonb;
begin
  select jsonb_object_agg(k, n) into v from (
    select p.reason k, count(*) n
      from unnest(array['bbe1ab45-1efe-4a23-8a5c-781bfd03c63a','49037127-2afc-47d4-aba9-3cd13eb91738','4ce8161f-5a9f-429d-b972-0f7e8d863613',
                        '12792f6d-de6d-43dc-a893-68edf392a828','6b6cd8b9-2415-4f4f-9ed4-6ca128c77836','a15eb17e-ad27-45c9-a680-5279c4392fad']::uuid[]) j
      cross join lateral security.d74_deadline_central_proofs_v1('1822b40a-8b13-44dc-8c37-106ae31bb447', j, 2027) p group by 1) z;
  raise exception 'CF-DBTEST-PASSED s2016 reasons=%', v;
end $test$;
