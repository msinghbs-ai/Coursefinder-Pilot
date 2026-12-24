-- CF-247 s2175 (COORD-S1 release 168 item 2, first change; release 168 addendum; release 170 §1): aer.sources, rolled back. The university and its
-- address are picked at run time from live rows: an active university with an open stored HTML copy of an own-site page that is not yet one of its
-- entry sources. No university, address, country, minimum or year is written here.
--   (1) the key refuses a global list, a text that is not a page address, and an address that is not on the university's own site;
--   (2) the key takes the university's own address (reader_rule_set_v1, logged);
--   (3) security.aer_rule_sources_sync_v1 makes the address an entry source on its newest open stored copy (found_via manual, read_via stored) and
--       counts a configured own-site address with no stored copy as AER_SOURCE_NO_STORED_COPY;
--   (4) a second sync adds and refreshes nothing (same source row);
--   (5) Admit now field aer for that university sends the new source to entry_tables_v1 and carries the skip reason in its counts;
--   (6) a source superseded by another (inactive) is not sent by the field.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare c record; r jsonb; r2 jsonb; v_actor uuid; v_unit uuid; u pipeline.admit_now_units; v_src uuid; v_missing text; v_other uuid; v_seen jsonb; v_inact record;
begin
  select a.actor_user_id into v_actor from pipeline.ondemand_api_actors a where a.enabled order by a.key_name limit 1;
  if v_actor is null then raise exception 'test setup: no enabled lane actor'; end if;
  -- recent open HTML copies first (bounded), then the own-host and source checks on that short list only
  select e.entity_id pid, e.source_url url, e.id ev into c
    from (select e0.* from pipeline.evidence_artifacts e0
           where e0.evidence_type = 'source_snapshot' and e0.captured_at > now() - interval '30 days' and e0.storage_path is not null
             and e0.storage_path !~* '\.pdf' and coalesce(e0.mime_type, '') ~* 'html' and e0.content_hash ~ '^[0-9a-f]{64}$' and e0.valid_to is null
             and e0.source_url ~ '^https://[^/]+/[^?#]+$' and e0.source_url ~* '(entry|admission|requirement|international)'
           order by e0.captured_at desc limit 300) e
    join catalogue.providers p on p.id = e.entity_id and p.lifecycle_status = 'active'
   where not exists (select 1 from pipeline.entry_matrix_sources s where s.provider_id = e.entity_id and rtrim(s.url, '/') = rtrim(e.source_url, '/'))
     and not exists (select 1 from pipeline.admit_now_units q where q.provider_id = e.entity_id and q.state in ('queued', 'running'))
     and security.reader_rule_v1(e.entity_id, 'aer', 'sources', null) is null
     and security.provider_page_host_v1(e.entity_id, e.source_url) = 'own'
   order by e.captured_at desc limit 1;
  if c.pid is null then raise exception 'test setup: no university with an open stored own-site HTML copy outside its entry sources'; end if;
  -- the newest open copy of that address is the one the sync must choose
  select e.id into c.ev from pipeline.evidence_artifacts e
   where e.entity_id = c.pid and rtrim(e.source_url, '/') = rtrim(c.url, '/') and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$' and e.valid_to is null
   order by e.captured_at desc nulls last, e.created_at desc limit 1;
  v_missing := c.url || '-s2175-no-stored-copy';
  -- (1)
  begin
    perform security.reader_rule_set_v1('global', null, 'aer', 'sources', jsonb_build_array(c.url), 's2175 test global');
    raise exception 's2175 (1): a global list was taken';
  exception when sqlstate '22023' then if position('set per university' in sqlerrm) = 0 then raise exception 's2175 (1) global: %', sqlerrm; end if;
  end;
  begin
    perform security.reader_rule_set_v1('provider', c.pid, 'aer', 'sources', '["entry requirements page"]'::jsonb, 's2175 test text');
    raise exception 's2175 (1): a text that is not an address was taken';
  exception when sqlstate '22023' then if position('is not a page address' in sqlerrm) = 0 then raise exception 's2175 (1) text: %', sqlerrm; end if;
  end;
  select p.id into v_other from (select p0.id from catalogue.providers p0 where p0.lifecycle_status = 'active' and p0.id <> c.pid order by p0.id limit 20) p
   where security.provider_page_host_v1(p.id, c.url) is distinct from 'own' order by p.id limit 1;
  begin
    perform security.reader_rule_set_v1('provider', v_other, 'aer', 'sources', jsonb_build_array(c.url), 's2175 test other host');
    raise exception 's2175 (1): another university''s address was taken';
  exception when sqlstate '22023' then if position('own site' in sqlerrm) = 0 then raise exception 's2175 (1) host: %', sqlerrm; end if;
  end;
  -- (2)
  r := security.reader_rule_set_v1('provider', c.pid, 'aer', 'sources', jsonb_build_array(c.url, v_missing), 's2175 rolled-back test');
  if not coalesce((r->>'ok')::boolean, false) then raise exception 's2175 (2): %', r; end if;
  -- (3)
  r := security.aer_rule_sources_sync_v1(c.pid);
  if (r->>'added')::int <> 1 or (r->>'sources')::int <> 1 or coalesce((r->'held'->>'AER_SOURCE_NO_STORED_COPY')::int, 0) <> 1 then raise exception 's2175 (3): %', r; end if;
  select s.id into v_src from pipeline.entry_matrix_sources s
   where s.provider_id = c.pid and s.url = c.url and s.evidence_id = c.ev and s.found_via = 'manual' and s.read_via = 'stored' and s.status = 'found';
  if v_src is null then raise exception 's2175 (3): no source row on the newest stored copy'; end if;
  -- (4)
  r2 := security.aer_rule_sources_sync_v1(c.pid);
  if (r2->>'added')::int <> 0 or (r2->>'refreshed')::int <> 0 or r2->'source_ids' <> jsonb_build_array(v_src) then raise exception 's2175 (4): %', r2; end if;
  -- (5)
  r := security.admit_now_enqueue_v1(jsonb_build_object('universities', jsonb_build_array(c.pid::text), 'fields', jsonb_build_array('aer')), v_actor, 'test');
  select ru.unit_id into v_unit from pipeline.admit_now_request_units ru where ru.request_id = (r->>'request_id')::uuid;
  update pipeline.admit_now_units set state = 'running', started_at = now(), phase = (security.admit_now_phases_v1(fields))[1], courses = 0 where id = v_unit;
  perform security.admit_now_chunk_v1(v_unit, 200);
  r := security.admit_now_chunk_v1(v_unit, 200);
  select * into u from pipeline.admit_now_units where id = v_unit;
  if u.detail->>'aer_stage' = 'reading' then
    if not exists (select 1 from pipeline.reader_submissions q where q.job_id::text in (select jsonb_array_elements_text(u.detail->'aer_jobs')) and q.route = 'entry_tables_v1') then
      raise exception 's2175 (5): no entry_tables_v1 submission'; end if;
    if coalesce((u.detail->'aer_held_at_submit'->>'AER_SOURCE_NO_STORED_COPY')::int, 0) <> 1 then raise exception 's2175 (5): skip reason not carried: %', u.detail; end if;
  else
    -- the stored copy was not sendable (no readable HTML for the container): the unit ends with the reasons counted, never silently
    if coalesce((u.counts->'aer'->'held'->>'AER_SOURCE_NO_STORED_COPY')::int, 0) <> 1 then raise exception 's2175 (5): % %', r, u.counts; end if;
  end if;
  v_seen := jsonb_build_object('provider', c.pid, 'source', v_src, 'sync', r2, 'step', r->>'state', 'held_at_submit', u.detail->'aer_held_at_submit');
  -- (6) a university with a superseded (inactive) source that has a stored copy: the field does not send that copy
  select s.provider_id pid, s.evidence_id ev into v_inact from pipeline.entry_matrix_sources s join catalogue.providers p on p.id = s.provider_id and p.lifecycle_status = 'active'
   where s.status = 'inactive' and s.evidence_id is not null
     and not exists (select 1 from pipeline.admit_now_units q where q.provider_id = s.provider_id and q.state in ('queued', 'running'))
     and not exists (select 1 from pipeline.entry_matrix_sources s2 where s2.provider_id = s.provider_id and s2.evidence_id = s.evidence_id and s2.status <> 'inactive')
   order by s.provider_id limit 1;
  if v_inact.pid is not null then
    r := security.admit_now_enqueue_v1(jsonb_build_object('universities', jsonb_build_array(v_inact.pid::text), 'fields', jsonb_build_array('aer')), v_actor, 'test');
    select ru.unit_id into v_unit from pipeline.admit_now_request_units ru where ru.request_id = (r->>'request_id')::uuid;
    update pipeline.admit_now_units set state = 'running', started_at = now(), phase = (security.admit_now_phases_v1(fields))[1], courses = 0 where id = v_unit;
    perform security.admit_now_chunk_v1(v_unit, 200);
    perform security.admit_now_chunk_v1(v_unit, 200);
    select * into u from pipeline.admit_now_units where id = v_unit;
    -- the field counts its sources: the own-site stored ones that are not superseded, and the superseded one is not among them
    if u.detail->>'aer_stage' = 'reading' and (u.detail->>'aer_sources')::int <> (select count(*) from pipeline.entry_matrix_sources s join pipeline.evidence_artifacts e on e.id = s.evidence_id
          where s.provider_id = v_inact.pid and s.status <> 'inactive' and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
            and security.provider_page_host_v1(s.provider_id, s.url) = 'own') then
      raise exception 's2175 (6): the field sent % sources, superseded ones included', u.detail->>'aer_sources'; end if;
    if u.detail->>'aer_stage' is distinct from 'reading' and exists (select 1 from pipeline.entry_matrix_sources s join pipeline.evidence_artifacts e on e.id = s.evidence_id
          where s.provider_id = v_inact.pid and s.status <> 'inactive' and e.storage_path is not null and security.provider_page_host_v1(s.provider_id, s.url) = 'own'
            and (coalesce(e.mime_type, '') !~* 'pdf' and e.storage_path !~* '\.pdf')) then
      raise exception 's2175 (6): a readable source was not sent: %', u.counts; end if;
    v_seen := v_seen || jsonb_build_object('inactive_case', v_inact.pid, 'inactive_step', u.detail->'aer_stage', 'inactive_counts', u.counts->'aer');
  end if;
  raise exception 'CF-DBTEST-PASSED s2175_aer_sources_rule_key %', v_seen;
end $t$;
