-- CF-247 s1820 (S2-Dev-B, 8 Dec 2026; COORD-20261208-441 item 2, GO for item 7 reads; spend reported, not gated, D51/D52): the "re-qualify
--   automatically" half of item 7. s1819 carries a qualification to the confirmed build only when every sampled item has an identical
--   result there; 53 versions had items not yet read on ac3969b4bb6c. security.mapping_requalify_reads_v1(p_limit) submits, for each such
--   qualified or active version, the qualifying job's items that have no result on the confirmed build: one reader job per route through
--   public.svc_ondemand_submit_v1, with that version's own mapping and the qualifying job's fee year, so the outputs are comparable. The
--   reader then runs on the deployed build, and the carry-forward (mapping-carry-forward) carries the version once every item reads the
--   same; a changed output is reported there as needing a new qualification (the row rule is unchanged).
--   A version is submitted again only after mapping.requalify_resubmit_hours (new setting). Each submission is kept in
--   pipeline.mapping_requalify_reads (new table) and logged. A rollup target runs it (mapping-requalify-reads, catalogued, hourly) with
--   batch.mapping_requalify_reads versions a run (new setting). The read order is the reader's own (stored evidence is read; no fetch).
-- Replaces: nothing.
-- Retires: nothing.
-- G1: one rollup target, catalogued. G2: two settings. G3: no consumer object. Nothing dropped or deleted. Spend: reader container time
-- on stored pages, reported in the reader job record.

create table if not exists pipeline.mapping_requalify_reads (
  id bigint generated always as identity primary key,
  provider_id uuid not null references catalogue.providers(id),
  version integer not null,
  build text not null,
  from_job uuid not null,
  route text not null,
  items integer not null,
  submitted jsonb not null,
  submitted_at timestamptz not null default now()
);
comment on table pipeline.mapping_requalify_reads is 'CF-247 s1820 (COORD-20261208-441): reads submitted so a qualified mapping version''s sampled items have results on the confirmed reader build (then carried by s1819 when unchanged). One row a version, build and route a submission.';
create index if not exists mapping_requalify_reads_version on pipeline.mapping_requalify_reads (provider_id, version, build, submitted_at desc);

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
('pipeline','batch.mapping_requalify_reads','Mapping re-qualification reads: versions a run',
  'How many qualified or active mapping versions get their missing sampled items read on the confirmed reader build a run.',
  'number','20',1,200,'versions',3681,'D74','security.mapping_requalify_reads_v1 (rollup target mapping-requalify-reads)','s1820 COORD-20261208-441'),
('pipeline','mapping.requalify_resubmit_hours','Mapping re-qualification reads: hours before a version is read again',
  'A version whose sampled items were sent to the reader for the confirmed build is not sent again for this many hours.',
  'number','24',1,168,'hours',3682,'D74','security.mapping_requalify_reads_v1','s1820 COORD-20261208-441'),
('pipeline','mapping.requalify_run_seconds','Mapping re-qualification reads: seconds a run may submit for',
  'A run stops sending further versions once it has run this long; the rest go in the next run (each reader submission takes about a second).',
  'number','40',5,240,'seconds',3683,'D74','security.mapping_requalify_reads_v1','s1820 COORD-20261208-441')
on conflict do nothing;

