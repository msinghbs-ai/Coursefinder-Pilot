-- CF-247 s1406 (30 Nov 2026, S1-Build; DW-19.N1 release 2, PC-20261130-1235-ALL-LANES "complete DW-19.N1 L1 lineage proof, L4 decision proof and
-- native admission read-back", PC-20261130-1505-OUTCOME "then L1 lineage/native admission readback"): two read-only checks, so a native GDAM
-- admission is proved from the database itself and never from a lane's own report.
--   security.gdam_l1_lineage_check_v1(): every Layer 1 register observation (catalogue.course_regulatory_observations, the RM2 s1425 writer) has a
--     registered source, evidence from that same source, a course that still holds the registered code, a content hash and a snapshot time, and
--     each (course, scheme, code) has at most one current observation. It returns the counts, each fault kind and a sample of faulty rows.
--   security.gdam_admission_trace_v1(item): one GDAM receipt (pipeline.structured_intake_items) traced end to end: the submitter and whether it is
--     a registered native module, the governed writer and its result, the Layer 4 item and its decision, the canonical rows it made (entry rows,
--     matrix rows of its run, or the scholarship), the consumer document of the course, and the audit events. It names the stage reached:
--     received, held, rejected, compared, proposed, admitted (a canonical row is active) or published (the course document or award is published).
--   security.gdam_admission_readback_v1(since, native_only): the stage counts by submitter and domain since a time, and the traces of the native
--     receipts (all receipts when native_only is false), newest first.
-- None writes. No client role can run them. The sample size is the setting gdam.readback_sample_rows (G2).
-- Replaces: nothing
-- Retires: nothing
-- Consumer API: no frozen object changes. G1: no job. G2: gdam.readback_sample_rows.

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'gdam.readback_sample_rows', 'GDAM read-back: rows listed per check',
   'How many faulty Layer 1 observations, and how many receipt traces, the GDAM lineage check and admission read-back list. The counts always cover every row; this only limits the listed examples.',
   'number', to_jsonb(20), 1, 200, 'rows', 1598, 'Services & limits',
   'security.gdam_l1_lineage_check_v1, security.gdam_admission_readback_v1',
   'CF-247 s1406, DW-19.N1 release 2 (PC-20261130-1235-ALL-LANES)')
on conflict do nothing;

create function security.gdam_l1_lineage_check_v1()
returns jsonb language plpgsql stable security definer
set search_path to 'pg_catalog', 'public', 'pg_temp' as $f$
declare
  v_n int := greatest(1, least(200, security.pipeline_num_v1('gdam.readback_sample_rows', 20)::int));
  v_out jsonb;
begin
  with o as (
    select o.id, o.course_id, o.scheme, o.registration_code, o.status, o.source_id, o.evidence_id, o.content_hash, o.source_snapshot_at,
           s.id as s_id, e.id as e_id, e.source_id as e_source, c.id as c_id,
           exists (select 1 from catalogue.course_registrations cr where cr.course_id = o.course_id and lower(cr.scheme) = lower(o.scheme)
                    and upper(cr.registration_code) = upper(o.registration_code)) as code_held
      from catalogue.course_regulatory_observations o
      left join pipeline.sources s on s.id = o.source_id
      left join pipeline.evidence_artifacts e on e.id = o.evidence_id
      left join catalogue.courses c on c.id = o.course_id),
  f as (
    select o.*, case when s_id is null then 'no_source' when e_id is null then 'no_evidence'
                     when e_source is distinct from source_id then 'evidence_other_source' when c_id is null then 'no_course'
                     when not code_held then 'code_not_registered' when content_hash is null then 'no_hash'
                     when source_snapshot_at is null then 'no_snapshot' end as fault
      from o),
  dup as (
    select course_id, scheme, registration_code, count(*) as n from catalogue.course_regulatory_observations
     where status = 'current' group by 1, 2, 3 having count(*) > 1)
  select jsonb_build_object(
    'checked_at', now(),
    'observations', (select coalesce(jsonb_object_agg(status, n), '{}'::jsonb) from (select status, count(*) n from f group by 1) x),
    'faults', (select coalesce(jsonb_object_agg(fault, n), '{}'::jsonb) from (select fault, count(*) n from f where fault is not null group by 1) x),
    'duplicate_current', (select count(*) from dup),
    'sample', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'course_id', course_id, 'scheme', scheme, 'code', registration_code,
                                                            'status', status, 'fault', fault) order by id), '[]'::jsonb)
                 from (select * from f where fault is not null order by id limit v_n) x),
    'duplicate_sample', (select coalesce(jsonb_agg(jsonb_build_object('course_id', course_id, 'scheme', scheme, 'code', registration_code, 'current', n)
                                                   order by course_id), '[]'::jsonb)
                           from (select * from dup order by course_id limit v_n) x),
    'ok', not exists (select 1 from f where fault is not null) and not exists (select 1 from dup))
  into v_out;
  return v_out;
