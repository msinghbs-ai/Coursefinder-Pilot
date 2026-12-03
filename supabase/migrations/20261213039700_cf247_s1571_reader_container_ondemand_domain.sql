-- CF-247 s1571 (S1-Build, 3 Dec 2026). OnDemand engine Stage 4d (Platform Admin direction 13:15 AEDT; admin ONDEMAND-ENGINE-DESIGN v0.3 §3): the reader
-- container's ondemand domain, for CPU-heavy parsing of stored captures (route /fields-v1 in cloudflare/reader-burst, the same ondemand.ts readers).
-- Replaces: public.svc_cloudflare_reader_v1(text, jsonb, text) (live md5 c621d72b2e11fafb9c6fa2e200d2ccb1), replaced only on that definition: the
--           approved domain list gains ondemand; slots, caps, the yield breaker and credit are unchanged.
-- Retires: nothing.
-- The domain's route switch cloudflare_reader.route_ondemand is added off (0): the container image with /fields-v1 is deployed only through its own
-- hand-started workflow, and the route is switched on only at activation. Nothing dropped or deleted.

do $pre$
begin
  if position('s1571' in pg_get_functiondef('public.svc_cloudflare_reader_v1(text,jsonb,text)'::regprocedure)) = 0
     and md5(pg_get_functiondef('public.svc_cloudflare_reader_v1(text,jsonb,text)'::regprocedure)) <> 'c621d72b2e11fafb9c6fa2e200d2ccb1' then
    raise exception 's1571 pre-check: svc_cloudflare_reader_v1 is not the expected definition (md5 %)', md5(pg_get_functiondef('public.svc_cloudflare_reader_v1(text,jsonb,text)'::regprocedure));
  end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'cloudflare_reader.route_ondemand', 'Reader container: OnDemand route', 'Lets the OnDemand engine send stored page captures to the reader container (route /fields-v1). Off until activation.',
   'number', to_jsonb(0), 0, 1, 'switch', 3480, 'Job sizes', 'public.svc_cloudflare_reader_v1 (s1571)', 'CF-247 s1571 (OnDemand engine, Stage 4d); off until activation')
on conflict do nothing;

do $gate$
declare d text := pg_get_functiondef('public.svc_cloudflare_reader_v1(text,jsonb,text)'::regprocedure);
  o text := $o$v_domains text[] := array['aer', 'fees', 'course_descriptions', 'provider_descriptions', 'scholarships', 'intakes'];$o$;
  n text := $n$v_domains text[] := array['aer', 'fees', 'course_descriptions', 'provider_descriptions', 'scholarships', 'intakes', 'ondemand'];  /* s1571: the OnDemand domain (route /fields-v1) */$n$;
begin
  if position('s1571' in d) > 0 then return; end if;
  if (select count(*) from regexp_matches(d, 'v_domains text\[\] := array\[', 'g')) <> 1 then raise exception 's1571: domain list not found once'; end if;
  execute replace(d, o, n);
end $gate$;

do $post$
begin
  if position('s1571' in pg_get_functiondef('public.svc_cloudflare_reader_v1(text,jsonb,text)'::regprocedure)) = 0 then raise exception 's1571 post-check: gate not replaced'; end if;
  if security.pipeline_num_v1('cloudflare_reader.route_ondemand', 1) <> 0 then raise exception 's1571 post-check: the OnDemand route is not off'; end if;
  raise notice 's1571 post-check: gate md5 %', md5(pg_get_functiondef('public.svc_cloudflare_reader_v1(text,jsonb,text)'::regprocedure));
end $post$;
