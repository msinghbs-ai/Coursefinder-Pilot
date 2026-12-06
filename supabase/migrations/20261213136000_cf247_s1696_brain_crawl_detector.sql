-- CF-247 s1696, D68. Open typed roadblocks from completed on-demand crawl refusals.
-- Replaces: security.engine_gap_open_v1, security.engine_pilot_start_v1, security.brain_tick_v1, security.brain_admin_read_v1.
-- Retires: nothing.

create function security.brain_crawl_class_v1(p_state text,p_refused text) returns text
language sql immutable set search_path='' as $fn$
  select case
    when p_state='refused' and p_refused='spend ondemand_allowance' then 'spend_cap_reached'
    when p_state='failed' and (p_refused='REDIRECTED' or p_refused like 'REDIRECTED: %') then 'page_moved'
    when p_state='failed' and (
      split_part(p_refused,';',1) ~ '^(DIRECT|FIRECRAWL)_CHALLENGE:(marker|title):[[:alnum:] _-]+$'
      or p_refused ~ '^DIRECT_[A-Z0-9_]+; FIRECRAWL_CHALLENGE:(marker|title):[[:alnum:] _-]+$'
    ) then 'challenge_page'
    when p_state='failed' and split_part(p_refused,';',1) in ('DIRECT_HTTP_404','DIRECT_HTTP_410')
      then 'page_moved'
  end
$fn$;
revoke all on function security.brain_crawl_class_v1(text,text) from public,anon,authenticated,service_role;

alter table pipeline.brain_gap_progress alter column flag_id drop not null;
alter table pipeline.brain_gap_progress add constraint brain_stall_requires_flag
  check (class_key<>'stall' or flag_id is not null);

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason)
values ('pipeline','brain.crawl_lookback_hours','Crawl refusal lookback','Hours of completed on-demand crawls eligible for D68 intake.',
  'number','24',1,336,'hours',3545,'Job sizes','security.brain_crawl_ingest_v1','D68');

-- Keep the same E3b gap identity and opener. The public service intake uses the fixed
-- 'intelligence' actor and is ineligible to create D68 gaps.
do $patch$
declare
  definition text := pg_get_functiondef('security.engine_gap_open_v1(text,text,text,uuid,text,jsonb,text,text)'::regprocedure);
  anchor text := $old$'changed_page','new_course','regulator_change')
     or p_scope$old$;
  replacement text := $new$'changed_page','new_course','regulator_change','d68_roadblock')
     or (p_kind='d68_roadblock' and (p_by is distinct from 'brain-detector'
       or p_scope is distinct from 'university' or not exists (
         select from pipeline.brain_roadblock_classes where class_key=p_evidence->>'class_key'
       )))
     or p_scope$new$;
begin
  if md5(definition)<>'35a345a5106bd574e14cd6f43c238952' or strpos(definition,anchor)=0
    then raise exception 's1696: E3b gap intake baseline changed'; end if;
  execute replace(definition,anchor,replacement);

  definition := pg_get_functiondef('security.engine_pilot_start_v1()'::regprocedure);
  anchor := $old$where state='open' and not exists(select from pipeline.engine_pilots e where e.gap_id=x.id)$old$;
  if md5(definition)<>'380afbe3c8d028f66e96462a22106c3c' or strpos(definition,anchor)=0
    then raise exception 's1696: D63 pilot selector baseline changed'; end if;
  execute replace(definition,anchor,$new$where state='open' and x.gap_kind<>'d68_roadblock'
    and not exists(select from pipeline.engine_pilots e where e.gap_id=x.id)$new$);
end $patch$;

create function security.brain_crawl_ingest_v1(p_limit integer) returns integer
language plpgsql security definer set search_path='' as $fn$
declare
  recent_since timestamptz := now()-make_interval(hours=>security.pipeline_num_v1('brain.crawl_lookback_hours',24)::integer);
  work record;
  gap bigint;
  opened integer := 0;
begin
  if p_limit is null or p_limit<1 then return 0; end if;

  for work in
    select c.id,c.provider_id,c.finished_at,detected.class_key,p.version,'crawl:'||c.id as source_key
    from pipeline.ondemand_crawls c
    cross join lateral (select security.brain_crawl_class_v1(c.state,c.refused) as class_key) detected
    join lateral (
      select version from pipeline.brain_playbooks
      where class_key=detected.class_key
      order by active desc,version desc limit 1
    ) p on true
    where c.finished_at>=recent_since and c.state in ('failed','refused') and c.provider_id is not null
      and not exists (
        select from pipeline.gap_register g where g.gap_kind='d68_roadblock' and g.scope_kind='university'
          and g.scope_key=c.provider_id::text and g.module='crawl' and g.source_key='crawl:'||c.id
      )
    order by c.finished_at,c.id
    limit least(p_limit,200)
  loop
    gap:=security.engine_gap_open_v1('d68_roadblock','university',work.provider_id::text,work.provider_id,'crawl',
      jsonb_build_object('class_key',work.class_key,'crawl_id',work.id,'finished_at',work.finished_at),
      'brain-detector',work.source_key);
    insert into pipeline.brain_gap_progress(gap_id,class_key,version)
    values (gap,work.class_key,work.version)
    on conflict(gap_id) do nothing;
    if found then opened:=opened+1; end if;
  end loop;
  return opened;
end $fn$;
revoke all on function security.brain_crawl_ingest_v1(integer) from public,anon,authenticated,service_role;

-- Ingestion shares the existing batch limit and does not dispatch paid actions.
do $patch$
declare
  definition text := pg_get_functiondef('security.brain_tick_v1()'::regprocedure);
  anchor text := $old$  get diagnostics opened_count = row_count;$old$;
begin
  if md5(definition)<>'c119faeffda50424bd10a8a5f43399de' or strpos(definition,anchor)=0
    then raise exception 's1696: brain tick baseline changed'; end if;
  execute replace(definition,anchor,anchor||$new$
  opened_count := opened_count + security.brain_crawl_ingest_v1(batch_size - opened_count);$new$);

  definition := pg_get_functiondef('security.brain_admin_read_v1(text)'::regprocedure);
  anchor := $old$select p.*,g.scope_kind,g.scope_key,g.provider_id,g.module,f.reason_code
        from pipeline.brain_gap_progress p join pipeline.gap_register g on g.id=p.gap_id
        join pipeline.enrichment_flags f on f.id=p.flag_id$old$;
  if md5(definition)<>'8a22f43d89ddc9884d1fbbd2d3548d47' or strpos(definition,anchor)=0
    then raise exception 's1696: brain Admin read baseline changed'; end if;
  execute replace(definition,anchor,$new$select p.*,g.scope_kind,g.scope_key,g.provider_id,g.module,
          coalesce(f.reason_code,g.evidence->>'class_key') as reason_code
        from pipeline.brain_gap_progress p join pipeline.gap_register g on g.id=p.gap_id
        left join pipeline.enrichment_flags f on f.id=p.flag_id$new$);
end $patch$;

insert into pipeline.release_records(release,migration_version,functions)
select 's1696','20261213136000',jsonb_object_agg(signature,md5(pg_get_functiondef(signature::regprocedure)))
from unnest(array['security.brain_crawl_class_v1(text,text)','security.brain_crawl_ingest_v1(integer)',
  'security.engine_gap_open_v1(text,text,text,uuid,text,jsonb,text,text)','security.engine_pilot_start_v1()',
  'security.brain_tick_v1()','security.brain_admin_read_v1(text)']) as function_signatures(signature);
