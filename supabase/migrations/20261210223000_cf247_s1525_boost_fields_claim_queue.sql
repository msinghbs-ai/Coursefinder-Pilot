-- CF-247 s1525 (S1-Build; SS-Programme-Control 1 Dec 2026 23:42 AEDT, IQ-00605: boost_fields claim time-outs).
-- svc_boost_fields_claim timed out (57014) on 19 of 62 boost_fields runs in 24 hours. Measured 2 Dec 2026: every claim rebuilt the whole
-- candidate set inside the 8 s API statement limit: the newest stored page of 20,251 courses (1.5 s), the duplicate-page and
-- already-read checks (1 s), then five gap checks on each of 4,942 unread courses (about 3 s), before a single item was picked.
-- None of those 4,942 has an open gap today (description, delivery mode, intakes, fees and entry all held), so the claims returned nothing;
-- a fresh empty queue now answers that in milliseconds (pipeline.boost_field_queue_state tells an empty queue from a stale one).
-- The build now runs out of the request path: security.boost_fields_queue_refresh_v1 writes the same candidates, by the same rules,
-- into pipeline.boost_field_queue, as a target of the existing rollup dispatcher every 10 minutes (no new cron job). The claim reads the
-- queue when it was refreshed within boost.fields_queue_max_age_minutes, and still leaves out an item read, failed or claimed since;
-- when the queue is older it builds inline as before, so nothing stops if the dispatcher is off. Lanes up to one refresh old are safe:
-- svc_boost_fields_done records candidates only, and each owner's own admission rule decides (unchanged). Nothing is admitted here.
-- G1: a dispatcher target (pipeline.rollup_targets), no cron row. G2: the queue age is a setting. G3: not the consumer API; 75/48 checked.
-- Locks, Layer 4 and cron checked. Nothing dropped or deleted.
-- Replaces: the inline candidate build in security.boost_fields_claim_v1 (kept as the fallback when the queue is stale).
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the new objects

create temp table s1525_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows,
       (select count(*) from pipeline.layer4_review_items where status in ('approved', 'edited_approved', 'rejected')) decided;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if md5(pg_get_functiondef('security.boost_fields_claim_v1(integer)'::regprocedure)) <> '559482e0af6c98e1aba60405eac82a01' then
    raise exception 'pre-check: security.boost_fields_claim_v1 is not the definition read on 2 Dec 2026';
  end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'boost.fields_queue_max_age_minutes', 'Boost fields: oldest candidate queue the claim uses',
   'The boost_fields claim reads its candidates from a queue refreshed every 10 minutes. When the queue is older than this, the claim works the candidates out itself (slower, and can time out at busy times).',
   'number', to_jsonb(30), 10, 240, 'minutes', 911, 'Boost', 'security.boost_fields_claim_v1 (queue from security.boost_fields_queue_refresh_v1, rollup target boost-fields-queue)', 'CF-247 s1525 (IQ-00605)')
on conflict do nothing;

create table if not exists pipeline.boost_field_queue (
  entity_id uuid primary key,
  evidence_id uuid not null,
  storage_path text,
  source_url text,
  title text,
  cc text,
  lanes text[] not null,
  refreshed_at timestamptz not null default now()
);
comment on table pipeline.boost_field_queue is 'CF-247 s1525: the boost_fields candidates (newest own stored course page not yet read, with the gap lanes still open), written by security.boost_fields_queue_refresh_v1 every 10 minutes so the claim does not rebuild them inside the API time limit.';
alter table pipeline.boost_field_queue enable row level security;
revoke all on pipeline.boost_field_queue from public, anon, authenticated;

create table if not exists pipeline.boost_field_queue_state (
  id integer primary key default 1 check (id = 1),
  refreshed_at timestamptz,
  queued integer not null default 0,
  ms integer
);
comment on table pipeline.boost_field_queue_state is 'CF-247 s1525: when the boost_fields candidate queue was last refreshed and how many candidates it holds (an empty queue that is fresh means no work, not a stale queue).';
alter table pipeline.boost_field_queue_state enable row level security;
revoke all on pipeline.boost_field_queue_state from public, anon, authenticated;
insert into pipeline.boost_field_queue_state (id) values (1) on conflict (id) do nothing;

