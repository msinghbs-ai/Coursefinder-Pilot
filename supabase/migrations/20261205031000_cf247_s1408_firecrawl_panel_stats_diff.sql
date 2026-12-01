-- CF-247 s1408 (30 Nov 2026, S1-Build; Supabase resource optimisation phase 2c, plan docs/platform/2026-11-30-supabase-resource-optimisation-plan.md):
-- the Firecrawl panel figures are written only when they change.
-- Measured live after s1399: pipeline.firecrawl_target_cache still took about 1,086 row updates every 5 minutes (about 313,000 a day). All of them
-- came from security.firecrawl_panel_refresh_v1 (rollup target firecrawl-panel-figures), which rewrote stats and stats_at for every provider
-- with active courses on every run, changed or not. s1399's target refresh now writes nothing when nothing changes (gate yield 0).
-- Change: the panel refresh writes a provider's stats only when they differ (stats is distinct from the new figures), as s1399 does for the
-- target list. When each provider's figures were last checked stays readable: the run's time is already kept in
-- pipeline.firecrawl_panel_figures.refreshed_at. public.admin_adapter_evaluation reads "Figures as at" as the later of that time and the
-- newest stats_at, so the screen still shows when the figures were checked, not only when one last changed.
-- Replaces: security.firecrawl_panel_refresh_v1 (the stats write), public.admin_adapter_evaluation (figures_at)
-- Retires: nothing
-- Consumer API: no frozen object changes (admin read only). G1: no job. G2: no operational value.

do $g$ begin
  if md5(pg_get_functiondef('security.firecrawl_panel_refresh_v1()'::regprocedure)) <> '098c8d6df542454266a4a3e17cd10db9' then
    raise exception 'CF-247 s1408: security.firecrawl_panel_refresh_v1 is not the expected live definition';
  end if;
  if md5(pg_get_functiondef('public.admin_adapter_evaluation()'::regprocedure)) <> 'ab006b5308bd5b810ef90c39bfdca1b4' then
    raise exception 'CF-247 s1408: public.admin_adapter_evaluation is not the expected live definition';
  end if;
end $g$;

create function pg_temp.s1408_patch(p_fn text, p_old text, p_new text) returns void language plpgsql as $f$
declare d text := pg_get_functiondef(p_fn::regprocedure);
begin
  if (length(d) - length(replace(d, p_old, ''))) / length(p_old) <> 1 then raise exception 'CF-247 s1408: the anchor does not occur exactly once in %', p_fn; end if;
  execute replace(d, p_old, p_new);
end $f$;

select pg_temp.s1408_patch('security.firecrawl_panel_refresh_v1()',
  $o$update pipeline.firecrawl_target_cache t set stats = c.s, stats_at = now() from c where c.provider_id = t.provider_id;$o$,
  $n$update pipeline.firecrawl_target_cache t set stats = c.s, stats_at = now() from c where c.provider_id = t.provider_id and t.stats is distinct from c.s;  -- s1408: only changed figures$n$);

select pg_temp.s1408_patch('public.admin_adapter_evaluation()',
  $o$'figures_at', (select max(c.stats_at) from pipeline.firecrawl_target_cache c));$o$,
  $n$'figures_at', greatest((select max(c.stats_at) from pipeline.firecrawl_target_cache c), (select f.refreshed_at from pipeline.firecrawl_panel_figures f where f.id = 1)));  -- s1408: when the figures were last checked$n$);

do $post$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
  if position('t.stats is distinct from c.s' in pg_get_functiondef('security.firecrawl_panel_refresh_v1()'::regprocedure)) = 0 then raise exception 'post-check: the panel refresh still rewrites every row'; end if;
  if position('pipeline.firecrawl_panel_figures f where f.id = 1' in pg_get_functiondef('public.admin_adapter_evaluation()'::regprocedure)) = 0 then raise exception 'post-check: figures_at lacks the check time'; end if;
end $post$;
