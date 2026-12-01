-- CF-247 s1528 (S1-Build; Platform Admin 2 Dec 2026 05:2x: "Auto collect use firecrawl and store it. If not present then use monogram").
-- 2,027 providers already hold an approved logo (mode logo_find, direct reads only). 198 providers with active courses were left not_found by
-- the direct read (their home page refused it or drew the logo in the browser), and 2 more have never been tried.
-- 1. Setting logo.firecrawl_fallback (G2, on): the worker (coverage-sweep v1.0.83) reads such a home page once through Firecrawl (rendered,
--    purpose logo_find, inside svc_fc_spend's daily budget) and stores the logo with the same checks as a direct read.
-- 2. public.svc_logo_find_next returns the setting with the batch (guarded edit; selection unchanged).
-- 3. The providers with active courses, a website and no logo whose last attempt was not_found are asked again once (requested_at), so the
--    fallback reaches them; a provider with no website keeps the two-letter tile.
-- G1: no new job (the existing logo_find run). G3: not the consumer API; 75/48 checked. Locks and cron checked. Nothing dropped or deleted.
-- Replaces: public.svc_logo_find_next (md5 45198b44911ac9bf94c271a3b93f6eb8): the setting is returned with the batch.
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the function edit

create temp table s1528_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if md5(pg_get_functiondef('public.svc_logo_find_next(integer)'::regprocedure)) <> '45198b44911ac9bf94c271a3b93f6eb8' then
    raise exception 'pre-check: svc_logo_find_next is not the definition read on 2 Dec 2026';
  end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'logo.firecrawl_fallback', 'Logos: read a home page through Firecrawl when the direct read gives no logo',
   '1 = on. A provider whose home page refuses a direct read, or draws its logo in the browser, is read once through Firecrawl (1 credit, inside the daily Firecrawl budget) and the logo is checked and stored as usual. 0 = direct reads only.',
   'number', to_jsonb(1), 0, 1, 'switch', 2410, 'Logos', 'public.svc_logo_find_next (coverage-sweep logo_find v1.0.83)', 'CF-247 s1528 (Platform Admin 2 Dec 2026 05:2x)')
on conflict do nothing;

do $e$
declare d text := pg_get_functiondef('public.svc_logo_find_next(integer)'::regprocedure);
        o text := '''min_pixels'', security.pipeline_num_v1(''logo.min_pixels'', 64)::int);';
        n text := '''min_pixels'', security.pipeline_num_v1(''logo.min_pixels'', 64)::int,'
               || E'\n    -- s1528: whether the worker may read a home page through Firecrawl when the direct read gives no logo\n'
               || '    ''firecrawl_fallback'', security.pipeline_num_v1(''logo.firecrawl_fallback'', 1) > 0);';
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'pre-check: the batch return is not where it was read'; end if;
  execute replace(d, o, n);
end $e$;

with ask as (
  update pipeline.provider_logo_finds f set requested_at = now(), updated_at = now()
    from catalogue.providers p
   where p.id = f.provider_id and f.status = 'not_found' and p.lifecycle_status = 'active' and nullif(btrim(p.website), '') is not null
     and exists (select 1 from catalogue.courses c where c.provider_id = p.id and c.lifecycle_status = 'active')
     and not exists (select 1 from catalogue.provider_assets a where a.provider_id = p.id and a.is_primary and a.status = 'approved' and a.asset_type in ('logo', 'logo_dark', 'logo_light'))
  returning f.provider_id)
insert into pipeline.admin_control_events (area, action, target, detail, actor)
select 'logos', 'firecrawl_fallback_requeue', count(*) || ' providers', jsonb_build_object('change', 's1528', 'reason', 'Platform Admin 2 Dec 2026: collect missing logos through Firecrawl'), security.system_actor_id()
  from ask;

do $post$
declare b record; v jsonb := security.consumer_api_check_v1();
begin
  select * into b from s1528_before;
  if position('firecrawl_fallback' in pg_get_functiondef('public.svc_logo_find_next(integer)'::regprocedure)) = 0 then raise exception 'post-check: batch'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job) <> b.cron_rows then raise exception 'post-check: locks or cron rows changed'; end if;
end $post$;