end $f$;
comment on function security.gdam_l1_lineage_check_v1() is
  'CF-247 s1406 (DW-19.N1 release 2): read-only lineage check of every Layer 1 register observation: registered source, evidence from that source, course still holding the code, content hash, snapshot time; at most one current observation per course, scheme and code. Sample size: setting gdam.readback_sample_rows.';
revoke all on function security.gdam_l1_lineage_check_v1() from public, anon, authenticated, service_role;

create function security.gdam_admission_trace_v1(p_item uuid)
returns jsonb language plpgsql stable security definer
set search_path to 'pg_catalog', 'public', 'pg_temp' as $f$
declare
  i pipeline.structured_intake_items%rowtype;
  m pipeline.native_intake_modules%rowtype;
  a jsonb; v_l4 jsonb; v_rows jsonb; v_matrix jsonb; v_sch jsonb; v_doc jsonb; v_events jsonb;
  v_active boolean := false; v_published boolean := false; v_stage text;
begin
  select * into i from pipeline.structured_intake_items where id = p_item;
  if not found then return jsonb_build_object('item_id', p_item, 'found', false); end if;
  select * into m from pipeline.native_intake_modules where module_key = i.submitter;
  a := coalesce(i.verification->'admission', '{}'::jsonb);

  select jsonb_build_object('id', l.id, 'field_code', l.field_code, 'status', l.status, 'decided_at', l.decided_at)
    into v_l4 from pipeline.layer4_review_items l where l.id = i.review_item_id;

  select jsonb_agg(jsonb_build_object('id', r.id, 'status', r.status, 'audience', r.audience, 'evidence_id', r.evidence_id) order by r.id),
         coalesce(bool_or(r.status = 'active'), false)
    into v_rows, v_active
    from catalogue.course_entry_requirements r where r.id = any (coalesce(i.row_ids, '{}'::uuid[]));

  if a->>'run_id' ~ '^[0-9a-f-]{36}$' then
    select jsonb_build_object('run_id', a->>'run_id', 'rows', count(*), 'active', count(*) filter (where x.status = 'active'))
      into v_matrix from catalogue.provider_entry_matrix x where x.run_id = (a->>'run_id')::uuid;
    v_active := v_active or coalesce((v_matrix->>'active')::int, 0) > 0;
  end if;

  if a->>'scholarship_id' ~ '^[0-9a-f-]{36}$' then
    select jsonb_build_object('id', s.id, 'lifecycle_status', s.lifecycle_status, 'publication_status', s.publication_status, 'updated_at', s.updated_at)
      into v_sch from scholarship.scholarships s where s.id = (a->>'scholarship_id')::uuid;
    v_active := v_active or coalesce(v_sch->>'lifecycle_status', '') = 'active';
    v_published := v_published or (coalesce(v_sch->>'lifecycle_status', '') = 'active' and coalesce(v_sch->>'publication_status', '') = 'published');
  end if;

  if i.course_id is not null then
    select jsonb_build_object('publication_status', d.publication_status, 'updated_at', d.updated_at, 'refreshed_after_receipt', d.updated_at >= i.updated_at)
      into v_doc from search.course_documents d where d.course_id = i.course_id;
    v_published := v_published or (v_active and v_sch is null and coalesce(v_doc->>'publication_status', '') = 'published');
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'area', e.area, 'action', e.action, 'at', e.created_at) order by e.id), '[]'::jsonb)
    into v_events from pipeline.admin_control_events e
   where e.area in ('structured_intake', 'gdam') and e.created_at >= i.created_at - interval '1 minute'  -- fixed: clock tolerance of the audit time
     and (e.detail->>'item_id' = i.id::text or (i.review_item_id is not null and e.detail->>'review_item_id' = i.review_item_id::text));

  v_stage := case when v_published then 'published' when v_active then 'admitted'
                  when i.status = 'proposed' or coalesce(v_l4->>'status', '') = 'pending' then 'proposed'
                  when i.status in ('held', 'rejected', 'compared') then i.status else 'received' end;

  return jsonb_build_object(
    'item_id', i.id, 'found', true, 'stage', v_stage,
    'submitter', i.submitter, 'native', i.submitter like 'native-%', 'module_registered', m.module_key is not null, 'module_enabled', coalesce(m.enabled, false),
    'module_layer', m.layer, 'domain', i.domain, 'scope', i.scope, 'provider_id', i.provider_id, 'course_id', i.course_id,
    'status', i.status, 'reason', left(i.status_reason, 300), 'received_at', i.created_at, 'updated_at', i.updated_at,
    'evidence_ids', to_jsonb(coalesce(i.evidence_ids, '{}'::uuid[])),
    'evidence_found', (select count(*) from pipeline.evidence_artifacts e where e.id = any (coalesce(i.evidence_ids, '{}'::uuid[]))),
    'writer', a->>'writer', 'writer_result', a->'writer_result',
    'layer4', v_l4, 'entry_rows', v_rows, 'matrix', v_matrix, 'scholarship', v_sch, 'course_document', v_doc, 'events', v_events);
