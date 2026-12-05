-- CF-247 s1655 executed cases. Runs only inside a rolled-back rehearsal after 20261213100500. Every map, plan and run here rolls back; no request leaves.
create temp table s1655_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare mon uuid := '543b87b8-f0dd-4bc7-80d6-76252cfaabec'; r jsonb; s jsonb; v_map uuid; c1 record; c2 record; v_site text; t0 timestamptz; v_ms int; v_urls text[]; v_old uuid;
begin
  select lower(regexp_replace(regexp_replace(website, '^https?://', '', 'i'), '^www\.|[/:?#].*$', '', 'g')) into v_site from catalogue.providers where id = mon;
  -- 1 a stuck map ('starting' past site_map.stale_minutes, like baaa624a) is closed as stale before a new one starts
  r := security.ondemand_site_map_v1(mon, array['/s1655-a'], 's1655 rolled-back test', 'claude_session', null);
  v_old := (r->>'map_id')::uuid;
  update pipeline.university_site_maps set started_at = now() - interval '30 minutes' where id = v_old;
  r := security.ondemand_site_map_v1(mon, array['/s1655-a'], 's1655 rolled-back test again', 'claude_session', null);
  v_map := (r->>'map_id')::uuid;
  insert into s1655_t values (1, 'a stuck map is closed as STALE (credit settled) and a new map starts',
    v_map <> v_old and r->>'state' = 'starting' and (select state from pipeline.university_site_maps where id = v_old) = 'failed'
    and (select refused from pipeline.university_site_maps where id = v_old) like 'STALE:%', r);
  -- 2 the answer at Monash's size: about 5,000 addresses with every active course's code and slug, inside a few seconds
  select id, lower(course_code) code into c1 from catalogue.courses where provider_id = mon and lifecycle_status = 'active' and lower(course_code) ~ '^[a-z0-9]{4,}$' limit 1;
  select id, trim(both '-' from regexp_replace(lower(coalesce(canonical_title, display_title)), '[^a-z0-9]+', '-', 'g')) slug into c2 from catalogue.courses co
   where provider_id = mon and lifecycle_status = 'active' and id <> c1.id
     and (select count(*) from catalogue.courses x where x.provider_id = mon and x.lifecycle_status = 'active'
            and trim(both '-' from regexp_replace(lower(coalesce(x.canonical_title, x.display_title)), '[^a-z0-9]+', '-', 'g')) = trim(both '-' from regexp_replace(lower(coalesce(co.canonical_title, co.display_title)), '[^a-z0-9]+', '-', 'g'))) = 1 limit 1;
  v_urls := array(select 'https://www.' || v_site || '/s1655-a/page-' || g from generate_series(1, 4000) g)
            || array(select 'https://www.' || v_site || '/s1655-a/courses/' || lower(co.course_code) from catalogue.courses co where co.provider_id = mon and co.lifecycle_status = 'active' and co.course_code is not null limit 900)
            || array['https://www.' || v_site || '/s1655-a/find-a-course/' || c1.code || '#top', 'https://www.' || v_site || '/s1655-a/courses/' || c2.slug,
                     'https://www.' || v_site || '/s1655-a/fees/international', 'https://www.' || v_site || '/s1655-a/academic-calendar/2027', 'https://www.example.com/s1655-a/' || c1.code];
  t0 := clock_timestamp();
  s := public.svc_ondemand_site_map_store_v1(v_map, v_urls, 1, null);
  v_ms := extract(milliseconds from clock_timestamp() - t0)::int + 1000 * extract(epoch from date_trunc('second', clock_timestamp() - t0))::int;
  insert into s1655_t values (2, 'the answer for about 5,000 addresses is stored inside 4 seconds; code, slug, fee list and calendar planned; off-site left out',
    (s->>'ok')::boolean and v_ms < 4000 and (s->>'on_site')::int = cardinality(v_urls) - 1
    and exists (select 1 from pipeline.university_fetch_plans p where p.map_id = v_map and p.course_id = c1.id and p.match_by = 'code')
    and exists (select 1 from pipeline.university_fetch_plans p where p.map_id = v_map and p.course_id = c2.id and p.match_by = 'title_slug')
    and exists (select 1 from pipeline.university_fetch_plans p where p.map_id = v_map and p.kind = 'fee_list')
    and exists (select 1 from pipeline.university_fetch_plans p where p.map_id = v_map and p.kind = 'calendar')
    and not exists (select 1 from pipeline.university_fetch_plans p where p.map_id = v_map and p.url like '%/page-%'),
    s || jsonb_build_object('ms', v_ms, 'urls', cardinality(v_urls), 'code', c1.code, 'slug', c2.slug));
  insert into s1655_t values (3, 'md5s', true, jsonb_build_object(
    'store', md5(pg_get_functiondef('public.svc_ondemand_site_map_store_v1(uuid,text[],numeric,text)'::regprocedure)),
    'map', md5(pg_get_functiondef('security.ondemand_site_map_v1(uuid,text[],text,text,uuid)'::regprocedure))));
end $t$;