create or replace function security.mapping_requalify_reads_v1(p_limit integer default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_build text := (select s.value #>> '{}' from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.intended_reader_build');
  v_conf record;
  v_limit integer := greatest(1, coalesce(p_limit, security.pipeline_num_v1('batch.mapping_requalify_reads', 20)::integer));
  v_hours numeric := security.pipeline_num_v1('mapping.requalify_resubmit_hours', 24);
  v_secs numeric := security.pipeline_num_v1('mapping.requalify_run_seconds', 40);
  v_t0 timestamptz := clock_timestamp(); v_t1 timestamptz; v_more boolean := false;
  c record; g record; v_year integer; r jsonb;
  v_out jsonb := '[]'::jsonb; v_jobs integer := 0; v_items integer := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if coalesce(v_build, '') !~ '^[0-9a-f]{12}$' then return jsonb_build_object('held', 'NO_INTENDED_BUILD'); end if;  -- fixed: a reader build id is 12 hex
  select * into v_conf from pipeline.reader_build_confirmations x where x.build = v_build and x.superseded_at is null order by x.confirmed_at desc limit 1;
  if v_conf.id is null then return jsonb_build_object('held', 'BUILD_NOT_CONFIRMED', 'build', v_build); end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247.mapping_requalify_reads')) then return jsonb_build_object('skipped', 'another run is in progress'); end if;

  for c in
    select v.provider_id, v.version, v.mapping,
           coalesce((select x.result from pipeline.mapping_module_qualifications x where x.provider_id = v.provider_id and x.version = v.version
                      and (v.qualified_at is null or x.saved_at > v.qualified_at) order by x.saved_at desc limit 1),
                    v.qualification->'against_admitted', v.qualification->'against_pilot') r
      from pipeline.uni_adapter_mapping_versions v
     where v.state in ('qualified', 'active')
       and v.mapping ? 'patterns'  -- a field mapping; a page-text-only version has nothing for the field reader to compare and needs a new qualification
       and not exists (select 1 from pipeline.mapping_module_qualifications x where x.provider_id = v.provider_id and x.version = v.version
                        and x.reader_build = v_build and x.saved_at >= v_conf.confirmed_at)
       and (coalesce(v.qualification->>'reader_build', '') <> v_build or nullif(v.qualification->>'bound_at', '')::timestamptz < v_conf.confirmed_at)
       and not exists (select 1 from pipeline.mapping_requalify_reads q where q.provider_id = v.provider_id and q.version = v.version and q.build = v_build
                        and q.submitted_at > now() - make_interval(hours => v_hours::integer))
     order by (v.state = 'active') desc, v.provider_id, v.version desc
     limit v_limit
  loop
    if clock_timestamp() - v_t0 > make_interval(secs => v_secs::double precision) then v_more := true; exit; end if;
    if c.r is null or not pg_input_is_valid(c.r->>'job', 'uuid') or coalesce((c.r->>'passed')::boolean, false) is not true then continue; end if;
    select m.fee_year into v_year from pipeline.reader_job_manifests m where m.job_id = (c.r->>'job')::uuid;
    -- the qualifying job's items with no result on the confirmed build from a job on this university and version (as s1819 compares)
    for g in
      select q0.route, array_agg(distinct q0.evidence_id) ids
        from (select r0.evidence_id, r0.evidence_sha256, r0.route
                from pipeline.reader_job_items i0
                join pipeline.reader_job_results r0 on r0.evidence_id = i0.evidence_id and r0.route = i0.route and r0.reader_version = i0.result_reader_version
               where i0.job_id = (c.r->>'job')::uuid and r0.status = 'ok') q0
       where not exists (
               select 1 from pipeline.reader_job_results r1 join pipeline.reader_job_manifests mf on mf.job_id = r1.job_id
                where r1.evidence_id = q0.evidence_id and r1.route = q0.route and r1.evidence_sha256 is not distinct from q0.evidence_sha256
                  and r1.status = 'ok' and r1.reader_build = v_build
                  and exists (select 1 from jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) mp
                               where mp->>'provider_id' = c.provider_id::text and mp->>'mapping_version' = c.version::text))
         and q0.route in ('fields_v1', 'pdf_tables', 'calendar_v1', 'page_text_v1')  -- fixed: the stored-page routes public.svc_ondemand_submit_v1 reads
       group by q0.route
    loop
      begin
        v_t1 := clock_timestamp();
        r := public.svc_ondemand_submit_v1(c.provider_id, g.route, g.ids, null,
               jsonb_build_object('by_provider', jsonb_build_object(c.provider_id::text, c.mapping)), v_year,
               format('s1820 item 7: read sampled items of mapping v%s on confirmed build %s for carry-forward', c.version, v_build));
        insert into pipeline.mapping_requalify_reads(provider_id, version, build, from_job, route, items, submitted)
        values (c.provider_id, c.version, v_build, (c.r->>'job')::uuid, g.route, cardinality(g.ids), r);
        v_jobs := v_jobs + coalesce(jsonb_array_length(r->'jobs'), 0); v_items := v_items + cardinality(g.ids);
        v_out := v_out || jsonb_build_array(jsonb_build_object('provider_id', c.provider_id, 'version', c.version, 'route', g.route, 'items', cardinality(g.ids), 'jobs', r->'jobs',
                                                     'ms', (extract(epoch from clock_timestamp() - v_t1) * 1000)::integer));
      exception when others then
        -- kept, so a refused version waits the resubmit window like a submitted one
        insert into pipeline.mapping_requalify_reads(provider_id, version, build, from_job, route, items, submitted)
        values (c.provider_id, c.version, v_build, (c.r->>'job')::uuid, g.route, cardinality(g.ids), jsonb_build_object('refused', left(sqlerrm, 300)));
        v_out := v_out || jsonb_build_array(jsonb_build_object('provider_id', c.provider_id, 'version', c.version, 'route', g.route, 'refused', left(sqlerrm, 300)));
      end;
    end loop;
  end loop;
  if v_items > 0 then
    insert into pipeline.admin_control_events(area, action, target, detail, actor)
    values ('mapping', 'qualification_requalify_reads', 'build ' || v_build,
            jsonb_build_object('decision', 'COORD-20261208-441: sampled items read on the confirmed build for carry-forward', 'build', v_build, 'confirmation', v_conf.id,
                               'items', v_items, 'jobs', v_jobs, 'submissions', v_out), null);
  end if;
  return jsonb_build_object('build', v_build, 'items', v_items, 'jobs', v_jobs, 'stopped_for_time', v_more, 'submissions', v_out);
end $function$;
comment on function security.mapping_requalify_reads_v1(integer) is
  'CF-247 s1820 (COORD-20261208-441): submits reads of a qualified mapping version''s sampled items that have no result on the confirmed reader build (its own mapping and fee year), so s1819 can carry the qualification or report a change.';
revoke all on function security.mapping_requalify_reads_v1(integer) from public, anon, authenticated;
grant execute on function security.mapping_requalify_reads_v1(integer) to service_role;

insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values('mapping-requalify-reads',null,'select security.mapping_requalify_reads_v1()',md5('select security.mapping_requalify_reads_v1()'),
 '7 * * * *','A',31,true,'live',30000,interval '3 hours','s1820 (item 7): reads the sampled items a qualified mapping lacks on the confirmed reader build.')
on conflict do nothing;
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('mapping-requalify-reads','Platform upkeep',26,'Sampled items read on a confirmed build',
 'Sends the reader the sampled items of each qualified mapping that have no result on the confirmed build, so its qualification can be carried or re-done.',6,true,null)
on conflict do nothing;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('table', 'pipeline.mapping_requalify_reads', 'L4 admit', 'Admission', 'Reads submitted for qualified mappings on the confirmed reader build', 'active', '{}'::text[], 's1820', 'COORD-20261208-441'),
  ('function', 'security.mapping_requalify_reads_v1', 'L4 admit', 'Admission', 'Submits the sampled items a qualified mapping lacks on the confirmed build', 'active', '{}'::text[], 's1820', 'COORD-20261208-441'),
  ('job', 'mapping-requalify-reads', 'L4 admit', 'Admission', 'Rollup target: requalification reads, hourly', 'active', '{}'::text[], 's1820', 'COORD-20261208-441'),
  ('setting', 'batch.mapping_requalify_reads', 'L4 admit', 'Admission', 'Versions a requalification-reads run', 'active', '{}'::text[], 's1820', 'COORD-20261208-441'),
  ('setting', 'mapping.requalify_resubmit_hours', 'L4 admit', 'Admission', 'Hours before a version is read again', 'active', '{}'::text[], 's1820', 'COORD-20261208-441'),
  ('setting', 'mapping.requalify_run_seconds', 'L4 admit', 'Admission', 'Seconds a requalification-reads run may submit for', 'active', '{}'::text[], 's1820', 'COORD-20261208-441')
on conflict do nothing;
