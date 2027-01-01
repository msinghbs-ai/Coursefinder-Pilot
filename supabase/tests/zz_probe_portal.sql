-- Guards: read-only diagnosis of the deployed Portal test of 1 Jan 2027 (run 53062311320); rolled back; not for merge
do $t$
declare u record; r jsonb; q text; o text := '';
begin
  for u in select id from auth.users order by created_at loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', u.id, 'role', 'authenticated')::text, true);
    exit when coalesce(security.current_role_rank(), 0) >= 2;
  end loop;
  foreach q in array array['Melbourne under $40,000/year', 'Melbourne', 'Bachelor of Nursing Melbourne', 'Sydney under $40,000/year'] loop
    r := public.portal_course_search_v2(jsonb_build_object('q', q, 'query', q));
    o := o || format(E'| %s: exact %s (total %s) alt %s understood %s 1st %s st %s', q, jsonb_array_length(coalesce(r->'exact', '[]')), r->>'exact_total', r->>'alternatives_total', left((r->'understood')::text, 500), left((r->'exact'->0)::text, 500), r->>'statement');
  end loop;
  if o <> '' then raise exception 'PROBE %', o; end if;
  raise exception 'CF-DBTEST-PASSED nothing read';
end $t$;
