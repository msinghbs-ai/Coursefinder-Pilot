-- CF-247 s1753 executed cases. Runs only inside a rolled-back rehearsal after 20261213153000. The map row, window and request roll back.
create temp table s1753_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare aut uuid := '39301fa8-bff2-4389-bbcd-32d8415fae04'; r jsonb; e text; n int;
begin
  r := security.first_party_sitemap_v1(aut, 'www.aut.ac.nz', 's1753 rehearsal', 'claude_session');
  insert into s1753_t values (1, 'AUT: a $0 first-party sitemap map row, no reservation, window open', r->>'state' = 'starting'
     and exists (select 1 from pipeline.university_site_maps m where m.id = (r->>'map_id')::uuid and m.requested_via = 'first_party_sitemap' and m.reservation_key is null and m.root_url = 'https://www.aut.ac.nz/sitemap.xml'), r);
  n := public.svc_site_map_sources_v1((r->>'map_id')::uuid, '[{"url":"https://www.aut.ac.nz/sitemap.xml","kind":"index","sha256":"0000000000000000000000000000000000000000000000000000000000000000","storage_path":"layer2/sitemaps/x.xml.gz","locs":3}]'::jsonb);
  r := public.svc_ondemand_site_map_store_v1((r->>'map_id')::uuid, array['https://www.aut.ac.nz/courses/bachelor-of-business', 'https://example.com/x'], 0, null);
  insert into s1753_t values (2, 'sources recorded; the existing store keeps own-site addresses and closes the window', n = 1 and (r->>'ok')::boolean, r);
  e := null; begin perform security.first_party_sitemap_v1(aut, 'example.com', 's1753', 'claude_session'); exception when others then e := sqlerrm; end;
  insert into s1753_t values (3, 'another host is refused', e like 'INVALID_INPUT:%', jsonb_build_object('e', e));
  insert into s1753_t values (4, 'md5', true, jsonb_build_object('fn', md5(pg_get_functiondef('security.first_party_sitemap_v1(uuid,text,text,text)'::regprocedure)),
     'svc', md5(pg_get_functiondef('public.svc_site_map_sources_v1(uuid,jsonb)'::regprocedure))));
end $t$;
