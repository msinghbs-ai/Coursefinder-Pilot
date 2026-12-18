-- CF-247 s2015: Engine-FieldScopedFingerprint (Platform Admin approval by name 17 Dec 2026 23:13; Platform Admin P0 18 Dec 10:38 "AU53 shared
-- configuration architecture"; SS-Programme-Control decision 18 Dec 10:49 "Option 2 approved: selective recovery"; PC-ACCEPT-1016, PC-REPLAY-1036;
-- reference: admin PR 3557 passes.mjs and pointer-replay.test.mjs).
--
-- One effective configuration per course field, used by the read contract, the read submission and the in-flight check:
-- 1. security.field_effective_config_v1(provider, field, year): the field's module ACTIVE mapping (never a newer qualified draft), else the mapping
--    a read is sent with by default (the highest active version, public.svc_ondemand_submit_v1 s1959); its CONTENT (sha-256 of the mapping text,
--    the reader manifest's mapping_sha256), not its version number; and for a D74 field its own D74 rules fingerprint (global, country and
--    university rules resolved as D74 reads them: security.d74_current_shas_v1). digest = sha-256("field-v2|content|field rules").
--    Equal content under a new version number changes nothing.
-- 2. Partitioned reads: the gap controller sends one read per university and distinct active mapping content, with that content's mapping
--    (security.field_partition_mapping_v1), so a fees field is read with the active fees mapping and an intakes field with the active intakes mapping.
--    One read of a page serves every field contract of the same content; each field keeps its own read contract (receipt).
-- 3. Lazy, selective recovery (no blanket replay; the 2,010 earlier receipts are not requeued): when a field contract has no receipt, the latest
--    completed receipt of the same page bytes, year and build is compared (security.gap_read_seed_v1). Its job's manifest mapping content must equal
--    the field's active content and, for a D74 field, its reading's proof fingerprint for that field must equal the current one: then the receipt is
--    seeded (SEEDED_EQUIVALENT, no read). A different content or fingerprint is a changed key and is read again. When the earlier job cannot be
--    compared, the key is isolated (AWAIT_COMPARABLE_EVIDENCE) and not read.
-- 4. In-flight protection (security.gap_read_settle_v1): a field-v2 receipt is superseded only when its own field's digest moved.
-- 5. security.gap_read_mapping_sha_v1 returns the content of the mapping a read is actually sent with by default (the highest ACTIVE version),
--    never a newer draft.
-- D74's exact active-version and proof checks, admission, Layer 4 and the consumer API are unchanged. No job, schedule, spend or catalogue value.
-- Replaces: security.gap_controller_tick_v2 (3e73c9c02c2d93761ef8ee0e3f670dbb, guarded edit); security.gap_read_settle_v1 (11a8678de275cff39af0657e6422a88f,
--   guarded edit); security.gap_read_mapping_sha_v1 (1122fd018516036d2173ab9039652ec1)
-- Retires: nothing