create or replace function security.boost_fields_queue_refresh_v1()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_t0 timestamptz := clock_timestamp();
  v_lanes text[] := security.pipeline_list_v1('boost.fields_lanes');
  v_alias text[] := security.pipeline_list_v1('boost.matrix.country_aliases');
  v_n int; v_gone int;
begin
  if not pg_try_advisory_xact_lock(hashtext('cf247:boost_fields_queue')) then
    return jsonb_build_object('skipped', 'another refresh is running');
  end if;
  create temp table if not exists cf_bfq_new (entity_id uuid primary key, evidence_id uuid, storage_path text, source_url text, title text, cc text, lanes text[]) on commit drop;
  truncate cf_bfq_new;
  -- the same rules as the claim's inline build (s1525 keeps both in step)
  insert into cf_bfq_new
  with pages as (
    select distinct on (e.entity_id) e.entity_id, e.id, e.storage_path, e.source_url, e.content_hash
      from pipeline.evidence_artifacts e
     where e.evidence_type = 'provider_course_page_text' and e.storage_path is not null
     order by e.entity_id, e.captured_at desc nulls last),
  shared as (select p.content_hash from pages p where p.content_hash is not null group by p.content_hash having count(*) > 1),
  base as (
    select c.id as entity_id, a.id as evidence_id, a.storage_path, coalesce(a.source_url, c.course_url) as source_url, c.display_title as title,
           coalesce((select split_part(x, '=', 2) from unnest(v_alias) x where split_part(x, '=', 1) = k.iso_alpha2 limit 1), k.iso_alpha2) as cc,
           array_remove(array[
             case when 'course_description' = any (v_lanes) and nullif(btrim(coalesce(c.description, '')), '') is null
                   and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id and l.field = 'description') then 'course_description' end,
             case when 'delivery_mode' = any (v_lanes) and c.delivery_mode is null
                   and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id and l.field = 'delivery_mode') then 'delivery_mode' end,
             case when 'intakes' = any (v_lanes) and not exists (select 1 from catalogue.course_intakes i where i.course_id = c.id) then 'intakes' end,
             case when 'course_fees' = any (v_lanes) and not exists (select 1 from catalogue.course_fees f where f.course_id = c.id) then 'course_fees' end,
             case when 'aer_entry' = any (v_lanes) and not exists (select 1 from catalogue.course_entry_requirements q where q.course_id = c.id) then 'aer_entry' end], null) as lanes
      from pages a
      join catalogue.courses c on c.id = a.entity_id and c.lifecycle_status = 'active'
      join catalogue.providers p on p.id = c.provider_id
      join ref.countries k on k.id = p.country_id
     where not exists (select 1 from shared h where h.content_hash = a.content_hash)
       and not exists (select 1 from pipeline.boost_field_items x where x.entity_id = c.id and x.evidence_id = a.id
                        and (x.state in ('read', 'no_signal', 'failed') or (x.state = 'claimed' and x.claimed_at > now() - interval '30 minutes'))))  -- fixed: claim lease
  select b.entity_id, b.evidence_id, b.storage_path, b.source_url, b.title, b.cc, b.lanes from base b where cardinality(b.lanes) > 0;

  delete from pipeline.boost_field_queue q where not exists (select 1 from cf_bfq_new n where n.entity_id = q.entity_id);
  get diagnostics v_gone = row_count;
  insert into pipeline.boost_field_queue as q (entity_id, evidence_id, storage_path, source_url, title, cc, lanes, refreshed_at)
  select n.entity_id, n.evidence_id, n.storage_path, n.source_url, n.title, n.cc, n.lanes, now() from cf_bfq_new n
  on conflict (entity_id) do update set evidence_id = excluded.evidence_id, storage_path = excluded.storage_path, source_url = excluded.source_url,
                                       title = excluded.title, cc = excluded.cc, lanes = excluded.lanes, refreshed_at = excluded.refreshed_at;
  get diagnostics v_n = row_count;
  update pipeline.boost_field_queue_state set refreshed_at = now(), queued = v_n, ms = round(extract(epoch from clock_timestamp() - v_t0) * 1000) where id = 1;
  return jsonb_build_object('queued', v_n, 'left_out', v_gone, 'ms', round(extract(epoch from clock_timestamp() - v_t0) * 1000));
end $function$;
revoke all on function security.boost_fields_queue_refresh_v1() from public, anon, authenticated;
comment on function security.boost_fields_queue_refresh_v1() is 'CF-247 s1525: writes the boost_fields candidates into pipeline.boost_field_queue (rollup target boost-fields-queue, every 10 minutes).';

