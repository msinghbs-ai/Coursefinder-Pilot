-- CF-247 s1547 (S1-Build, 3 Dec 2026; overnight fees and intakes build, Track W, exposure; D12 re-checks).
-- Replaces: nothing (security.fee_admitted_recheck_v1 is kept; v2 also takes the university adapter's values).
-- Retires: nothing.
--
-- Found (rolled-back probes, 3 Dec 2026 02:40 to 02:55 AEDT): admitted provider tuition fees exposed to the writer defects fixed by s1545 (F2, F3)
-- and the adapter wrong-year path (F4): F2 (an admitted reader row with no stated audience) 0; F3 (the admitting read held more than one fee
-- year) 205; F4 (an active adapter value replaced an AI value of the same year with a different amount) 7: 212 fees. The Swinburne fixtures
-- 092703G, 098002K and 111769E (adapter values A$44,970, A$36,940 and A$44,510 labelled 2027 against live A$46,300, A$38,400 and A$46,300)
-- are adapter values, which security.fee_admitted_recheck_v1 refuses ("not an active AI fee reader value").
-- Fix:
--   1. security.fee_admitted_recheck_v2: the v1 route (an md5-guarded copy) that also takes an active university adapter value. It raises the same
--      person re-check item (field fee_ai_recheck), so the existing decision (keep the CRICOS total withdraws the fee) applies unchanged.
--   2. pipeline.fee_exposure_cohort holds the exposure: the Swinburne fixtures first, then Victoria University, then F4, then F3. The first 200
--      (setting fees.exposure_recheck_max) are raised; the rest are listed for the Platform Admin. A course with a manual value is never raised.
-- Nothing canonical changes: a re-check item only asks a person. Locks, G3 75/48 and the cron row count are checked.
set local lock_timeout = '5s';  -- fixed: lock wait for the new objects

create temp table s1547_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows,
       (select count(*) from catalogue.course_fees) fee_rows, (select max(f.updated_at) from catalogue.course_fees f) fee_changed;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then
    raise exception 's1547 pre-check: consumer API baseline is not 75/48 without drift: %', v;
  end if;
  if md5(pg_get_functiondef('security.fee_admitted_recheck_v1(uuid,text,text)'::regprocedure)) <> '79e49f4b46860e93dbc7bfdcdf4c500a' then
    raise exception 's1547 pre-check: fee_admitted_recheck_v1 is not the expected live definition';
  end if;
end $pre$;

create function pg_temp.s1547_edit(p_def text, p_old text[], p_new text[]) returns text language plpgsql as $f$
declare i int; v text := p_def;
begin
  for i in 1 .. cardinality(p_old) loop
    if (length(v) - length(replace(v, p_old[i], ''))) / length(p_old[i]) <> 1 then
      raise exception 's1547: fragment % does not occur exactly once', i;
    end if;
    v := replace(v, p_old[i], p_new[i]);
  end loop;
  return v;
end $f$;

-- 1. the re-check route that also takes the adapter's values
do $v2$
declare d text := pg_get_functiondef('security.fee_admitted_recheck_v1(uuid,text,text)'::regprocedure);
begin
  execute pg_temp.s1547_edit(d, array[
$o1$FUNCTION security.fee_admitted_recheck_v1($o1$,
$o2$coalesce(f.notes, '') not like '%AI fee reader (%' then$o2$,
$o3$'not an active AI fee reader value'$o3$,
$o4$'route', 'security.fee_admitted_recheck_v1'$o4$,
$o5$v_why := 'Re-check an admitted AI fee: '$o5$],
  array[
$n1$FUNCTION security.fee_admitted_recheck_v2($n1$,
$n2$(coalesce(f.notes, '') not like '%AI fee reader (%' and coalesce(f.notes, '') not like 'University adapter reading of%') then$n2$,
$n3$'not an active AI fee reader or university adapter value'$n3$,
$n4$'route', 'security.fee_admitted_recheck_v2'$n4$,
$n5$v_why := 'Re-check an admitted ' || case when f.notes like 'University adapter reading of%' then 'university adapter fee' else 'AI fee' end || ': '$n5$]);
end $v2$;
revoke all on function security.fee_admitted_recheck_v2(uuid, text, text) from public, anon, authenticated;
comment on function security.fee_admitted_recheck_v2(uuid, text, text) is 'CF-247 s1547: raise a person re-check item for an active AI fee reader or university adapter provider tuition value (v1 takes AI values only).';

-- 2. the exposure cohort
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'fees.exposure_recheck_max', 'Fee exposure: re-check items raised in one pass',
   'The most exposed admitted fees are raised as person re-check items, up to this many; the rest are listed for the Platform Admin.',
   'number', to_jsonb(200), 0, 1000, 'items', 3430, 'Job sizes', 'migration s1547 (pipeline.fee_exposure_cohort)', 'CF-247 s1547 (overnight Track W exposure, D12)')
on conflict do nothing;

create table if not exists pipeline.fee_exposure_cohort (
  fee_id uuid primary key,
  course_id uuid not null,
  provider_id uuid not null,
  kind text not null check (kind in ('fixture', 'F2', 'F3', 'F4')),
  rank int not null,
  state text not null default 'listed' check (state in ('listed', 'raised', 'not_raised')),
  result jsonb,
  created_at timestamptz not null default now()
);
comment on table pipeline.fee_exposure_cohort is 'CF-247 s1547: admitted provider tuition fees exposed to the F2/F3/F4 writer defects, in re-check order; raised as person re-check items up to fees.exposure_recheck_max, the rest listed.';
revoke all on table pipeline.fee_exposure_cohort from public, anon, authenticated;

with fx as (
  select f.id, f.course_id, c.provider_id, 'fixture'::text k, 1 grp
    from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id join catalogue.providers p on p.id = c.provider_id
   where f.status = 'active' and f.fee_type = 'provider_current_tuition' and c.course_code in ('092703G', '098002K', '111769E')
     and p.canonical_name ilike 'Swinburne%'
), ex as (
  select f.id, f.course_id, c.provider_id, 'F4'::text k from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id
   where f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.notes like 'University adapter reading of%'
     and exists (select 1 from catalogue.course_fees s where s.course_id = f.course_id and s.fee_type = 'provider_current_tuition' and s.status <> 'active'
                 and s.notes like '%AI fee reader (%' and s.fee_year is not distinct from f.fee_year and s.amount <> f.amount)
  union all
  select f.id, f.course_id, c.provider_id, 'F2' from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id
   where f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.notes like '%AI fee reader (%'
     and exists (select 1 from pipeline.fee_reader_rows r where r.course_id = f.course_id and r.outcome = 'admitted' and nullif(btrim(r.audience), '') is null)
  union all
  select f.id, f.course_id, c.provider_id, 'F3' from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id
   where f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.notes like '%AI fee reader (%'
     and (select count(distinct r.fee_year) from pipeline.fee_reader_rows r
           where r.course_id = f.course_id
             and r.queue_id = (select r2.queue_id from pipeline.fee_reader_rows r2 where r2.course_id = f.course_id and r2.outcome = 'admitted' order by r2.created_at desc limit 1)) > 1
), allx as (
  select id, course_id, provider_id, k, grp from fx
  union all
  select e.id, e.course_id, e.provider_id, e.k,
         case when p.canonical_name = 'Victoria University' then 2 when e.k = 'F4' then 3 when e.k = 'F2' then 4 else 5 end
    from ex e join catalogue.providers p on p.id = e.provider_id
   where not exists (select 1 from fx where fx.id = e.id)
)
insert into pipeline.fee_exposure_cohort (fee_id, course_id, provider_id, kind, rank)
select distinct on (a.id) a.id, a.course_id, a.provider_id, a.k, dense_rank() over (order by a.grp, a.provider_id, a.course_id)::int
  from allx a
 order by a.id, a.grp
on conflict (fee_id) do nothing;

-- 3. raise the first fees.exposure_recheck_max as person re-check items
do $raise$
declare r record; v jsonb; v_max int := security.pipeline_num_v1('fees.exposure_recheck_max', 200)::int;
begin
  for r in select x.fee_id from pipeline.fee_exposure_cohort x where x.state = 'listed' order by x.rank, x.fee_id limit v_max loop
    v := security.fee_admitted_recheck_v2(r.fee_id,
           'Overnight build exposure (s1547): this value may come from a mixed fee edition (F3), an assumed audience (F2) or an adapter year from configuration (F4). Confirm it on the course page.',
           'S1-Build (overnight Track W exposure)');
    update pipeline.fee_exposure_cohort set state = case when (v->>'raised')::boolean then 'raised' else 'not_raised' end, result = v where fee_id = r.fee_id;
  end loop;
end $raise$;

-- 4. post-check
do $post$
declare b record; v jsonb := security.consumer_api_check_v1(); v_raised int; v_fix int; v_listed int; v_not int;
begin
  select * into b from s1547_before;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 's1547 post-check: consumer API changed'; end if;
  if (select count(*) from pipeline.manual_locks) < b.locks then raise exception 's1547 post-check: a manual lock was lost'; end if;
  if (select count(*) from cron.job) <> b.cron_rows then raise exception 's1547 post-check: a cron job row was added or removed'; end if;
  if (select count(*) from catalogue.course_fees) <> b.fee_rows or (select max(f.updated_at) from catalogue.course_fees f) is distinct from b.fee_changed then
    raise exception 's1547 post-check: a canonical fee row changed';
  end if;
  select count(*) filter (where state = 'raised'), count(*) filter (where kind = 'fixture' and state = 'raised'), count(*) filter (where state = 'listed'), count(*) filter (where state = 'not_raised')
    into v_raised, v_fix, v_listed, v_not from pipeline.fee_exposure_cohort;
  if v_fix < 3 then raise exception 's1547 post-check: the three Swinburne fixtures were not all raised (%)', v_fix; end if;
  if v_raised > security.pipeline_num_v1('fees.exposure_recheck_max', 200)::int then raise exception 's1547 post-check: more re-checks raised than the limit'; end if;
  raise notice 's1547: raised %, not raised %, listed for the Platform Admin %', v_raised, v_not, v_listed;
end $post$;