create or replace function security.field_effective_config_v1(p_provider uuid, p_field text, p_year integer, p_shas jsonb default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $f$
-- CF-247 s2015: the configuration one course field is read and proved with (see the migration header)
declare v_mod text; v_ver integer; v_map jsonb; v_content text; v_key text; v_fs text;
begin
  if p_provider is null or p_field is null then return null; end if;
  select coalesce(l.module, case when p_field = 'duration' then 'fees' end) into v_mod from security.maintenance_field_lineage_v1(p_field) l;
  select s.active_version, v.mapping into v_ver, v_map
    from pipeline.mapping_module_state s
    join pipeline.uni_adapter_mapping_versions v on (v.provider_id, v.version) = (s.provider_id, s.active_version)
   where s.provider_id = p_provider and s.module = v_mod;
  if v_ver is null then  -- no module pointer for this field: the mapping a read is sent with by default
    v_mod := null;
    select m.version, m.mapping into v_ver, v_map from pipeline.uni_adapter_mapping_versions m
     where m.provider_id = p_provider
       and exists (select 1 from pipeline.mapping_module_state s where s.provider_id = m.provider_id and s.active_version = m.version)
     order by m.version desc limit 1;
  end if;
  if v_ver is null then return null; end if;
  v_content := encode(sha256(convert_to(v_map::text, 'UTF8')), 'hex');
  v_key := case p_field when 'provider_tuition' then 'fees' when 'english' then 'english' when 'intakes' then 'intakes'
                        when 'deadline' then 'deadline' when 'duration' then 'duration' end;
  if v_key is not null and p_year is not null then
    v_fs := coalesce(p_shas, security.d74_current_shas_v1(p_provider, p_year)) -> v_key ->> 0;
  end if;
  return jsonb_build_object('schema', 'field-v2', 'field', p_field, 'module', v_mod, 'version', v_ver, 'content_sha', v_content,
                            'd74_field', v_key, 'field_sha', v_fs,
                            'digest', encode(sha256(convert_to('field-v2|' || v_content || '|' || coalesce(v_fs, ''), 'UTF8')), 'hex'));
end $f$;
revoke all on function security.field_effective_config_v1(uuid, text, integer, jsonb) from public, anon, authenticated;
comment on function security.field_effective_config_v1(uuid, text, integer, jsonb) is
  'CF-247 s2015: one course field''s effective configuration: its module''s active mapping content (not version), its D74 field rules fingerprint, and their digest.';

create or replace function security.field_partition_mapping_v1(p_provider uuid, p_content text)
returns jsonb language sql stable security definer set search_path = '' as $f$
  -- CF-247 s2015: the active mapping with this content, as a by_provider submission mapping (null: the submission's own default)
  select jsonb_build_object('by_provider', jsonb_build_object(p_provider::text, v.mapping))
    from pipeline.mapping_module_state s
    join pipeline.uni_adapter_mapping_versions v on (v.provider_id, v.version) = (s.provider_id, s.active_version)
   where s.provider_id = p_provider and nullif(p_content, '') is not null
     and encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') = p_content
   order by v.version desc limit 1
$f$;
revoke all on function security.field_partition_mapping_v1(uuid, text) from public, anon, authenticated;
comment on function security.field_partition_mapping_v1(uuid, text) is
  'CF-247 s2015: the university''s active mapping with the given content, as the by_provider mapping of a partitioned read submission.';

create or replace function security.gap_read_seed_v1(p_key text, p_provider uuid, p_evidence uuid, p_sha text, p_year integer, p_build text, p_cfg jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $f$
-- CF-247 s2015: seed a field's read contract from a verified equivalent completed receipt of the same page bytes, year and build (see the header).
-- outcome: baseline_only (seeded, no read), changed (read again), await_comparable_evidence (isolated, not read), no_receipt (first read), exists.
declare l record; v_man text; v_mver integer; v_fs text; v_out text;
begin
  if p_key is null or jsonb_typeof(p_cfg) is distinct from 'object' or nullif(p_cfg->>'content_sha', '') is null then
    return jsonb_build_object('outcome', 'no_context');
  end if;
  if exists (select 1 from pipeline.gap_read_receipts g where g.contract_key = p_key) then return jsonb_build_object('outcome', 'exists'); end if;
  select g.* into l from pipeline.gap_read_receipts g
   where g.provider_id = p_provider and g.evidence_id = p_evidence and g.evidence_sha256 is not distinct from p_sha and g.route = 'fields_v1'
     and g.reporting_year = p_year and g.reader_build is not distinct from p_build and g.state in ('done', 'reused', 'skipped_filled')
     and g.contract_key <> p_key
   order by case when g.state = 'skipped_filled' then 1 else 0 end, g.updated_at desc limit 1;
  if l.contract_key is null then return jsonb_build_object('outcome', 'no_receipt'); end if;
  if l.state = 'skipped_filled' then
    v_out := 'baseline_only';  -- a page-level skip (already filled) does not depend on the mapping; the controller reopens it when that changes
  else
    select mm->>'mapping_sha256', (mm->>'mapping_version')::int into v_man, v_mver
      from pipeline.reader_job_manifests m
      cross join lateral jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) mm
     where m.job_id = l.job_id and mm->>'provider_id' = p_provider::text limit 1;
    if v_man is null then
      v_out := 'await_comparable_evidence';
    elsif v_man <> p_cfg->>'content_sha' then
      v_out := 'changed';
    elsif p_cfg->>'d74_field' is not null then
      select r.output->'d74_proof'->'field_shas'->>(p_cfg->>'d74_field') into v_fs
        from pipeline.reader_job_results r
       where r.evidence_id = p_evidence and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from p_sha
         and (r.job_id = l.job_id or r.reader_build is not distinct from p_build)
       order by (r.job_id = l.job_id) desc, r.recorded_at desc limit 1;
      v_out := case when v_fs is null then 'await_comparable_evidence' when v_fs = p_cfg->>'field_sha' then 'baseline_only' else 'changed' end;
    else
      v_out := 'baseline_only';
    end if;
  end if;
  if v_out = 'baseline_only' then
    insert into pipeline.gap_read_receipts (contract_key, provider_id, evidence_id, evidence_sha256, route, reporting_year, mapping_sha256, reader_build,
                                            state, token, job_id, attempts, next_eligible_at, reason, detail, settled_at)
    values (p_key, p_provider, p_evidence, p_sha, 'fields_v1', p_year, p_cfg->>'digest', p_build, l.state, 1, l.job_id, 0, null, 'SEEDED_EQUIVALENT',
            jsonb_build_object('effective', p_cfg, 'seeded_from', l.contract_key, 'seeded_at', now(),
                               'manifest', jsonb_build_object('version', v_mver, 'content_sha', v_man), 'proof', jsonb_build_object('field_sha', v_fs)),
            coalesce(l.settled_at, now()))
    on conflict (contract_key) do nothing;
  end if;
  return jsonb_build_object('outcome', v_out, 'from', l.contract_key, 'manifest_version', v_mver, 'manifest_content', v_man, 'proof_field_sha', v_fs);
end $f$;
revoke all on function security.gap_read_seed_v1(text, uuid, uuid, text, integer, text, jsonb) from public, anon, authenticated;
comment on function security.gap_read_seed_v1(text, uuid, uuid, text, integer, text, jsonb) is
  'CF-247 s2015: selective recovery: a field read contract seeded from a verified equivalent completed receipt (same bytes, content and field fingerprint).';

create or replace function security.gap_read_mapping_sha_v1(p_provider uuid)
returns text language sql stable security definer set search_path = '' as $f$
  -- CF-247 s2015: the content of the mapping a read is sent with by default (the highest ACTIVE version), never a newer draft
  select encode(sha256(convert_to(m.mapping::text, 'UTF8')), 'hex')
    from pipeline.uni_adapter_mapping_versions m
   where m.provider_id = p_provider
     and exists (select 1 from pipeline.mapping_module_state s where s.provider_id = m.provider_id and s.active_version = m.version)
   order by m.version desc
   limit 1
$f$;

-- Guarded edits of the gap controller and the in-flight check
do $g$
declare d text; n text; r text[]; x text[];
begin
  d := pg_get_functiondef('security.gap_controller_tick_v2(integer,numeric,integer)'::regprocedure);
  if md5(d) <> '3e73c9c02c2d93761ef8ee0e3f670dbb' then raise exception 's2015: security.gap_controller_tick_v2 is not the expected body'; end if;
  r := array[
    ['v_sel_ms integer;',
     'v_sel_ms integer;' || chr(10) || '  v_part text; v_rk text; v_seed jsonb; v_seeds jsonb := ''{}''::jsonb; v_cfg jsonb; v_st0 text;  -- s2015'],
    ['jsonb_build_object(p.provider_id::text, coalesce(security.gap_read_mapping_sha_v1(p.provider_id), ''''))',
     'jsonb_build_object(p.provider_id::text, security.d74_current_shas_v1(p.provider_id, v_year))'],
    ['select ea.content_hash into v_sha from pipeline.evidence_artifacts ea where ea.id = v_ev;',
     'v_part := p.provider_id::text || ''/'' || p.attribute;  -- s2015: the field''s effective configuration (security.field_effective_config_v1)' || chr(10) ||
     '        if not v_mapsha ? v_part then' || chr(10) ||
     '          v_mapsha := v_mapsha || jsonb_build_object(v_part, coalesce(security.field_effective_config_v1(p.provider_id, p.attribute, v_year, v_mapsha->(p.provider_id::text)), ''null''::jsonb));' || chr(10) ||
     '        end if;' || chr(10) ||
     '        v_cfg := v_mapsha->v_part;' || chr(10) ||
     '        select ea.content_hash into v_sha from pipeline.evidence_artifacts ea where ea.id = v_ev;'],
    ['nullif(v_mapsha->>(p.provider_id::text), ''''), v_build);',
     'nullif(v_cfg->>''digest'', ''''), v_build);'],
    ['v_slot := p.provider_id::text || ''/'' || v_ev::text;',
     'if v_rc.state is null and jsonb_typeof(v_cfg) = ''object'' then  -- s2015: selective recovery from a verified equivalent receipt; no blanket replay' || chr(10) ||
     '          v_seed := security.gap_read_seed_v1(v_key, p.provider_id, v_ev, v_sha, v_year, v_build, v_cfg);' || chr(10) ||
     '          v_seeds := jsonb_set(v_seeds, array[v_seed->>''outcome''], to_jsonb(coalesce((v_seeds->>(v_seed->>''outcome''))::int, 0) + 1));' || chr(10) ||
     '          if v_seed->>''outcome'' = ''baseline_only'' then' || chr(10) ||
     '            select rr.state, rr.job_id, rr.next_eligible_at, rr.reason into v_rc from pipeline.gap_read_receipts rr where rr.contract_key = v_key;' || chr(10) ||
     '          elsif v_seed->>''outcome'' = ''await_comparable_evidence'' then' || chr(10) ||
     '            v_rc.state := ''parked''; v_rc.reason := ''AWAIT_COMPARABLE_EVIDENCE'';  -- isolated for reconciliation, not read' || chr(10) ||
     '          end if;' || chr(10) ||
     '        end if;' || chr(10) ||
     '        v_slot := p.provider_id::text || ''/'' || v_ev::text || ''/'' || coalesce(v_cfg->>''content_sha'', '''');'],
    ['elsif v_keys ? v_slot then',
     'elsif v_keys ? v_slot then' || chr(10) ||
     '          if v_key is distinct from v_keys->v_slot->>''key'' then  -- s2015: another field contract served by the same read' || chr(10) ||
     '            v_keys := jsonb_set(v_keys, array[v_slot, ''more''], coalesce(v_keys->v_slot->''more'', ''{}''::jsonb) || jsonb_build_object(v_key, v_cfg));' || chr(10) ||
     '          end if;'],
    ['v_reads := jsonb_set(v_reads, array[p.provider_id::text], coalesce(v_reads->(p.provider_id::text), ''[]''::jsonb) || jsonb_build_array(v_ev));',
     'v_rk := p.provider_id::text || ''|'' || coalesce(v_cfg->>''content_sha'', '''');  -- s2015: one read per university and active mapping content' || chr(10) ||
     '          v_reads := jsonb_set(v_reads, array[v_rk], coalesce(v_reads->v_rk, ''[]''::jsonb) || jsonb_build_array(v_ev));'],
    ['jsonb_build_object(v_slot, jsonb_build_object(''key'', v_key, ''sha'', v_sha))',
     'jsonb_build_object(v_slot, jsonb_build_object(''key'', v_key, ''sha'', v_sha, ''cfg'', v_cfg))'],
    ['for s in select key provider_id, value ids from jsonb_each(v_reads) loop',
     'for s in select split_part(key, ''|'', 1) provider_id, split_part(key, ''|'', 2) part, value ids from jsonb_each(v_reads) loop'],
    ['public.svc_ondemand_submit_v1(s.provider_id::uuid, ''fields_v1'', v_ids, null, null, v_year,',
     'public.svc_ondemand_submit_v1(s.provider_id::uuid, ''fields_v1'', v_ids, null, security.field_partition_mapping_v1(s.provider_id::uuid, s.part), v_year,'],
    ['jsonb_build_object(''provider_id'', s.provider_id, ''items'', cardinality(v_ids), ''jobs'', v_res->''jobs'',',
     'jsonb_build_object(''provider_id'', s.provider_id, ''content_sha'', nullif(s.part, ''''), ''items'', cardinality(v_ids), ''jobs'', v_res->''jobs'','],
    ['v_slot := s.provider_id || ''/'' || e::text;',
     'v_slot := s.provider_id || ''/'' || e::text || ''/'' || s.part;'],
    ['insert into pipeline.gap_read_receipts as g (contract_key',
     'v_st0 := v_state;' || chr(10) ||
     '      for v_key, v_cfg in select z.k, z.c from (select v_keys->v_slot->>''key'' k, v_keys->v_slot->''cfg'' c, 0 o' || chr(10) ||
     '                                               union all select m.key, m.value, 1 from jsonb_each(coalesce(v_keys->v_slot->''more'', ''{}''::jsonb)) m) z' || chr(10) ||
     '                          order by z.o loop  -- s2015: every field contract this read serves' || chr(10) ||
     '      v_state := v_st0;' || chr(10) ||
     '      insert into pipeline.gap_read_receipts as g (contract_key'],
    ['nullif(v_mapsha->>(s.provider_id), '''')',
     'nullif(v_cfg->>''digest'', '''')'],
    ['jsonb_build_object(''submitted_at'', now()) ||',
     'jsonb_build_object(''submitted_at'', now(), ''effective'', v_cfg) ||'],
    ['and g.attribute = x->>1 and g.reporting_year = v_year;',
     'and g.attribute = x->>1 and g.reporting_year = v_year;' || chr(10) || '      end loop;  -- s2015: field contracts'],
    ['''receipts'', v_receipts, ''settle'', v_settle, ''reads_left''',
     '''receipts'', v_receipts, ''settle'', v_settle, ''seeds'', v_seeds, ''reads_left'''],
    ['''receipts'', v_receipts, ''settle'', v_settle))',
     '''receipts'', v_receipts, ''settle'', v_settle, ''seeds'', v_seeds))']
  ];
  foreach x slice 1 in array r loop
    if (length(d) - length(replace(d, x[1], ''))) <> length(x[1]) then
      raise exception 's2015: gap_controller_tick_v2 anchor not found exactly once: %', left(x[1], 80);
    end if;
    d := replace(d, x[1], x[2]);
  end loop;
  execute d;

  d := pg_get_functiondef('security.gap_read_settle_v1(integer)'::regprocedure);
  if md5(d) <> '11a8678de275cff39af0657e6422a88f' then raise exception 's2015: security.gap_read_settle_v1 is not the expected body'; end if;
  n := 'v_map := nullif(v_maps->>(rc.provider_id::text), '''');';
  if (length(d) - length(replace(d, n, ''))) <> length(n) then raise exception 's2015: gap_read_settle_v1 anchor not found exactly once'; end if;
  d := replace(d, n, n || chr(10) ||
    '      if rc.detail->''effective''->>''schema'' = ''field-v2'' then  -- s2015: the receipt''s own field configuration' || chr(10) ||
    '        if not v_maps ? (rc.provider_id::text || ''/'' || (rc.detail->''effective''->>''field'') || ''/'' || rc.reporting_year) then' || chr(10) ||
    '          v_maps := v_maps || jsonb_build_object(rc.provider_id::text || ''/'' || (rc.detail->''effective''->>''field'') || ''/'' || rc.reporting_year,' || chr(10) ||
    '                      coalesce(security.field_effective_config_v1(rc.provider_id, rc.detail->''effective''->>''field'', rc.reporting_year)->>''digest'', ''''));' || chr(10) ||
    '        end if;' || chr(10) ||
    '        v_map := nullif(v_maps->>(rc.provider_id::text || ''/'' || (rc.detail->''effective''->>''field'') || ''/'' || rc.reporting_year), '''');' || chr(10) ||
    '      end if;');
  execute d;
end $g$;

-- Read-back
do $r$
declare d text := pg_get_functiondef('security.gap_controller_tick_v2(integer,numeric,integer)'::regprocedure);
begin
  if strpos(d, 'security.field_partition_mapping_v1(s.provider_id::uuid, s.part)') = 0 or strpos(d, 'security.gap_read_seed_v1(v_key') = 0
     or strpos(d, 'gap_read_mapping_sha_v1') > 0 then
    raise exception 's2015: gap controller read-back failed';
  end if;
  if strpos(pg_get_functiondef('security.gap_read_settle_v1(integer)'::regprocedure), 'security.field_effective_config_v1(rc.provider_id') = 0 then
    raise exception 's2015: settle read-back failed';
  end if;
end $r$;
