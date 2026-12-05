-- CF-247 s1654 executed cases. Runs only inside a rolled-back rehearsal after 20261213100000. Every map, plan, run and relay here rolls back; no request leaves.
create temp table s1654_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare mon uuid := '543b87b8-f0dd-4bc7-80d6-76252cfaabec'; ade uuid := 'de2201a1-69ee-40ff-b6aa-0e54e535e6c0'; r jsonb; s jsonb; v_map uuid; c1 record; c2 record; v_site text; ok boolean; v_run jsonb;
begin
  select lower(regexp_replace(regexp_replace(website, '^https?://', '', 'i'), '^www\.|[/:?#].*$', '', 'g')) into v_site from catalogue.providers where id = mon;
  -- 1 the map request: own site, one credit reserved, starting
  r := security.ondemand_site_map_v1(mon, null, 's1654 rolled-back test', 'claude_session', null);
  v_map := (r->>'map_id')::uuid;
  insert into s1654_t values (1, 'site map request: own site, one credit reserved, starting', r->>'state' = 'starting' and (r->>'reserved')::int = 1 and r->>'url' = 'https://www.' || v_site, r);
  -- 2 the answer fills the plan: code, title slug, fee list, calendar; off-site and unclassified addresses left out
  select id, lower(course_code) code into c1 from catalogue.courses where provider_id = mon and lifecycle_status = 'active' and lower(course_code) ~ '^[a-z0-9]{4,}$' limit 1;
  select id, trim(both '-' from regexp_replace(lower(coalesce(canonical_title, display_title)), '[^a-z0-9]+', '-', 'g')) slug into c2 from catalogue.courses co
   where provider_id = mon and lifecycle_status = 'active' and id <> c1.id
     and (select count(*) from catalogue.courses x where x.provider_id = mon and x.lifecycle_status = 'active'
            and trim(both '-' from regexp_replace(lower(coalesce(x.canonical_title, x.display_title)), '[^a-z0-9]+', '-', 'g')) = trim(both '-' from regexp_replace(lower(coalesce(co.canonical_title, co.display_title)), '[^a-z0-9]+', '-', 'g'))) = 1 limit 1;
  s := public.svc_ondemand_site_map_store_v1(v_map, array[
         'https://www.' || v_site || '/study/courses/find-a-course/' || c1.code || '#top',
         'https://www.' || v_site || '/courses/' || c2.slug,
         'https://www.' || v_site || '/study/fees-scholarships/international-fees',
         'https://handbook.' || v_site || '/academic-calendar/2027',
         'https://www.example.com/' || c1.code,
         'https://www.' || v_site || '/news/a-story'], 1, null);
  insert into s1654_t values (2, 'map answer: plan rows by code, title slug, fee list, calendar; off-site and other addresses left out',
    (s->>'ok')::boolean and (s->>'on_site')::int = 5 and (s->>'planned')::int = 4
    and exists (select 1 from pipeline.university_fetch_plans p where p.map_id = v_map and p.kind = 'course' and p.course_id = c1.id and p.match_by = 'code')
    and exists (select 1 from pipeline.university_fetch_plans p where p.map_id = v_map and p.kind = 'course' and p.course_id = c2.id and p.match_by = 'title_slug')
    and exists (select 1 from pipeline.university_fetch_plans p where p.map_id = v_map and p.kind = 'fee_list')
    and exists (select 1 from pipeline.university_fetch_plans p where p.map_id = v_map and p.kind = 'calendar')
    and (select state from pipeline.university_site_maps where id = v_map) = 'done', s || jsonb_build_object('code', c1.code, 'slug', c2.slug));
  -- 3 a second request within fetch.remap_days reuses the map
  r := security.ondemand_site_map_v1(mon, null, 's1654 rolled-back test again', 'claude_session', null);
  insert into s1654_t values (3, 'a map within fetch.remap_days is reused', (r->>'reused')::boolean and (r->>'map_id')::uuid = v_map, r);
  -- 4 a run: each module's mapping version or 'no mapping'; the map joined to the run
  v_run := security.university_run_start_v1(ade, 's1654 rolled-back test');
  insert into s1654_t values (4, 'run start: modules recorded (no mapping where none), map started for the run',
    v_run->'modules'->>'english' = 'no mapping' and v_run->'modules'->'fees' = '6'::jsonb and v_run->'map'->>'state' in ('starting', 'refused')
    and exists (select 1 from pipeline.university_runs u where u.id = (v_run->>'run')::uuid and u.trigger = 'on_demand')
    and (v_run->'map'->>'state' = 'refused' or exists (select 1 from pipeline.university_site_maps m where m.run_id = (v_run->>'run')::uuid)), v_run);
  -- 5 a failed map fails the run with its code
  if v_run->'map'->>'state' = 'starting' then
    s := public.svc_ondemand_site_map_store_v1((v_run->'map'->>'map_id')::uuid, null, 0, 'FIRECRAWL_MAP_502');
    ok := (select state from pipeline.university_runs where id = (v_run->>'run')::uuid) = 'failed'
          and exists (select 1 from pipeline.university_run_steps x where x.run_id = (v_run->>'run')::uuid and x.step = 'map' and x.detail->>'error' = 'FIRECRAWL_MAP_502');
  else ok := true; end if;
  insert into s1654_t values (5, 'a failed map fails the run with its code (or the map was refused)', ok, s);
  -- 6 the lessons job runs; grants and job
  r := security.lessons_hold_tick_v1();
  insert into s1654_t values (6, 'lessons job runs; job scheduled and catalogued; grants service_role only', (r->>'ok')::boolean
    and exists (select 1 from cron.job where jobname = 'lessons-hold' and active and command = 'select security.lessons_hold_tick_v1();')
    and (select proacl::text from pg_proc where oid = 'public.svc_ondemand_site_map_store_v1(uuid,text[],numeric,text)'::regprocedure) = '{postgres=X/postgres,service_role=X/postgres}'
    and (select proacl::text from pg_proc where oid = 'security.university_run_start_v1(uuid,text)'::regprocedure) = '{postgres=X/postgres,service_role=X/postgres}', r);
end $t$;