end $f$;
comment on function security.gdam_admission_trace_v1(uuid) is
  'CF-247 s1406 (DW-19.N1 release 2): read-only end-to-end trace of one GDAM receipt: submitter and native module, governed writer and result, Layer 4 item, canonical rows (entry rows, matrix run rows, scholarship), course document and audit events; names the stage reached (received, held, rejected, compared, proposed, admitted, published).';
revoke all on function security.gdam_admission_trace_v1(uuid) from public, anon, authenticated, service_role;

create function security.gdam_admission_readback_v1(p_since timestamptz default null, p_native_only boolean default true)
returns jsonb language plpgsql stable security definer
set search_path to 'pg_catalog', 'public', 'pg_temp' as $f$
declare
  v_n int := greatest(1, least(200, security.pipeline_num_v1('gdam.readback_sample_rows', 20)::int));
  v_out jsonb;
begin
  with t as (
    select security.gdam_admission_trace_v1(i.id) as tr, i.created_at
      from pipeline.structured_intake_items i
     where (p_since is null or i.updated_at >= p_since) and (not p_native_only or i.submitter like 'native-%'))
  select jsonb_build_object(
    'checked_at', now(), 'since', p_since, 'native_only', p_native_only,
    'modules', (select coalesce(jsonb_agg(jsonb_build_object('module_key', module_key, 'layer', layer, 'enabled', enabled, 'domains', domains) order by module_key), '[]'::jsonb)
                  from pipeline.native_intake_modules),
    'receipts', (select count(*) from t),
    'stages', (select coalesce(jsonb_object_agg(k, n), '{}'::jsonb) from (
                 select (tr->>'submitter') || '/' || (tr->>'domain') || '/' || (tr->>'stage') as k, count(*) as n from t group by 1) x),
    'traces', (select coalesce(jsonb_agg(tr order by created_at desc), '[]'::jsonb) from (select tr, created_at from t order by created_at desc limit v_n) x))
  into v_out;
  return v_out;
end $f$;
comment on function security.gdam_admission_readback_v1(timestamptz, boolean) is
  'CF-247 s1406 (DW-19.N1 release 2): read-only GDAM admission read-back: native modules, receipt stage counts by submitter, domain and stage since a time, and the newest receipt traces (native receipts only by default). Sample size: setting gdam.readback_sample_rows.';
revoke all on function security.gdam_admission_readback_v1(timestamptz, boolean) from public, anon, authenticated, service_role;

do $post$
declare v jsonb := security.consumer_api_check_v1(); r jsonb; l jsonb;
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
  if exists (select 1 from pg_proc p where p.pronamespace = 'security'::regnamespace
               and p.proname in ('gdam_l1_lineage_check_v1', 'gdam_admission_trace_v1', 'gdam_admission_readback_v1')
               and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute')
                    or has_function_privilege('service_role', p.oid, 'execute'))) then
    raise exception 'post-check: a read-back function is open to a client role';
  end if;
  r := security.gdam_admission_readback_v1(null, false);
  if (r->>'receipts')::int <> (select count(*) from pipeline.structured_intake_items) then raise exception 'post-check: the read-back missed receipts: %', r->'receipts'; end if;
  if (security.gdam_admission_trace_v1(gen_random_uuid())->>'found')::boolean then raise exception 'post-check: an unknown item was found'; end if;
  l := security.gdam_l1_lineage_check_v1();
  if l->'observations' is null then raise exception 'post-check: the lineage check returned no counts'; end if;
  raise notice 'CF-247 s1406: receipts % stages %; L1 lineage ok % faults % duplicate_current %', r->'receipts', r->'stages', l->'ok', l->'faults', l->'duplicate_current';
end $post$;
