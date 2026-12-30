-- Guards: a rolled-back look at the reporting year turning (S1-Build-2, 30 Dec 2026): the reporting year is the Melbourne calendar year plus d74.intake_reporting_year_ahead. One more on the
-- setting gives today the year the platform will use from 1 January by itself. Reads what the feeds and the coverage section then say. Ends with CF-DBTEST-PASSED; nothing is kept.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare v_user uuid; u record; a jsonb; b jsonb; x jsonb; y jsonb; v_c text[]; v_out text := ''; v_code text; ya int; yb int; v_sum text; r text; v_job int;
begin
  for u in select id from auth.users order by created_at loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', u.id, 'role', 'authenticated')::text, true);
    if coalesce(security.current_role_rank(), 0) >= 3 then v_user := u.id; exit; end if;
  end loop;
  select array_agg(z.course_code) into v_c from (select distinct on (c.provider_id) c.course_code from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id and c.lifecycle_status = 'active' join search.course_documents d on d.course_id = c.id
    where f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.audience = 'international' and f.fee_year = 2027 order by c.provider_id, md5(c.id::text) limit 5) z;
  ya := security.d74_reporting_year_v1(); a := public.admin_course_delivery_v1('coverage');
  select jsonb_object_agg(k, public.website_v3_course(k) #> '{item,tuition}') into x from unnest(v_c) k;
  update pipeline.platform_toolset_settings set value = to_jsonb((value #>> '{}')::int + 1) where toolset_key = 'pipeline' and key = 'd74.intake_reporting_year_ahead';
  yb := security.d74_reporting_year_v1(); b := public.admin_course_delivery_v1('coverage');
  select jsonb_object_agg(k, public.website_v3_course(k) #> '{item,tuition}') into y from unnest(v_c) k;
  foreach v_code in array v_c loop
    v_out := v_out || format('%s: %s %s "%s" -> %s "%s"; ', v_code, x->v_code->>'year', x->v_code->>'year_status', coalesce(x->v_code->>'year_label', ''), y->v_code->>'year_status', coalesce(y->v_code->>'year_label', ''));
  end loop;
  select string_agg(format('%s %s -> %s', (array['description','link','fees','starts','entry','english','scholarships'])[i + 1], p, q), ', ' order by i) into v_sum from (
    select i, (select sum((c->'filled'->>i)::int) from jsonb_array_elements(a) c where c->>'scope' = 'international') p, (select sum((c->'filled'->>i)::int) from jsonb_array_elements(b) c where c->>'scope' = 'international') q from generate_series(0, 6) i) z;
  raise exception 'CF-DBTEST-PASSED s2322: reporting year % -> %; coverage of international courses, filled: %; complete % -> %; tuition on Website v3: %', ya, yb, v_sum,
    (select sum((c->>'complete')::int) from jsonb_array_elements(a) c where c->>'scope' = 'international'), (select sum((c->>'complete')::int) from jsonb_array_elements(b) c where c->>'scope' = 'international'), v_out;
end $t$;