create or replace function security.boost_fields_claim_v1(p_limit integer)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_left int := least(greatest(coalesce(p_limit, 0), 0), 500);  -- fixed: bound on one call; the size is the setting batch.boost_fields
  v_batch text := 'bf-' || to_char(now() at time zone 'utc', 'YYYYMMDD"T"HH24MISS') || '-' || substr(md5(random()::text || clock_timestamp()::text), 1, 6);
  v_lanes text[] := security.pipeline_list_v1('boost.fields_lanes');
  v_alias text[] := security.pipeline_list_v1('boost.matrix.country_aliases');
  v_items jsonb := '[]'::jsonb; v_got jsonb; r record;
  v_fresh boolean;
begin
  if v_left = 0 or cardinality(v_lanes) = 0 then return jsonb_build_object('batch_id', v_batch, 'items', v_items); end if;
  perform pg_advisory_xact_lock(hashtext('cf247:boost_fields_claim'));
  create temp table if not exists cf_bf_cand (entity_id uuid primary key, evidence_id uuid, storage_path text, source_url text, title text, cc text, lanes text[], taken boolean) on commit drop;
  truncate cf_bf_cand;
  -- s1525 (IQ-00605): read the queue refreshed out of the request path when it is fresh enough
  select coalesce(s.refreshed_at > now() - make_interval(mins => security.pipeline_num_v1('boost.fields_queue_max_age_minutes', 30)::int), false)
    into v_fresh from pipeline.boost_field_queue_state s where s.id = 1;
  v_fresh := coalesce(v_fresh, false);
  if v_fresh then
    insert into cf_bf_cand
    select q.entity_id, q.evidence_id, q.storage_path, q.source_url, q.title, q.cc,
           array(select l from unnest(q.lanes) l where l = any (v_lanes)), false
      from pipeline.boost_field_queue q
      join catalogue.courses c on c.id = q.entity_id and c.lifecycle_status = 'active'
     where q.lanes && v_lanes
       and not exists (select 1 from pipeline.boost_field_items x where x.entity_id = q.entity_id and x.evidence_id = q.evidence_id
                        and (x.state in ('read', 'no_signal', 'failed') or (x.state = 'claimed' and x.claimed_at > now() - interval '30 minutes')));  -- fixed: claim lease
  else
  -- every stored own course page not yet read, with the course's gap fields, worked out once (the inline build, kept as the fallback)
  insert into cf_bf_cand
  with pages as (
    select distinct on (e.entity_id) e.entity_id, e.id, e.storage_path, e.source_url, e.content_hash
      from pipeline.evidence_artifacts e
     where e.evidence_type = 'provider_course_page_text' and e.storage_path is not null
     order by e.entity_id, e.captured_at desc nulls last),
  shared as (select p.content_hash from pages p where p.content_hash is not null group by p.content_hash having count(*) > 1),
  base as (
    select c.id as entity_id, a.id as evidence_id, a.storage_path, coalesce(a.source_url, c.course_url) as source_url, c.display_title as title,
           coalesce((select split_part(x, '=', 2) from unnest(v_alias) x where split_part(x, '=', 1) = k.iso_alpha2 limit 1), k.iso_alpha2) as cc,
           array_remove(array[
             case when 'course_description' = any (v_lanes) and nullif(btrim(coalesce(c.description, '')), '') is null
                   and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id and l.field = 'description') then 'course_description' end,
             case when 'delivery_mode' = any (v_lanes) and c.delivery_mode is null
                   and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id and l.field = 'delivery_mode') then 'delivery_mode' end,
             case when 'intakes' = any (v_lanes) and not exists (select 1 from catalogue.course_intakes i where i.course_id = c.id) then 'intakes' end,
             case when 'course_fees' = any (v_lanes) and not exists (select 1 from catalogue.course_fees f where f.course_id = c.id) then 'course_fees' end,
             case when 'aer_entry' = any (v_lanes) and not exists (select 1 from catalogue.course_entry_requirements q where q.course_id = c.id) then 'aer_entry' end], null) as lanes
      from pages a
      join catalogue.courses c on c.id = a.entity_id and c.lifecycle_status = 'active'
      join catalogue.providers p on p.id = c.provider_id
      join ref.countries k on k.id = p.country_id
     where not exists (select 1 from shared h where h.content_hash = a.content_hash)
       and not exists (select 1 from pipeline.boost_field_items x where x.entity_id = c.id and x.evidence_id = a.id
                        and (x.state in ('read', 'no_signal', 'failed') or (x.state = 'claimed' and x.claimed_at > now() - interval '30 minutes'))))  -- fixed: claim lease
  select b.entity_id, b.evidence_id, b.storage_path, b.source_url, b.title, b.cc, b.lanes, false from base b where cardinality(b.lanes) > 0;
  end if;
  -- matrix order: each (country, category) cell by priority, for the categories of the lanes read
  for r in select m.country_code, m.enrichment_category, m.weight, array_agg(split_part(a, '=', 1)) as cell_lanes
             from security.boost_country_category_matrix_v1() m
             join unnest(security.pipeline_list_v1('boost.matrix.lane_categories')) a on split_part(a, '=', 2) = m.enrichment_category
            where m.weight > 0 and split_part(a, '=', 1) = any (v_lanes)
            group by m.country_code, m.enrichment_category, m.weight, m.priority_rank
            order by m.priority_rank loop
    exit when v_left <= 0;
    with pick as (
      update cf_bf_cand d set taken = true
       where d.entity_id in (select z.entity_id from cf_bf_cand z where not z.taken and z.cc = r.country_code and z.lanes && r.cell_lanes order by z.entity_id limit v_left)
      returning d.*),
    ins as (
      insert into pipeline.boost_field_items as t (item_key, entity_id, evidence_id, country_code, category, lanes, state, batch_id, claimed_at)
      select 'bf-' || d.entity_id || '-' || d.evidence_id, d.entity_id, d.evidence_id, r.country_code, r.enrichment_category, d.lanes, 'claimed', v_batch, now() from pick d
      on conflict (item_key) do update set state = 'claimed', batch_id = excluded.batch_id, lanes = excluded.lanes, country_code = excluded.country_code, category = excluded.category,
                                          claimed_at = now(), done_at = null, result_path = null, note = null, cost = null, model_called = null
      returning t.item_key, t.entity_id)
    select coalesce(jsonb_agg(jsonb_build_object('item_key', i.item_key, 'entity', 'course', 'entity_id', d.entity_id, 'evidence_id', d.evidence_id, 'lanes', to_jsonb(d.lanes),
             'storage_path', d.storage_path, 'source_url', d.source_url, 'country_code', r.country_code, 'category', r.enrichment_category, 'weight', r.weight,
             'context', jsonb_build_object('title', d.title))), '[]'::jsonb)
      into v_got from ins i join pick d on d.entity_id = i.entity_id;
    v_items := v_items || v_got;
    v_left := v_left - jsonb_array_length(v_got);
  end loop;
  return jsonb_build_object('batch_id', v_batch, 'items', v_items, 'source', case when v_fresh then 'queue' else 'inline' end);
