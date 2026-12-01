-- CF-247 s1399 (30 Nov 2026, S1-Build; resource optimisation phase 2a, Platform Admin 30 Nov 2026 09:16 AEDT; plan admin
-- docs/platform/2026-11-30-supabase-resource-optimisation-plan.md): the Firecrawl target cache is written only where a target changes.
-- Measured before: security.firecrawl_targets_refresh_v1 (job firecrawl-targets, each minute) upserted every one of the 1,164 cache rows on every run
-- (refreshed_at = now() as a mark, then a sweep of rows not marked): 83,172,508 row updates since 24 Jul 2026 and 39.9 GB of WAL
-- (pg_stat_statements), for a target list that changes a few times a day.
-- Change:
--   1. the refresh writes a row only when one of its values moves (included, country, name, domain, rule_match, override_reason, courses); a
--      provider that has left the target list is marked not included in the same run by set difference, not by an old mark;
--   2. the time of the last refresh run is kept in the shared run record pipeline.job_change_gates (gate_key firecrawl-targets-refresh, s1395),
--      and public.svc_fc_targets reads that time instead of the newest row mark to decide whether to refresh first (same 5-minute rule).
-- The function returns the number of targets as before. The cache contents after every run are the same as before; only unchanged rows are not
-- rewritten (their refreshed_at now says when they last changed).
-- Replaces: security.firecrawl_targets_refresh_v1 (diff write), public.svc_fc_targets (the freshness read)
-- Retires: nothing
-- Consumer API: no frozen object changes. G1: no job. G2: no operational value (the 5-minute and 30-second literals were already there; the
-- 30-second sweep mark is no longer used).

do $g$ begin
  if md5(pg_get_functiondef('security.firecrawl_targets_refresh_v1()'::regprocedure)) <> '17afe279c4f09ee87825946f75e8d5cf'
     or md5(pg_get_functiondef('public.svc_fc_targets()'::regprocedure)) <> '54ea90f3f14091959f7a18c44eae1bea' then
    raise exception 'CF-247 s1399: a function to change is not the expected live definition';
  end if;
end $g$;

CREATE OR REPLACE FUNCTION security.firecrawl_targets_refresh_v1()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare n int; v_changed int; v_left int;
begin
  -- v2.15.256: one refresh at a time (two at once deadlocked on the cache)
  if not pg_try_advisory_xact_lock(hashtext('cf247:firecrawl_targets_refresh')) then return 0; end if;
  create temp table if not exists _s1399_targets (provider_id uuid primary key, included boolean, country text, name text, domain text, rule_match boolean,
                                                  override_reason text, courses integer) on commit drop;
  truncate _s1399_targets;
  insert into _s1399_targets select t.provider_id, t.included, t.country, t.name, t.domain, t.rule_match, t.override_reason, t.courses from security.firecrawl_targets_v1() t;
  get diagnostics n = row_count;
  -- s1399: a row is written only when one of its values moves
  insert into pipeline.firecrawl_target_cache as c (provider_id, included, refreshed_at, country, name, domain, rule_match, override_reason, courses)
    select t.provider_id, t.included, now(), t.country, t.name, t.domain, t.rule_match, t.override_reason, t.courses from _s1399_targets t
  on conflict (provider_id) do update set included = excluded.included, refreshed_at = now(), country = excluded.country, name = excluded.name, domain = excluded.domain,
         rule_match = excluded.rule_match, override_reason = excluded.override_reason, courses = excluded.courses
   where (c.included, c.country, c.name, c.domain, c.rule_match, c.override_reason, c.courses)
         is distinct from (excluded.included, excluded.country, excluded.name, excluded.domain, excluded.rule_match, excluded.override_reason, excluded.courses);
  get diagnostics v_changed = row_count;
  -- s1399: a provider no longer in the target list is not included (set difference; was a sweep of rows not marked in the last 30 seconds)
  update pipeline.firecrawl_target_cache c set included = false, refreshed_at = now()
   where c.included and not exists (select 1 from _s1399_targets t where t.provider_id = c.provider_id);
  get diagnostics v_left = row_count;
  -- v2.15.349 (Platform Admin 24 Oct 2026): which rule condition each university fails, kept with the row for good
  update pipeline.firecrawl_target_cache c set rule_reason = r.reason
    from security.firecrawl_target_rule_reasons_v1() r where r.provider_id = c.provider_id and c.rule_reason is distinct from r.reason;
  -- s1399: the run time, read by public.svc_fc_targets
  perform security.change_gate_record_v1('firecrawl-targets-refresh', null, v_changed + v_left);
  return n;
end $function$;

create function pg_temp.s1399_patch(p_fn text, p_old text, p_new text) returns void language plpgsql as $f$
declare d text := pg_get_functiondef(p_fn::regprocedure);
begin
  if (length(d) - length(replace(d, p_old, ''))) / length(p_old) <> 1 then raise exception 's1399: the anchor in % does not occur exactly once', p_fn; end if;
  execute replace(d, p_old, p_new);
end $f$;

select pg_temp.s1399_patch('public.svc_fc_targets()',
  $o$if not exists (select 1 from pipeline.firecrawl_target_cache c where c.refreshed_at > now() - interval '5 minutes') then$o$,
  $n$if not exists (select 1 from pipeline.job_change_gates g where g.gate_key = 'firecrawl-targets-refresh' and g.last_run_at > now() - interval '5 minutes') /* s1399: the last refresh run, not the newest changed row */ then$n$);

do $post$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
end $post$;

