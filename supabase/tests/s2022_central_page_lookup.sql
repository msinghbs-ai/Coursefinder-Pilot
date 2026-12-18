-- CF-247 s2022: the central proofs for one Newcastle job return within the statement limit and keep their result (rolled back)
do $test$
declare n int; v int;
begin
  select count(*), count(*) filter (where reason = 'ROW_VERIFIED') into n, v
    from security.d74_deadline_central_proofs_v1('1822b40a-8b13-44dc-8c37-106ae31bb447', 'bbe1ab45-1efe-4a23-8a5c-781bfd03c63a', 2027);
  if n = 0 then raise exception 's2022: no proof rows'; end if;
  raise exception 'CF-DBTEST-PASSED s2022 rows=% verified=%', n, v;
end $test$;
