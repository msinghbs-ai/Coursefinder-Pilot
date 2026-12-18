-- CF-247 s2020: fixes within existing approvals (PC-V743-AU53-ACCEPT-1116; PC-V743-FIELD-OWNERS; Engine-/UI-ReaderGateMaintenance, Engine-FieldScopedFingerprint).
-- 1. security.gap_read_seed_v1: a field contract is seeded only from the proof of the same job whose manifest was compared (s2015 also accepted another
--    job's proof at the same build: a false equivalence could be built from two independent jobs). Otherwise AWAIT_COMPARABLE_EVIDENCE.
-- 2. security.central_term_dates_v1: a conflicting deadline or start line in a term block stays a conflict (s2018 let a third occurrence bring a date back).
-- 3. security.reader_gate_field_config_v1 (Field Configuration): each rule shows its role (Acceptance rules: read by the admission proof, the verified
--    apply or the validator; else Extraction rules), the Protected checks no profile can change, and Admission Results from the field's latest batches
--    (deadline and fee batches included). Read only.
-- No job, schedule, spend or catalogue value. Seeds already made stay (they compared the same job's proof when one existed).
-- Replaces: security.gap_read_seed_v1, security.central_term_dates_v1, security.reader_gate_field_config_v1 (s2015, s2018, s2019)
-- Retires: nothing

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
         and r.job_id = l.job_id  -- s2020 (PC-ACCEPT-1116): the proof of the same job whose manifest was compared, never another job's
       order by r.recorded_at desc limit 1;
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

create or replace function security.central_term_dates_v1(p_text text, p_layout jsonb, p_year integer)
returns table(term text, start_date date, deadline date, quote text) language plpgsql immutable set search_path = '' as $f$
-- CF-247 s2014/s2018: a central key dates page read with the configured layout: block_heading ({term}, {year}), line_order, separator, the deadline
-- and start labels, and the configured date formats (p_layout.date_formats)
declare ln text[]; i int; t text; sep text := coalesce(p_layout->>'separator', ''); dl text := lower(btrim(p_layout->>'deadline_label'));
  sl text := lower(btrim(p_layout->>'start_label')); bh text := p_layout->>'block_heading'; lo text := p_layout->>'line_order';
  d date; s date; q text; f text[]; v date; lab text; dconf boolean; sconf boolean;
begin
  if p_text is null or sep = '' or coalesce(dl, '') = '' or coalesce(sl, '') = '' or coalesce(bh, '') = '' or strpos(bh, '{term}') = 0
     or lo is null or lo not in ('date_label', 'label_date') or jsonb_typeof(p_layout->'date_formats') is distinct from 'array' then return; end if;
  ln := array(select btrim(x) from regexp_split_to_table(p_text, E'\r?\n') x);
  i := 1;
  while i <= coalesce(cardinality(ln), 0) loop
    t := null;
    select x into t from jsonb_array_elements_text(coalesce(p_layout->'terms', '[]'::jsonb)) x
     where ln[i] = replace(replace(bh, '{term}', x), '{year}', p_year::text) limit 1;
    if t is null then i := i + 1; continue; end if;
    d := null; s := null; dconf := false; sconf := false; q := ln[i]; i := i + 1;  -- s2020: a conflict is sticky
    while i <= cardinality(ln) and position(sep in ln[i]) > 0 loop
      f := array(select btrim(x) from unnest(string_to_array(ln[i], sep)) x);
      if cardinality(f) = 2 then
        v := security.config_date_v1(case lo when 'date_label' then f[1] else f[2] end, p_layout->'date_formats');
        lab := lower(case lo when 'date_label' then f[2] else f[1] end);
        if v is not null and lab = dl then if d is not null or dconf then dconf := true; d := null; else d := v; end if; q := q || ' / ' || ln[i];
        elsif v is not null and lab = sl then if s is not null or sconf then sconf := true; s := null; else s := v; end if; q := q || ' / ' || ln[i]; end if;
      end if;
      i := i + 1;
    end loop;
    if d is not null and s is not null then term := t; start_date := s; deadline := d; quote := q; return next; end if;
  end loop;
end $f$;


create or replace function security.reader_gate_field_config_v1(p_provider uuid, p_field text, p_year integer default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $f$
-- CF-247 s2019: the effective reader and gate configuration of one university's course field, its inheritance, versions and recovery
declare v_year int := coalesce(p_year, extract(year from (now() at time zone 'Australia/Melbourne'))::int
                                       + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int);
  v_cfg jsonb; v_mod text; v_rf text[]; v_active int; v_country text;
begin
  if p_provider is null or p_field is null then return null; end if;
  select l.module, l.rule_fields into v_mod, v_rf from security.maintenance_field_lineage_v1(p_field) l;
  v_cfg := security.field_effective_config_v1(p_provider, p_field, v_year);
  v_active := (v_cfg->>'version')::int;
  select c.iso_alpha2 into v_country from catalogue.providers p join ref.countries c on c.id = p.country_id where p.id = p_provider;
  return jsonb_build_object(
    'provider_id', p_provider, 'field', p_field, 'year', v_year, 'module', coalesce(v_cfg->>'module', v_mod), 'rule_fields', to_jsonb(v_rf),
    'effective', v_cfg,
    'versions', coalesce((
      select jsonb_agg(jsonb_build_object('version', v.version, 'state', v.state, 'created_at', v.created_at, 'qualified_at', v.qualified_at,
               'content_sha', encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex'),
               'same_content_as_active', encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') = v_cfg->>'content_sha',
               'active_for', (select jsonb_agg(s.module order by s.module) from pipeline.mapping_module_state s where s.provider_id = v.provider_id and s.active_version = v.version),
               'qualifications', (select jsonb_agg(jsonb_build_object('module', q.module, 'baseline', q.baseline, 'reader_build', q.reader_build, 'saved_at', q.saved_at,
                                                                      'saved_by', q.saved_by, 'verdict', coalesce(q.result->>'verdict', q.result->>'outcome')) order by q.saved_at desc)
                                    from pipeline.mapping_module_qualifications q where q.provider_id = v.provider_id and q.version = v.version))
             order by v.version desc)
        from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider and (v.version >= coalesce(v_active, 0) or v.state in ('active', 'qualified'))), '[]'::jsonb),
    'rules', coalesce((
      select jsonb_agg(jsonb_build_object('field', k.field, 'key', k.rule_key, 'label', k.label, 'value', z.val, 'source', z.src,
               -- s2020 (PC-V743-FIELD-OWNERS): Acceptance rules are those the admission proof, the verified apply or the validator read (their used_by);
               -- every other rule is an Extraction rule
               'role', case when coalesce(k.used_by, '') ~* '(d74|apply_verified|validator|proof)' then 'acceptance' else 'extraction' end,
               'used_by', k.used_by) order by k.field, k.sort, k.rule_key)
        from pipeline.reader_rule_keys k
        cross join lateral (
          select case when pr.value is not null then pr.value when mr.v is not null then mr.v when cr.v is not null then cr.v when gr.value is not null then gr.value end val,
                 case when pr.value is not null then 'university' when mr.v is not null then 'active mapping' when cr.v is not null then 'country'
                      when gr.value is not null then 'platform default' else 'none' end src
            from (select 1) one
            left join pipeline.reader_rules pr on pr.scope = 'provider' and pr.provider_id = p_provider and pr.field = k.field and pr.rule_key = k.rule_key and pr.state = 'active'
            left join lateral (select security.d74_active_mapping_v1(p_provider, x.module) -> 'rules' -> k.field -> k.rule_key v
                                 from unnest(case k.field when 'all' then array['fees', 'intakes', 'english'] else array[k.field] end) with ordinality x(module, o)
                                where k.field in ('fees', 'intakes', 'english', 'all')
                                  and security.d74_active_mapping_v1(p_provider, x.module) -> 'rules' -> k.field ? k.rule_key order by x.o limit 1) mr on true
            left join lateral (select security.reader_rule_country_v1(p_provider, k.field, k.rule_key) v) cr on true
            left join pipeline.reader_rules gr on gr.scope = 'global' and gr.field = k.field and gr.rule_key = k.rule_key and gr.state = 'active') z
       where k.field = any (v_rf)), '[]'::jsonb),
    -- s2020: Admission Results: the outcomes of the field's latest admission batch for each reading job (one row per proof row; ADMITTED with receipts)
    'admission_results', coalesce((select jsonb_agg(jsonb_build_object('reason', x.reason, 'rows', x.n, 'receipts', x.rc, 'last', x.last) order by x.n desc)
                         from (select d.reason, count(*) n, count(d.receipt_id) rc, max(b.created_at) last
                                 from (select distinct on (b0.job_id) b0.* from pipeline.d74_field_batches b0
                                        where b0.provider_id = p_provider and b0.reporting_year = v_year
                                          and b0.field = case p_field when 'provider_tuition' then 'fees' else p_field end
                                        order by b0.job_id, b0.created_at desc) b
                                 join pipeline.d74_row_dispositions d on d.batch_id = b.id group by 1) x), '[]'::jsonb),
    -- s2020: Protected checks: what no Field profile can change; the engine enforces them for every field
    'protected_checks', jsonb_build_array('Identity: the course is matched by its CRICOS code, its own course code or its exact unique title',
                         'Provenance: every value comes from the university''s own stored page, by its hash', 'Audience: international view and wording',
                         'Year and edition of the value', 'Manual locks and pauses', 'Conflicts: two different values for one key are held',
                         'One write per key (idempotent receipts) and read-back', 'Permissions and independent qualification'),
    'failed_comparisons', jsonb_build_object(
      'd74', coalesce((select jsonb_agg(jsonb_build_object('reason', x.reason, 'rows', x.n, 'last', x.last) order by x.n desc)
                         from (select j.reason, count(*) n, max(j.judged_at) last from pipeline.d74_row_judgements j
                                where j.provider_id = p_provider and j.field = case p_field when 'provider_tuition' then 'fees' when 'deadline' then 'intakes' else p_field end
                                  and j.reason <> 'ROW_VERIFIED' group by 1 order by 2 desc limit 12) x), '[]'::jsonb),
      'gap_controller', coalesce((select jsonb_object_agg(x.k, x.n) from (select coalesce(s.outcome_class, s.action) k, count(*) n from pipeline.gap_controller_state s
                                   where s.provider_id = p_provider and s.attribute = p_field and s.reporting_year = v_year and s.resolved_at is null group by 1) x), '{}'::jsonb)),
    'recovery', coalesce((select jsonb_object_agg(x.k, x.n) from (
                  select g.state || coalesce(':' || g.reason, '') k, count(*) n from pipeline.gap_read_receipts g
                   where g.provider_id = p_provider and g.reporting_year = v_year and g.detail->'effective'->>'schema' = 'field-v2'
                     and (g.detail->'effective'->>'field' = p_field or g.mapping_sha256 = v_cfg->>'digest') group by 1) x), '{}'::jsonb),
    'activations', coalesce((select jsonb_agg(jsonb_build_object('action', a.action, 'version', a.version, 'previous_version', a.previous_version, 'at', a.at,
                                                               'by', a.actor_label, 'reason', a.reason) order by a.at desc)
                               from (select * from pipeline.mapping_module_activations a where a.provider_id = p_provider and a.module = coalesce(v_cfg->>'module', v_mod)
                                      order by a.at desc limit 10) a), '[]'::jsonb),
    'computed_at', now());
end $f$;
