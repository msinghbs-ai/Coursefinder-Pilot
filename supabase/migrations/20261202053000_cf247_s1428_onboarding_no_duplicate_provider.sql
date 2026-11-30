-- CF-247 s1428 (30 Nov 2026, S2-RM-Design; PC-20261130-S2-RM-END-TO-END and 1235-ALL-LANES, DW-06.N1 onboarding; claim admin #1293 comment 7266670401):
-- the generic register onboarding writer public.svc_layer1_apply_register_records never creates a duplicate provider.
-- Found in rolled-back rehearsal 46338335748: a CA register row whose course scheme (mtcu) differs from its provider's scheme (ircc_dli) found no
-- provider under the course scheme and created a second Humber College provider (a mtcu registration of the IRCC code) and a second course.
-- Now, before a new provider is created, the writer checks the country for
--   * a provider already registered under the same code in any scheme, or
--   * a provider with the same normalised name;
-- either one is a conflict (counted in conflicts; nothing created for that row, no course under it). The paired route for different provider and
-- course schemes stays the scoped writer (public.svc_layer1_apply_scoped_course_records). A row of a register whose provider and course schemes are
-- the same, whose provider is already registered or whose provider is new under a new name, is unchanged (AU, NZ: rehearsal shows no change).
-- Not changed: departures, manual locks, existing providers and courses, the CRICOS writers, Layer 4, jobs, the consumer API.
-- Replaces: public.svc_layer1_apply_register_records (the new-provider step only)
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $g$ begin
  if md5(pg_get_functiondef('public.svc_layer1_apply_register_records(text,uuid,uuid,text,jsonb)'::regprocedure)) <> 'ab40a5e686b0bd00db205cbcc40043d4' then
    raise exception 'CF-247 s1428: public.svc_layer1_apply_register_records is not the expected live definition (md5 ab40a5e6)';
  end if;
end $g$;

create temporary table s1428_guard on commit drop as
  select (select count(*) from cron.job where active) cron_before, (select count(*) from pipeline.manual_locks) locks_before,
         (select count(*) from catalogue.providers) providers_before, (select count(*) from catalogue.courses) courses_before;

create function pg_temp.s1428_patch(p_fn text, p_old text, p_new text) returns void language plpgsql as $f$
declare d text := pg_get_functiondef(p_fn::regprocedure);
begin
  if (length(d) - length(replace(d, p_old, ''))) / length(p_old) <> 1 then raise exception 's1428: the anchor in % does not occur exactly once', p_fn; end if;
  execute replace(d, p_old, p_new);
end $f$;

select pg_temp.s1428_patch('public.svc_layer1_apply_register_records(text,uuid,uuid,text,jsonb)',
  $o$v_track boolean:=false;$o$,
  $n$v_track boolean:=false; v_s1428_n int; v_s1428_p uuid;$n$);
select pg_temp.s1428_patch('public.svc_layer1_apply_register_records(text,uuid,uuid,text,jsonb)',
  $o$select p.id into v_provider from catalogue.providers p where p.country_id=v_country and p.stable_key=v_provider_key limit 1;$o$,
  $n$select p.id into v_provider from catalogue.providers p where p.country_id=v_country and p.stable_key=v_provider_key limit 1;
      -- s1428 (GDAM DW-06.N1): a provider already registered under this code in another scheme, or one with the same normalised name, is a
      -- conflict, never a second provider (the paired provider and course scheme route is the scoped writer)
      if v_provider is null then
        select count(distinct pr2.provider_id) into v_s1428_n
          from catalogue.provider_registrations pr2 join catalogue.providers p2 on p2.id=pr2.provider_id
         where p2.country_id=v_country and upper(pr2.registration_code)=v_pcode;
        if v_s1428_n = 0 then
          select count(*) into v_s1428_n from catalogue.providers p3
           where p3.country_id=v_country and lower(regexp_replace(p3.canonical_name,'[^a-zA-Z0-9]+','','g'))=lower(regexp_replace(v_pname,'[^a-zA-Z0-9]+','','g'));
        end if;
        if v_s1428_n > 0 then
          v_conflicts:=v_conflicts+1;
          continue;
        end if;
      end if;$n$);

do $post$
declare v jsonb := security.consumer_api_check_v1(); g record;
begin
  select * into g from s1428_guard;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
  if (select count(*) from cron.job where active) <> g.cron_before then raise exception 'post-check: active jobs changed'; end if;
  if (select count(*) from pipeline.manual_locks) <> g.locks_before then raise exception 'post-check: manual locks changed'; end if;
  if (select count(*) from catalogue.providers) <> g.providers_before or (select count(*) from catalogue.courses) <> g.courses_before then raise exception 'post-check: providers or courses changed'; end if;
  if position('s1428 (GDAM DW-06.N1)' in pg_get_functiondef('public.svc_layer1_apply_register_records(text,uuid,uuid,text,jsonb)'::regprocedure)) = 0 then raise exception 'post-check: the guard is not in place'; end if;
end $post$;