end $function$;

insert into pipeline.rollup_targets (target_code, legacy_job, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, note)
values ('boost-fields-queue', null, $c$select security.boost_fields_queue_refresh_v1()$c$, md5($c$select security.boost_fields_queue_refresh_v1()$c$),
        '*/10 * * * *', 'A', 50, true, 'live', 15000,
        's1525 (2 Dec 2026, IQ-00605): refreshes the boost_fields candidate queue so svc_boost_fields_claim does not rebuild it inside the API time limit')
on conflict (target_code) do nothing;

-- fill the queue now so the first claim after deploy reads it
select security.boost_fields_queue_refresh_v1();

do $post$
declare b record; v jsonb := security.consumer_api_check_v1();
begin
  select * into b from s1525_before;
  if (select count(*) from pipeline.rollup_targets where target_code = 'boost-fields-queue' and enabled and mode = 'live') <> 1 then raise exception 'post-check: target missing'; end if;
  if (select count(*) from pipeline.boost_field_queue_state where refreshed_at > now() - interval '1 minute') <> 1 then raise exception 'post-check: the queue was not refreshed'; end if;  -- fixed: read-back window
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job) <> b.cron_rows then raise exception 'post-check: locks or cron rows changed'; end if;
  if (select count(*) from pipeline.layer4_review_items where status in ('approved', 'edited_approved', 'rejected')) <> b.decided then raise exception 'post-check: Layer 4 decisions changed'; end if;
end $post$;
