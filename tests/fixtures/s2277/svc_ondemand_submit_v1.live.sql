-- CF-247 s2277 fixture: svc_ondemand_submit_v1 as live on 30 Dec 2026 (md5 15765756). A scratch database only.
CREATE OR REPLACE FUNCTION public.svc_ondemand_submit_v1(p_provider uuid, p_route text, p_evidence uuid[] DEFAULT NULL::uuid[], p_pilot_tag text DEFAULT NULL::text, p_mapping jsonb DEFAULT NULL::jsonb, p_fee_year integer DEFAULT NULL::integer, p_reason text DEFAULT NULL::text, p_reader_version text DEFAULT NULL::text, p_providers uuid[] DEFAULT NULL::uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_ids uuid[]; v_provs uuid[]; v_max int;
        v_days numeric; v_build text; v_inputs jsonb := '{}'::jsonb; v_fresh uuid[]; v_reuse uuid[]; v_list uuid[]; v_pass int; v_reuse_jobs jsonb := '[]'::jsonb; v_n int;  /* PR-A A12 */ v_jobs jsonb := '[]'::jsonb; v_job uuid; v_chunk uuid[]; i int; v_settings jsonb; v_maps jsonb; v_ver text; v_year int;
        v_queued uuid[]; v_queued_jobs jsonb := '[]'::jsonb;
        v_skip uuid[]; v_skip_field jsonb := '{}'::jsonb; v_skip_prov jsonb := '{}'::jsonb; v_asked int;  -- PR M: course pages already filled  -- s1881 (PR D): items already waiting in a job in flight, and those jobs
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if p_route not in ('pdf_tables', 'fields_v1', 'calendar_v1', 'crawl_page', 'reparse', 'page_meta_v1', 'description_v1', 'description_summary_v1', 'page_text_v1', 'scholarship_award_v1', 'unifinder_v1') then raise exception 'INVALID_INPUT: unknown route %', p_route using errcode = '22023'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  v_provs := coalesce(p_providers, '{}'::uuid[]) || case when p_provider is not null then array[p_provider] else '{}'::uuid[] end;
  if p_evidence is not null then
    -- CF-247 s2125 (release 113 §1): NULL and repeated ids are dropped, first order kept; one NULL in a dispatch body refused the whole job
    v_ids := array(select u.x from unnest(p_evidence) with ordinality u(x, o) where u.x is not null group by u.x order by min(u.o));
  elsif coalesce(btrim(p_pilot_tag), '') <> '' then
    select array_agg(e.id order by e.id) into v_ids
      from pipeline.evidence_artifacts e left join catalogue.courses c on c.id = e.entity_id
     where e.metadata->>'pilot' = any (string_to_array(replace(p_pilot_tag, ' ', ''), ','))
       and (cardinality(v_provs) = 0 or pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) /* s1616 */ = any (v_provs))
       and e.storage_path is not null
       and case when p_route = 'calendar_v1' then e.metadata->>'source_kind' = 'academic_calendar'
                when p_route in ('fields_v1', 'description_v1', 'description_summary_v1') then e.entity_id is not null and e.storage_path not like '%/schedules/%'
                else true end;
  else
    raise exception 'INVALID_INPUT: give evidence ids or a pilot tag' using errcode = '22023';
  end if;
  if coalesce(cardinality(v_ids), 0) = 0 then return jsonb_build_object('jobs', '[]'::jsonb, 'items', 0, 'note', 'no stored evidence matched'); end if;
  -- PR M (Platform Admin approval by name 10 Dec 2026 19:24): a course page whose route fields are all filled is not read again (unless its copy is new or a
  -- re-check is due); a prove caller (a label in read.skip_filled_exempt_tags, or ondemand.skip_filled = off in the transaction) is never filtered
  if coalesce(security.toolset_setting('pipeline', 'read.skip_filled') #>> '{}', 'off') = 'on'
     and coalesce(current_setting('ondemand.skip_filled', true), '') <> 'off'
     and not coalesce(coalesce(security.toolset_setting('pipeline', 'read.skip_filled_exempt_tags'), '[]'::jsonb) ? coalesce(btrim(p_pilot_tag), ''), false) then
    v_asked := cardinality(v_ids);
    with d as (select x.id, security.read_needed_v1(x.id, p_route) r from unnest(v_ids) x(id))
    select array_agg(d.id) filter (where d.r->>'decision' = 'already_filled_skip'),
           coalesce((select jsonb_object_agg(k, n) from (select k, count(*) n from d d2 cross join lateral jsonb_object_keys(coalesce(d2.r->'filled', '{}'::jsonb)) k
                     where d2.r->>'decision' = 'already_filled_skip' group by k) z), '{}'::jsonb),
           coalesce((select jsonb_object_agg(pv, n) from (select d3.r->>'provider_id' pv, count(*) n from d d3 where d3.r->>'decision' = 'already_filled_skip' group by 1) z2), '{}'::jsonb)
      into v_skip, v_skip_field, v_skip_prov from d;
    if coalesce(cardinality(v_skip), 0) > 0 then
      select array_agg(x.id order by x.o) into v_ids from unnest(v_ids) with ordinality x(id, o) where x.id <> all (v_skip);
      insert into pipeline.read_skip_runs (route, provider_ids, label, requested_by, asked, kept, skipped, skipped_by_field, skipped_by_provider)
      values (p_route, v_provs, nullif(btrim(p_pilot_tag), ''), coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user),
              v_asked, coalesce(cardinality(v_ids), 0), cardinality(v_skip), v_skip_field, v_skip_prov);
      if coalesce(cardinality(v_ids), 0) = 0 then
        return jsonb_build_object('jobs', '[]'::jsonb, 'items', 0, 'route', p_route, 'note', 'every course page asked is already filled',
                                  'already_filled_skip', cardinality(v_skip), 'already_filled_by_field', v_skip_field);
      end if;
    end if;
  end if;
  -- a mapping snapshot: given, or each university's latest mapping (qualified or active first, else its draft)
  -- s1585: every given mapping is an object with patterns; a null or empty entry is refused, never run
  if p_mapping is not null and p_mapping ? 'by_provider' and (jsonb_typeof(p_mapping->'by_provider') <> 'object'
      or exists (select 1 from jsonb_each(p_mapping->'by_provider') b where jsonb_typeof(b.value) <> 'object' or not (b.value ? 'patterns'))) then
    raise exception 'INVALID_INPUT: each mapping in by_provider must be a mapping object with patterns' using errcode = '22023';
  end if;
  if p_mapping is not null and p_mapping ? 'by_provider' then v_maps := p_mapping->'by_provider';
  elsif p_mapping is null then
    select coalesce(jsonb_object_agg(z.provider_id::text, z.mapping), '{}'::jsonb) into v_maps from (
      select distinct on (m.provider_id) m.provider_id, m.mapping from pipeline.uni_adapter_mapping_versions m
       where m.provider_id in (select pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) /* s1616 */
                                 from pipeline.evidence_artifacts e left join catalogue.courses c on c.id = e.entity_id where e.id = any (v_ids))
         and exists (select 1 from pipeline.mapping_module_state s where s.provider_id = m.provider_id and s.active_version = m.version)  -- s1959: active only
       order by m.provider_id, m.version desc) z;
  end if;
  v_year := coalesce(p_fee_year, extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1);  -- fixed: next year's fees by default
  v_settings := jsonb_build_object('fee_year', v_year) || case when v_maps is not null then jsonb_build_object('mappings', v_maps) else jsonb_build_object('mapping', p_mapping) end;
  if coalesce(p_pilot_tag, '') like 's1-fault%' and coalesce(p_mapping->'test_fault'->>'drop_first_acks', '') ~ '^[1-5]$' then
    v_settings := v_settings || jsonb_build_object('test_fault', jsonb_build_object('drop_first_acks', (p_mapping->'test_fault'->>'drop_first_acks')::int));
  end if;
  -- s1628: page_text_v1 carries its text options (the characters returned a page)
  if p_route = 'page_text_v1' then
    v_settings := v_settings || jsonb_build_object('page_text', jsonb_build_object('max_chars', security.pipeline_num_v1('page_text.max_chars', 100000)::int));
  end if;
  -- PR J (Platform Admin approval by name 10 Dec 2026 15:33): fields_v1 carries each university's D74 proof snapshot (within
  -- d74.proof_snapshot_max_bytes) and the page_text_v1 options D74's stored text is made with
  if p_route = 'fields_v1' then
    v_settings := v_settings || jsonb_build_object(
      'proof', (select coalesce(jsonb_object_agg(s.pid::text, s.snap), '{}'::jsonb) from (
                  -- CF-247 s2090 (COORD-S1 release 85): a draft test (p_mapping given) is proved with the rules of the mapping it ran
                  select x.pid, case when p_mapping is null
                                     then security.d74_proof_snapshot_v1(x.pid, v_year, coalesce(v_settings->'mappings'->(x.pid::text), v_settings->'mapping')->'year_context')
                                     else security.d74_proof_snapshot_v2(x.pid, v_year, coalesce(v_settings->'mappings'->(x.pid::text), v_settings->'mapping')->'year_context',
                                                                         coalesce(v_settings->'mappings'->(x.pid::text), v_settings->'mapping')) end snap
                    -- CF-247 s2142 (release 122 §7): OFFSET 0 fences keep the snapshot filter above the DISTINCT, so the snapshot is built once a
                    -- university, not twice a page (the planner pushed the STABLE filter below the DISTINCT)
                    from (select distinct pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) pid from pipeline.evidence_artifacts e where e.id = any (v_ids) offset 0) x
                   where x.pid is not null offset 0) s
                 where s.snap is not null and octet_length(s.snap::text) <= security.pipeline_num_v1('d74.proof_snapshot_max_bytes', 200000)),
      'proof_page_text', jsonb_build_object('max_chars', security.pipeline_num_v1('page_text.max_chars', 100000)::int));
    v_settings := v_settings || security.typed_job_settings_v1(v_ids, v_settings);  -- CF-247 s1966 part 2: switched-on universities only
  end if;
  -- s1592 (D21): description_v1 carries each item's context: a course's title and code, or a provider's name forms
  if p_route = 'description_v1' then
    v_settings := v_settings || jsonb_build_object('ctx_by_evidence', (
      select coalesce(jsonb_object_agg(e.id::text, case when c.id is not null
               then jsonb_build_object('title', c.canonical_title, 'codes', to_jsonb(array_remove(array[c.course_code], null)))
               else jsonb_build_object('provider_names', to_jsonb(array_remove(array[btrim(split_part(p.canonical_name, ';', 1)), p.display_name, p.short_name], null))) end), '{}'::jsonb)
        from pipeline.evidence_artifacts e left join catalogue.courses c on c.id = e.entity_id
        left join catalogue.providers p on p.id = coalesce(c.provider_id, e.entity_id, case when e.metadata->>'provider_id' ~ '^[0-9a-f-]{36}$' then (e.metadata->>'provider_id')::uuid end)
       where e.id = any (v_ids)));
  end if;
  -- s1605 (P0): description_summary_v1 carries each item's course and its latest description_v1 passage (read or read_meta)
  if p_route = 'description_summary_v1' then
    v_settings := v_settings || jsonb_build_object(
      -- s1609: the bound stored page is cut into spans as the legacy writer did (the existing settings)
      'summary_page', jsonb_build_object('page_chars', security.pipeline_num_v1('enrich.page_chars', 24000),
                                         'min_quote_chars', security.pipeline_num_v1('enrich.course_description_min_quote_chars', 20)),
      'summary_by_evidence', (
      select coalesce(jsonb_object_agg(e.id::text, case when c.id is null then jsonb_build_object('refused', coalesce(b.why, 'COURSE_NOT_FOUND'))
               else jsonb_build_object('course_id', c.id, 'provider_id', c.provider_id, 'title', c.canonical_title, 'code', c.course_code,
               'provider', coalesce(p.display_name, btrim(split_part(p.canonical_name, ';', 1))), 'source_url', e.source_url, 'bound_via', b.via,
               'passage', (select r.output->>'passage' from pipeline.reader_job_results r
                            where r.evidence_id = e.id and r.route = 'description_v1' and r.status = 'ok' and r.output->>'status' in ('read', 'read_meta')
                              and coalesce(r.output->>'passage', '') <> '' order by r.recorded_at desc limit 1)) end), '{}'::jsonb)
        from pipeline.evidence_artifacts e
        -- s1610: the evidence's own course, or else the one course bound to it in coverage_course_pages; otherwise a refusal with its reason
        cross join lateral (
          select case when e.entity_id is not null then e.entity_id when x.n = 1 then x.one end course_id,
                 case when e.entity_id is not null then 'evidence' when x.n = 1 then 'coverage_course_pages' end via,
                 case when e.entity_id is null and x.n = 0 then 'COURSE_NOT_BOUND' when e.entity_id is null and x.n > 1 then 'BOUND_TO_SEVERAL_COURSES' end why
            from (select count(distinct cp.course_id) n, min(cp.course_id::text)::uuid one
                    from pipeline.coverage_course_pages cp where cp.evidence_id = e.id and cp.status = 'bound') x) b
        left join catalogue.courses c on c.id = b.course_id left join catalogue.providers p on p.id = c.provider_id
       where e.id = any (v_ids)));
  end if;
  -- CF-247 PR B: the award lane (model from the governed route, prompt the active governed scholarship prompt); each chunk carries only its own pages' text
  if p_route = 'unifinder_v1' then  -- CF-247 PR I: the UniFinder lane (governed route model, governed prompt and its SHA-256, caps)
    if security.unifinder_lane_v1() ? 'refused' then
      raise exception 'INVALID_INPUT: %', security.unifinder_lane_v1()->>'refused' using errcode = '22023';
    end if;
    v_settings := v_settings || jsonb_build_object('unifinder', security.unifinder_lane_v1());
  end if;
  if p_route = 'scholarship_award_v1' then
    if security.scholarship_award_lane_v1() ? 'refused' then
      raise exception 'INVALID_INPUT: %', security.scholarship_award_lane_v1()->>'refused' using errcode = '22023';
    end if;
    v_settings := v_settings || jsonb_build_object('award', security.scholarship_award_lane_v1());
  end if;
  v_ver := coalesce(nullif(btrim(p_reader_version), ''), replace(p_route, '_', '-'))  /* s1586: the build comes from the container, in each result's identity */;
  v_max := case when p_route = 'scholarship_award_v1' then security.pipeline_num_v1('scholarship.award_items_per_job', 100)::int
                else security.pipeline_num_v1('cloudflare_reader.job_items_max', 2000)::int end;  -- CF-247 PR B
  -- PR-A A12: each item's own inputs, and an earlier successful identical read (same stored bytes, item inputs and current reader build,
  -- younger than reader.reread_after_days) to reuse instead of reading again
  v_days := security.pipeline_num_v1('reader.reread_after_days', 7);
  -- CF-247 s2082 (COORD-S1 release 69 §6): only results of the confirmed intended build are reused; with none confirmed, every item is read again
  v_build := security.reader_build_intended_v1()->>'build';
  with it as (
    select e.id, e.content_hash,
           encode(sha256(convert_to(((v_settings - 'mappings' - 'ctx_by_evidence' - 'summary_by_evidence' - 'proof' - 'proof_page_text')
             || jsonb_build_object('a12_route', p_route, 'a12_reader_version', v_ver,
                  'a12_mapping', coalesce(v_settings->'mappings'->(pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)::text), v_settings->'mapping'),
                  'a12_ctx', v_settings->'ctx_by_evidence'->(e.id::text), 'a12_summary', v_settings->'summary_by_evidence'->(e.id::text)))::text, 'UTF8')), 'hex') input_sha
      from pipeline.evidence_artifacts e where e.id = any (v_ids)
  )
  select coalesce(jsonb_object_agg(it.id::text, jsonb_build_object('sha', it.content_hash, 'input', it.input_sha) || coalesce(prior.p, '{}'::jsonb)), '{}'::jsonb)
    into v_inputs
    from it left join lateral (
      select jsonb_build_object('prior_job', pi.job_id, 'prior_version', r.reader_version, 'prior_fenced', i.fenced) p
        from pipeline.reader_item_inputs pi
        join pipeline.reader_job_items i on i.job_id = pi.job_id and i.evidence_id = pi.evidence_id and i.status = 'ok' and i.receipt = 'result'
        join pipeline.reader_job_results r on r.evidence_id = i.evidence_id and r.route = i.route and r.reader_version = i.result_reader_version and r.status = 'ok'
       where v_days > 0 and v_build is not null and it.content_hash ~ '^[0-9a-f]{64}$'
         and pi.evidence_id = it.id and pi.route = p_route and pi.input_sha256 = it.input_sha and pi.evidence_sha256 = it.content_hash
         and r.evidence_sha256 = it.content_hash and r.reader_build = v_build
         and r.recorded_at >= now() - v_days * interval '1 day'
         -- ECB: an earlier reading is given back only when its proof was made on the rules in force now; else the stored page is proved again
         and (p_route <> 'fields_v1' or (select pr.f is null or r.output->'d74_proof'->'field_shas' is not distinct from pr.f
               from (select v_settings->'proof'->(pipeline.evidence_provider_v1(e2.entity_id, e2.metadata, e2.id)::text)->'field_shas' f
                       from pipeline.evidence_artifacts e2 where e2.id = it.id) pr))
       order by r.recorded_at desc limit 1) prior on true;
  select array_agg(x.id order by x.o) filter (where not coalesce(v_inputs->(x.id::text) ? 'prior_job', false)),
         array_agg(x.id order by x.o) filter (where coalesce(v_inputs->(x.id::text) ? 'prior_job', false))
    into v_fresh, v_reuse from unnest(v_ids) with ordinality x(id, o);
  -- s1881 (PR D): a job is in flight while its reader_jobs row is open or running, or, before the reader opens it, while its dispatch is queued or
  -- dispatched; its items are its manifest's. Submits on one route wait for each other, so two at once cannot both queue an item.
  perform pg_advisory_xact_lock(hashtextextended('ondemand_submit:' || p_route, 0));
  with open_jobs as materialized (
    select m.job_id, m.items from pipeline.reader_job_manifests m
     where m.route = p_route and m.reader_version = v_ver
       and (exists (select 1 from pipeline.reader_jobs j where j.id = m.job_id and j.state in ('open', 'running'))
            or (not exists (select 1 from pipeline.reader_jobs j where j.id = m.job_id)
                and exists (select 1 from pipeline.reader_dispatch_queue q where q.job_id = m.job_id and q.state in ('queued', 'dispatched'))))),
  held as (
    select (x->>'evidence_id')::uuid ev, o.job_id from open_jobs o cross join lateral jsonb_array_elements(o.items) x
     where x->>'evidence_id' = any (select f::text from unnest(coalesce(v_fresh, '{}'::uuid[])) f)
       -- CF-247 s2166 (COORD-S1 release 146): queued only when the open job reads the page with the same item inputs (bytes and settings,
       -- including the university's mapping); a page another field's job reads at another mapping version is read again here
       and not exists (select 1 from pipeline.reader_item_inputs pi
                        where pi.job_id = o.job_id and pi.evidence_id::text = x->>'evidence_id' and pi.route = p_route
                          and pi.input_sha256 is distinct from v_inputs->(x->>'evidence_id')->>'input'))
  select array_agg(distinct h.ev), coalesce(jsonb_agg(distinct h.job_id), '[]'::jsonb) into v_queued, v_queued_jobs from held h;
  if coalesce(cardinality(v_queued), 0) > 0 then
    select array_agg(x.id order by x.o) into v_fresh from unnest(v_fresh) with ordinality x(id, o) where x.id <> all (v_queued);
  end if;
  -- pass 1 reads the fresh items as before; pass 2 places the reused items in a job that is complete at once
  for v_pass in 1 .. 2 loop
  v_list := case v_pass when 1 then v_fresh else v_reuse end;
  i := 1;
  while i <= coalesce(cardinality(v_list), 0) loop
    v_chunk := v_list[i : i + v_max - 1];
    v_job := gen_random_uuid();
    insert into pipeline.reader_submissions (job_id, provider_ids, route, pilot_tag, items, reader_version, requested_by, reason)
    values (v_job, v_provs, p_route, nullif(btrim(p_pilot_tag), ''), cardinality(v_chunk), v_ver, coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user), p_reason);
    -- s1636 (T6): the dispatch is kept and sent by security.reader_dispatch_tick_v1 when a reader slot is free (at once below, or by the job reader-dispatch)
    if v_pass = 1 then  -- PR-A A12: only fresh items are sent to the reader
    insert into pipeline.reader_dispatch_queue (job_id, body)
    values (v_job, jsonb_build_object('action', 'dispatch', 'job_id', v_job, 'route', p_route, 'evidence_ids', to_jsonb(v_chunk),
      'settings', case when p_route = 'scholarship_award_v1' then v_settings || security.scholarship_award_settings_v1(v_chunk) when p_route = 'unifinder_v1' then v_settings || security.unifinder_settings_v1(v_chunk) else v_settings end, 'reader_version', v_ver, 'requested_by', 'ondemand-submit', 'reason', p_reason))
    on conflict (job_id) do nothing;
    end if;
    -- s1593 (C1): the job's input manifest
    insert into pipeline.reader_job_manifests (job_id, route, domains, pilot_tag, reader_version, fee_year, mappings, year_context, calendar_refs, items, items_count, settings_json_sha256, requested_fields)
    select v_job, p_route, pipeline.reader_route_domains_v1(p_route, p_pilot_tag), nullif(btrim(p_pilot_tag), ''), v_ver, v_year,
           coalesce((select jsonb_agg(jsonb_build_object('provider_id', pv.pid, 'mapping_version', mv.version, 'mapping_state', mv.state,
                                                         'mapping_sha256', case when pv.mp is not null then encode(sha256(convert_to(pv.mp::text, 'UTF8')), 'hex') end) order by pv.pid)
                       from (select x.pid, coalesce(v_settings->'mappings'->(x.pid::text), v_settings->'mapping') mp from unnest(z.provs) x(pid)) pv
                       left join lateral (select v.version, v.state from pipeline.uni_adapter_mapping_versions v
                                           where v.provider_id = pv.pid and v.mapping = pv.mp order by v.version desc limit 1) mv on true), '[]'::jsonb),
           coalesce((select jsonb_object_agg(x.pid::text, coalesce(v_settings->'mappings'->(x.pid::text), v_settings->'mapping')->'year_context')
                       from unnest(z.provs) x(pid) where coalesce(v_settings->'mappings'->(x.pid::text), v_settings->'mapping') ? 'year_context'), '{}'::jsonb),
           coalesce((select array_agg(ce.id order by ce.id) from pipeline.evidence_artifacts ce
                      where ce.metadata->>'source_kind' = 'academic_calendar' and ce.storage_path is not null
                        and ce.metadata->>'provider_id' = any (select x::text from unnest(z.provs) x)), '{}'::uuid[]),
           z.items, cardinality(v_chunk), encode(sha256(convert_to(v_settings::text, 'UTF8')), 'hex'),
           security.typed_requested_fields_v1(v_job, v_chunk, v_settings, v_year)  -- CF-247 s1966 part 2
      from (select jsonb_agg(jsonb_build_object('evidence_id', e.id, 'sha256', e.content_hash) order by e.id) items,
                   array_remove(array_agg(distinct pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) /* s1616 */), null) provs
              from pipeline.evidence_artifacts e left join catalogue.courses c on c.id = e.entity_id where e.id = any (v_chunk)) z
    on conflict (job_id) do nothing;
    -- PR-A A12: the item inputs, recorded for the next build
    insert into pipeline.reader_item_inputs (job_id, evidence_id, route, evidence_sha256, input_sha256, reused_from_job)
    select v_job, d.x, p_route, v_inputs->(d.x::text)->>'sha', v_inputs->(d.x::text)->>'input', nullif(v_inputs->(d.x::text)->>'prior_job', '')::uuid
      from (select distinct x from unnest(v_chunk) x) d where v_inputs ? (d.x::text)
    on conflict (job_id, evidence_id) do nothing;
    if v_pass = 2 then
      -- PR-A A12: a complete job of reused reads: one item row per item, linked to its earlier result (C23 counts it as a complete receipt)
      select count(distinct x) into v_n from unnest(v_chunk) x;
      insert into pipeline.reader_jobs (id, route, reader_version, settings_sha256, slot, claim, items_total, items_done, items_failed, items_reused,
                                        state, requested_by, reason, estimated_usd, wall_ms, reader_build, heartbeat_at, finished_at)
      values (v_job, p_route, v_ver, encode(sha256(convert_to(v_settings::text, 'UTF8')), 'hex'), '-', null, v_n, v_n, 0, v_n,
              'done', 'ondemand-submit', p_reason, 0, 0, v_build, now(), now());
      insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, receipt, fenced)
      select v_job, d.x, p_route, v_inputs->(d.x::text)->>'prior_version', 'reused', 'ok', 'result', (v_inputs->(d.x::text)->>'prior_fenced')::boolean
        from (select distinct x from unnest(v_chunk) x) d
      on conflict (job_id, evidence_id) do nothing;
      update pipeline.reader_dispatch_queue set state = 'opened' where job_id = v_job;  -- (none is queued for a reuse job; kept for safety)
      v_reuse_jobs := v_reuse_jobs || to_jsonb(v_job);
    end if;
    v_jobs := v_jobs || to_jsonb(v_job);
    i := i + v_max;
  end loop;
  end loop;
  perform security.reader_dispatch_tick_v1(security.pipeline_num_v1('batch.reader_dispatch', 16)::int);  -- s1636: free slots take the work at once
  return jsonb_build_object('jobs', v_jobs, 'items', cardinality(v_ids), 'route', p_route, 'reader_version', v_ver, 'fee_year', v_year,
                            'mappings', coalesce((select jsonb_agg(k) from jsonb_object_keys(coalesce(v_maps, '{}'::jsonb)) k), '[]'::jsonb),
                            'status', 'select public.svc_ondemand_jobs_v1(<job id>)',
                            'read', coalesce(cardinality(v_fresh), 0), 'reused', coalesce(cardinality(v_reuse), 0), 'reuse_jobs', v_reuse_jobs,  -- PR-A A12
                            'already_queued', coalesce(cardinality(v_queued), 0), 'already_queued_jobs', v_queued_jobs,
                            'already_filled_skip', coalesce(cardinality(v_skip), 0), 'already_filled_by_field', v_skip_field);  -- PR M  -- s1881 (PR D)
end $function$;
