-- Guards: CF-247 s2370 FeeReadback-FirstYearBasis (COORD-S1 release 659). Run after its own migration, then rolled back. Reads live rows and both v3 feeds; the changed rows of (C) are undone.
--   (A) live fees of the year most live fees carry (so the test says the same on either side of New Year) whose basis the v2 wording does not know are read back as showing, at two universities or more;
--   (B) a sample of every other basis is read back as before the change (the old comparison is written out here);
--   (C) a headline with another amount, year, currency or basis, and a fee that was changed behind the feed's back, are still refused.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare x record; r jsonb; h jsonb; v_n int := 0; v_ok int := 0; v_p uuid[] := '{}'; v_miss text[] := '{}'; v_say text[] := '{}'; v_old boolean; v_b int := 0;
begin
  for x in select * from (select f.id, f.course_id, c.provider_id, p.canonical_name, c.course_code, row_number() over (partition by c.provider_id order by md5(f.id::text)) rn
              from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id and c.lifecycle_status = 'active' and c.course_code is not null join catalogue.providers p on p.id = c.provider_id and p.publication_status = 'published' and p.lifecycle_status = 'active'
             where f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.audience in ('international', 'all') and f.fee_year = (select mode() within group (order by q.fee_year) from catalogue.course_fees q where q.status = 'active' and q.fee_type = 'provider_current_tuition')
               and api.website_v2_fee_basis(f.basis) = 'unspecified' and f.basis <> 'unspecified') z where rn <= 8 loop
    r := security.fee_readback_v2(x.id); v_n := v_n + 1;
    if r->>'class' = 'showing' then v_ok := v_ok + 1; if not x.provider_id = any (v_p) then v_p := v_p || x.provider_id; end if;
    else v_miss := v_miss || (x.canonical_name || ' ' || x.course_code || ' ' || (r->>'reason')); end if;
  end loop;
  if cardinality(v_p) < 2 or v_ok * 10 < v_n * 9 then raise exception '(A) % of % showing, at % universities; not: %', v_ok, v_n, cardinality(v_p), v_miss; end if;
  v_say := v_say || format('(A) %s of %s fees showing at %s universities%s', v_ok, v_n, cardinality(v_p), case when cardinality(v_miss) > 0 then '; not: ' || array_to_string(v_miss, ', ') else '' end);

  for x in select * from (select f.course_id, f.fee_year, f.basis, c.course_code, row_number() over (partition by f.basis order by md5(f.id::text)) rn from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id and c.lifecycle_status = 'active' and c.course_code is not null
             where f.status = 'active' and f.fee_type = 'provider_current_tuition' and api.website_v2_fee_basis(f.basis) <> 'unspecified') z where rn <= 6 loop
    h := public.website_v3_course(x.course_code, 'IN') #> '{item,tuition}';
    v_old := coalesce(jsonb_typeof(h) = 'object' and (h->>'year')::int >= x.fee_year and exists (select from catalogue.course_fees q where q.course_id = x.course_id and q.status = 'active' and q.fee_type = 'provider_current_tuition'
               and q.fee_year = (h->>'year')::int and q.amount = (h->>'amount')::numeric and trim(q.currency_code) = h->>'currency' and api.website_v2_fee_basis(q.basis) = h->>'basis'), false);
    if v_old and not security.fee_headline_current_v1(x.course_id, x.fee_year, h) then raise exception '(B) % was accepted and is not now', x.course_code; end if;
    if not v_old and security.fee_headline_current_v1(x.course_id, x.fee_year, h) and not exists (select 1 from catalogue.course_fees q where q.course_id = x.course_id and q.status = 'active' and q.basis = h->>'basis' and q.amount = (h->>'amount')::numeric) then
      raise exception '(B) % is accepted without a fee of that basis', x.course_code; end if;
    v_b := v_b + 1;
  end loop;
  v_say := v_say || format('(B) %s fees of the other bases as before', v_b);

  select f.id, f.course_id, f.fee_year, f.amount, trim(f.currency_code) cur, f.basis into x from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id where c.provider_id = v_p[1] and f.status = 'active' and f.fee_type = 'provider_current_tuition'
     and api.website_v2_fee_basis(f.basis) = 'unspecified' and f.basis <> 'unspecified' and security.fee_readback_v2(f.id)->>'class' = 'showing' limit 1;
  h := jsonb_build_object('year', x.fee_year, 'amount', x.amount, 'currency', x.cur, 'basis', x.basis);
  if not security.fee_headline_current_v1(x.course_id, x.fee_year, h) then raise exception '(C) the fee''s own headline is refused'; end if;
  if security.fee_headline_current_v1(x.course_id, x.fee_year, h || jsonb_build_object('amount', x.amount + 1)) or security.fee_headline_current_v1(x.course_id, x.fee_year, h || jsonb_build_object('year', x.fee_year + 5))
     or security.fee_headline_current_v1(x.course_id, x.fee_year + 1, h) or security.fee_headline_current_v1(x.course_id, x.fee_year, h || '{"currency": "XXX"}') or security.fee_headline_current_v1(x.course_id, x.fee_year, h || '{"basis": "annual"}')
     or security.fee_headline_current_v1(x.course_id, x.fee_year, h - 'basis') or security.fee_headline_current_v1(x.course_id, x.fee_year, null) then raise exception '(C) a headline that is not this fee is accepted'; end if;
  v_say := v_say || '(C) another amount, year, currency or basis: refused'::text;
  raise exception 'CF-DBTEST-PASSED s2370: %', array_to_string(v_say, ' | ');
end $t$;
