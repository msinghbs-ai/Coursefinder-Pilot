-- CF-247 s1694, D68. Register governed action routes and verify reusable stored course evidence.
-- Replaces: nothing.
-- Retires: nothing.

create table pipeline.brain_action_routes (
  action_kind text primary key,
  toolset_key text not null references pipeline.platform_toolsets(key),
  target regprocedure,
  execution_mode text not null check (execution_mode in ('observation','registered_service','pending_gate')),
  required_gate text not null,
  unique (action_kind,toolset_key),
  check (execution_mode='pending_gate' or target is not null)
);
comment on table pipeline.brain_action_routes is 'D68: typed references to approved toolset routes. Registered services keep their existing authorisation, input and spend gates.';
revoke all on pipeline.brain_action_routes from public,anon,authenticated,service_role;

-- The artifact must belong to the active, bound course and have a successful reader result for its exact hash.
-- This is an evidence receipt, so its payload contains metadata only.
create function security.brain_stored_read_v1(p_gap bigint) returns jsonb
language sql stable security definer set search_path='' as $fn$
  select coalesce((
    select jsonb_build_object('status','verified','evidence_id',e.id,'sha256',e.content_hash,
      'reader_job_id',r.job_id,'reader_version',r.reader_version,'actual_usd',0)
    from pipeline.gap_register g
    join pipeline.evidence_artifacts e
      on e.id=case when g.evidence->>'evidence_id' ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
                then (g.evidence->>'evidence_id')::uuid end
    join pipeline.coverage_course_pages cp on cp.evidence_id=e.id and cp.provider_id=g.provider_id
      and cp.status='bound' and cp.read_status='read'
    join catalogue.courses c on c.id=cp.course_id and c.provider_id=g.provider_id and c.lifecycle_status='active'
    cross join lateral (
      select lower(substring(e.source_url from '(?i)^https?://([a-z0-9.-]+)(?:/|[?#]|$)')) as host
    ) source
    cross join lateral (
      select j.job_id,j.reader_version,j.recorded_at
      from pipeline.reader_job_results j
      where j.evidence_id=e.id and j.evidence_sha256=e.content_hash and j.route='page_text_v1'
        and j.status='ok' and jsonb_typeof(j.output->'text')='string' and nullif(btrim(j.output->>'text'),'') is not null
      order by j.recorded_at desc,j.job_id limit 1
    ) r
    where g.id=p_gap and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
      and (e.valid_to is null or e.valid_to>now())
      and pipeline.evidence_provider_v1(e.entity_id,e.metadata,e.id)=g.provider_id
      and e.content_hash=g.evidence->>'sha256' and c.id::text=g.evidence->>'course_id'
      and exists (
        select from unnest(security.provider_hosts_v1(g.provider_id)) as allowed(host)
        where source.host=allowed.host or right(source.host,length(allowed.host)+1)='.'||allowed.host
      )
    order by r.recorded_at desc,c.id limit 1
  ),jsonb_build_object('status','no_verified_stored_read','actual_usd',0))
$fn$;
revoke all on function security.brain_stored_read_v1(bigint) from public,anon,authenticated,service_role;

insert into pipeline.brain_action_routes(action_kind,toolset_key,target,execution_mode,required_gate) values
  ('observe_dispatcher','pipeline','security.brain_dispatch_progress_v1(bigint)'::regprocedure,'observation',
    'An existing E2 flag and matching E3b gap.'),
  ('stored_read','pipeline','security.brain_stored_read_v1(bigint)'::regprocedure,'observation',
    'A current first-party artifact bound to the active course, with matching SHA-256 and successful stored text.'),
  ('http_read','edge_functions',null,'pending_gate',
    'A plain HTTP route with owned-host and robots checks and no paid fallback. direct_first is not a plain-only contract.'),
  ('scrape','firecrawl','security.ondemand_page_capture_v2(uuid,text,text,text,text,text)'::regprocedure,'registered_service',
    'Existing approved source scope, capture route, budget reservation and settlement. Challenge responses are evidence of a refusal.'),
  ('map','firecrawl','security.ondemand_site_map_v1(uuid,text[],text,text,uuid)'::regprocedure,'registered_service',
    'Existing owned-root allowlist, map reuse window and spend reservation.'),
  ('crawl','firecrawl','security.ondemand_crawl_start_v1(uuid,text,text)'::regprocedure,'registered_service',
    'Existing on-demand window, scoped provider, crawl limits and reservation.'),
  ('search','serper',null,'pending_gate',
    'D67 governed website discovery with a provider-bound query, search budget and candidate proof.'),
  ('registration_row','pipeline','security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure,'registered_service',
    'An active schedule registration, scoped hashed artifact, existing preview and the s1711 C77 basis-aware comparison.'),
  ('mapping_draft','pipeline','security.uni_adapter_mapping_save_v1(uuid,jsonb,text,jsonb,text,text)'::regprocedure,'registered_service',
    'Provider-scoped C80 validation for a new draft. Activation remains in D56.'),
  ('requalify','pipeline','security.engine_module_qualify_v1(uuid,integer,uuid,text,text)'::regprocedure,'pending_gate',
    'The engine needs a governed requalify stage to produce a completed, pinned reader job. Activation remains in D56.'),
  ('ai_plan','openrouter','security.engine_pilot_start_v1()'::regprocedure,'registered_service',
    'Existing D63 capped planning, sandbox and review path. A single gap may use only its own reservation and plan.');

alter table pipeline.brain_playbook_steps add constraint brain_playbook_step_route_fk
  foreign key (action_kind,toolset_key) references pipeline.brain_action_routes(action_kind,toolset_key);

insert into pipeline.release_records(release,migration_version,functions)
values ('s1694','20261213132000',jsonb_build_object(
  'security.brain_stored_read_v1(bigint)',md5(pg_get_functiondef('security.brain_stored_read_v1(bigint)'::regprocedure))));
