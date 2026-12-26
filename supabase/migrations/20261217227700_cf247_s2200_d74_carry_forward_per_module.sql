-- CF-247 s2200 D74-CarryForwardPerModule (COORD-S1 release 252 §0 and release 253 §1; name approved by COORD-S1 under the Platform Admin's 26 Dec
-- item 2 delegation, recorded in V743-DECISION-AUTHORITY.md, 26 Dec 2026 19:06 AEDT). Generic D74 check machinery; no university, address, course,
-- word list, pattern, amount, date or period phrase in this file.
-- The carry of a mapping qualification to a confirmed reader build compared each sampled page's whole reader output, so a build that changed one
-- field's proof rows (for example English) stopped every module's carry: after the 17:01 confirm, 46 of 48 universities had no runnable fee module.
-- Each module is now compared on its own:
--   * security.reader_output_part_module_v1(kind, key): which module owns each part of a reader output. 'page' parts (the page identity: cricos,
--     cricos_codes, d74_proof.identity; prepared_page_sha256, text_prep, year_presence, international_view; the proof version and year) belong to
--     every module. A part it does not name is unclassed (null). Fixed: this is the reader's own output shape, not a catalogue value; a new
--     reader key is unclassed until it is named here, and an unclassed difference holds every module (fail closed).
--   * security.reader_output_module_parts_v1(output): the output split into parts. Top-level keys; null_reasons by key; d74_proof keys; d74_proof.rows
--     and typed_candidates grouped by their own "field" (in the order the reader wrote them); d74_proof.field_shas by field.
--   * security.reader_output_module_diff_v1(a, b): the first differing part per module, the first differing page part and the first differing
--     unclassed part. d74_proof.rules_sha (one fingerprint of the whole rule snapshot) is judged through d74_proof.field_shas (one fingerprint a
--     field, security.d74_field_shas_v1, which includes the shared parts) when both outputs carry field_shas; otherwise a rules_sha difference is
--     a page difference.
--   * security.carry_forward_module_decision_v1(modules, items, read, diffs): pure. A module carries only when every sampled item was read on the
--     confirmed build, no item has a page or unclassed difference, every item's own parts of that module are identical, and the module has output
--     in the sample. No threshold. The receipt lists, per module, items, identical and the first differing part.
--   * security.mapping_qualification_carry_forward_v1: uses the decision; only modules in the earlier qualification's modules_passed may carry
--     (none named: nothing carries). Fees and intakes carry separately. It saves module qualifications as before and activates nothing. The s1830
--     automatic re-qualification (same row rule, sample_only, one job, once) still runs when any passed module is held for a difference.
-- Live definition replaced (read 26 Dec 2026 19:2x AEDT, live head 20261217227500; the migration stops if it differs):
--     security.mapping_qualification_carry_forward_v1(integer)    definition md5 b29e7b5e296a0b316cdb7dd671a8bce9
-- Version 20261217227700 sits below the open #2574 (228000) and #2579 (229000) so neither needs a rename.
-- G3 untouched (no consumer object). Nothing dropped or deleted. No table, job or setting. No temporary objects. Spend: none.
-- Replaces: security.mapping_qualification_carry_forward_v1(integer), in place (whole-output comparison becomes per-module)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2200-d74-carry-forward-per-module-contract.spec.mjs; rolled-back database test supabase/tests/s2200_d74_carry_forward_per_module.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if md5(pg_get_functiondef('security.mapping_qualification_carry_forward_v1(integer)'::regprocedure)) <> 'b29e7b5e296a0b316cdb7dd671a8bce9' then
    raise exception 's2200 pre-flight: security.mapping_qualification_carry_forward_v1 differs from the definition read'; end if;
end $pre$;

-- which module owns a part of a reader output; null = unclassed
create or replace function security.reader_output_part_module_v1(p_kind text, p_key text)
returns text
language sql
immutable
set search_path to ''
as $f$
  -- fixed: the reader's own output shape (cloudflare/reader-burst/container fields_v1 and coverage-sweep/d74-proof.ts), not a catalogue value
  select case p_kind
    when 'key' then case
      when p_key in ('ok', 'cricos', 'cricos_codes', 'prepared_page_sha256', 'prepared_page', 'text_prep', 'year_presence', 'international_view') then 'page'
      when p_key in ('fee', 'fee_status', 'fee_period', 'fee_refused') then 'fees'
      when p_key in ('intakes', 'intake_status', 'intake_month_only_seen') then 'intakes'
      when p_key = 'ielts' then 'english'
      when p_key = 'closing_date' then 'deadline'
      when p_key = 'delivery' then 'delivery'
      when p_key = 'duration' then 'duration'
      when p_key = 'official_link' then 'link' end
    when 'null_reason' then case
      when p_key = 'cricos' then 'page'
      when p_key = 'fee' then 'fees'
      when p_key = 'intakes' then 'intakes'
      when p_key = 'ielts' then 'english'
      when p_key = 'closing_date' then 'deadline'
      when p_key = 'delivery' then 'delivery'
      when p_key = 'duration' then 'duration'
      when p_key = 'official_link' then 'link' end
    when 'field' then case when p_key in ('fees', 'intakes', 'english', 'deadline', 'delivery', 'duration') then p_key end
    when 'proof' then case
      when p_key in ('version', 'year', 'identity') then 'page'
      when p_key = 'rules_sha' then 'rules_sha' end
  end
$f$;
comment on function security.reader_output_part_module_v1(text, text) is 'CF-247 s2200 D74-CarryForwardPerModule: the module that owns a part of a reader output (key, null_reason, field or proof). page = every module; null = unclassed, which holds every module when it differs.';

-- a reader output split into classed parts
create or replace function security.reader_output_module_parts_v1(p_output jsonb)
returns table(module text, part text, val jsonb)
language sql
immutable
set search_path to ''
as $f$
  with o as (select (case when jsonb_typeof(p_output) = 'object' then p_output else '{}'::jsonb end) - 'request_id' - 'reader' o),
  top as (
    select security.reader_output_part_module_v1('key', k) module, k part, o.o->k val
      from o, jsonb_object_keys(o.o) k where k not in ('d74_proof', 'null_reasons', 'typed_candidates')),
  nr as (
    select security.reader_output_part_module_v1('null_reason', k), 'null_reasons.' || k, o.o->'null_reasons'->k
      from o, jsonb_object_keys(case when jsonb_typeof(o.o->'null_reasons') = 'object' then o.o->'null_reasons' else '{}'::jsonb end) k
    union all
    select null, 'null_reasons', o.o->'null_reasons' from o where o.o ? 'null_reasons' and jsonb_typeof(o.o->'null_reasons') is distinct from 'object'),
  tc as (
    select security.reader_output_part_module_v1('field', f), 'typed_candidates[' || f || ']', jsonb_agg(e order by n)
      from o, jsonb_array_elements(case when jsonb_typeof(o.o->'typed_candidates') = 'array' then o.o->'typed_candidates' else '[]'::jsonb end) with ordinality x(e, n),
           lateral (select coalesce(case when jsonb_typeof(e) = 'object' then e->>'field' end, '') f) ff
     group by f
    union all
    select null, 'typed_candidates', o.o->'typed_candidates' from o where o.o ? 'typed_candidates' and jsonb_typeof(o.o->'typed_candidates') is distinct from 'array'),
  pf as (select o.o->'d74_proof' p from o where o.o ? 'd74_proof'),
  pm as (
    select security.reader_output_part_module_v1('proof', k), 'd74_proof.' || k, pf.p->k
      from pf, jsonb_object_keys(case when jsonb_typeof(pf.p) = 'object' then pf.p else '{}'::jsonb end) k where k not in ('rows', 'field_shas')
    union all
    select 'page', 'd74_proof', pf.p from pf where jsonb_typeof(pf.p) is distinct from 'object'
    union all
    select security.reader_output_part_module_v1('field', f), 'd74_proof.rows[' || f || ']', jsonb_agg(e order by n)
      from pf, jsonb_array_elements(case when jsonb_typeof(pf.p->'rows') = 'array' then pf.p->'rows' else '[]'::jsonb end) with ordinality x(e, n),
           lateral (select coalesce(case when jsonb_typeof(e) = 'object' then e->>'field' end, '') f) ff
     group by f
    union all
    select null, 'd74_proof.rows', pf.p->'rows' from pf where jsonb_typeof(pf.p) = 'object' and pf.p ? 'rows' and jsonb_typeof(pf.p->'rows') is distinct from 'array'
    union all
    select security.reader_output_part_module_v1('field', k), 'd74_proof.field_shas.' || k, pf.p->'field_shas'->k
      from pf, jsonb_object_keys(case when jsonb_typeof(pf.p->'field_shas') = 'object' then pf.p->'field_shas' else '{}'::jsonb end) k
    union all
    select null, 'd74_proof.field_shas', pf.p->'field_shas' from pf where jsonb_typeof(pf.p) = 'object' and pf.p ? 'field_shas' and jsonb_typeof(pf.p->'field_shas') is distinct from 'object')
  select * from top union all select * from nr union all select * from tc union all select * from pm
$f$;
comment on function security.reader_output_module_parts_v1(jsonb) is 'CF-247 s2200 D74-CarryForwardPerModule: a reader output split into parts, each with its owning module (security.reader_output_part_module_v1). Proof rows and typed candidates are grouped by their own field, in the order written.';

-- the first differing part per module, page part and unclassed part
create or replace function security.reader_output_module_diff_v1(p_a jsonb, p_b jsonb)
returns jsonb
language sql
immutable
set search_path to ''
as $f$
  with a as (select * from security.reader_output_module_parts_v1(p_a)),
       b as (select * from security.reader_output_module_parts_v1(p_b)),
       shas as (select jsonb_typeof(p_a->'d74_proof'->'field_shas') = 'object' and jsonb_typeof(p_b->'d74_proof'->'field_shas') = 'object' both_have),
       d as (
         select coalesce(a.module, b.module) module, coalesce(a.part, b.part) part
           from a full join b on a.part = b.part
          where a.part is null or b.part is null or a.val is distinct from b.val),
       dc as (
         -- rules_sha: judged through the per-field fingerprints when both outputs carry them, otherwise a page difference
         select case when d.module = 'rules_sha' then case when s.both_have then null else 'page' end else d.module end module, d.part, coalesce(d.module = 'rules_sha', false) rs
           from d cross join shas s),
       pres as (select distinct module from (select module from a union select module from b) x where module is not null and module not in ('page', 'rules_sha'))
  select jsonb_build_object(
    'modules', coalesce((select jsonb_object_agg(module, part) from (select module, min(part) part from dc where module is not null and module <> 'page' group by module) x), '{}'::jsonb),
    'page', (select min(part) from dc where module = 'page'),
    'unclassed', (select min(part) from dc where module is null and not rs),
    'present', coalesce((select jsonb_agg(module order by module) from pres), '[]'::jsonb))
$f$;
comment on function security.reader_output_module_diff_v1(jsonb, jsonb) is 'CF-247 s2200 D74-CarryForwardPerModule: compares two reader outputs part by part. Returns the first differing part per module, the first differing page part (holds every module), the first differing unclassed part (holds every module) and the modules with output on either side.';

-- pure decision: which passed modules carry, with the receipt
create or replace function security.carry_forward_module_decision_v1(p_modules text[], p_items integer, p_read integer, p_diffs jsonb)
returns jsonb
language sql
immutable
set search_path to ''
as $f$
  with e as (select x from jsonb_array_elements(case when jsonb_typeof(p_diffs) = 'array' then p_diffs else '[]'::jsonb end) x),
  g as (select count(*) filter (where x->>'page' is not null) page_n, min(x->>'page') page_first,
               count(*) filter (where x->>'unclassed' is not null) uncl_n, min(x->>'unclassed') uncl_first, count(*) n from e),
  m as (
    select mm, count(e.x) filter (where e.x->'modules'->>mm is null) identical, count(e.x) filter (where e.x->'present' ? mm) present,
           min(e.x->'modules'->>mm) first_diff
      from unnest(coalesce(p_modules, '{}'::text[])) mm left join e on true group by mm),
  r as (
    select m.*, coalesce(coalesce(p_items, 0) > 0 and p_read = p_items and g.n = p_items and g.page_n = 0 and g.uncl_n = 0
                 and m.identical = p_items and m.present > 0, false) carry,
           case when coalesce(p_items, 0) = 0 then 'the qualifying job has no stored items'
                when coalesce(p_read, 0) < p_items or g.n < p_items then 'items not yet read on the confirmed build'
                when g.uncl_n > 0 then 'an unclassed part of the output changed: ' || g.uncl_first
                when g.page_n > 0 then 'the page identity or a shared part changed: ' || g.page_first
                when m.present = 0 then 'no output of this module in the sample'
                when m.identical < p_items then 'module output changed on the confirmed build: a new qualification is needed'
           end why
      from m cross join g)
  select jsonb_build_object(
    'carry', coalesce((select jsonb_agg(mm order by mm) from r where carry), '[]'::jsonb),
    'held', coalesce((select jsonb_agg(mm order by mm) from r where not carry), '[]'::jsonb),
    'held_for_difference', coalesce((select bool_or(not carry and why not in ('the qualifying job has no stored items', 'items not yet read on the confirmed build', 'no output of this module in the sample')) from r), false),
    'items', coalesce(p_items, 0), 'read_on_build', coalesce(p_read, 0),
    'page_differs', (select page_n from g), 'page_first', (select page_first from g),
    'unclassed_differs', (select uncl_n from g), 'unclassed_first', (select uncl_first from g),
    'receipt', coalesce((select jsonb_object_agg(mm, jsonb_build_object('items', coalesce(p_items, 0), 'identical', identical, 'present', present,
                                                                        'first_differing', first_diff, 'carried', carry, 'why', why)) from r), '{}'::jsonb))
$f$;
comment on function security.carry_forward_module_decision_v1(text[], integer, integer, jsonb) is 'CF-247 s2200 D74-CarryForwardPerModule: pure decision of which passed modules carry to a confirmed reader build. Every sampled item read and equal in that module''s own parts, no page or unclassed difference, and output of that module in the sample; no threshold. Returns carry, held and a receipt per module.';

create or replace function security.mapping_qualification_carry_forward_v1(p_limit integer default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_build text := (select s.value #>> '{}' from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.intended_reader_build');
  v_conf record;
  v_limit integer := greatest(1, coalesce(p_limit, security.pipeline_num_v1('batch.mapping_carry_forward', 20)::integer));
  c record; it record;
  v_n integer; v_cov integer; v_same integer; v_job uuid; v_settings text; v_jobs jsonb; v_rq jsonb; v_rq_n integer := 0;  -- s1830
  v_rq_max integer := greatest(0, security.pipeline_num_v1('batch.mapping_auto_requalify', 3)::integer);  -- s1830: re-qualifications a run
  v_modules text[]; m text; v_saved integer;
  v_diffs jsonb; v_dec jsonb; v_carry text[];  -- s2200
  v_out jsonb := '[]'::jsonb; v_carried integer := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if coalesce(v_build, '') !~ '^[0-9a-f]{12}$' then return jsonb_build_object('held', 'NO_INTENDED_BUILD'); end if;  -- fixed: a reader build id is 12 hex
  select * into v_conf from pipeline.reader_build_confirmations x where x.build = v_build and x.superseded_at is null order by x.confirmed_at desc limit 1;
  if v_conf.id is null then return jsonb_build_object('held', 'BUILD_NOT_CONFIRMED', 'build', v_build); end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247.mapping_carry_forward')) then return jsonb_build_object('skipped', 'another run is in progress'); end if;

  for c in
    select v.provider_id, v.version, v.state, v.mapping,
           -- the qualification activation reads: the newest saved module result when newer than the version's own qualification
           coalesce((select x.result from pipeline.mapping_module_qualifications x where x.provider_id = v.provider_id and x.version = v.version
                      and (v.qualified_at is null or x.saved_at > v.qualified_at) order by x.saved_at desc limit 1),
                    v.qualification->'against_admitted', v.qualification->'against_pilot') r,
           coalesce((select x.reader_build from pipeline.mapping_module_qualifications x where x.provider_id = v.provider_id and x.version = v.version
                      and (v.qualified_at is null or x.saved_at > v.qualified_at) order by x.saved_at desc limit 1), v.qualification->>'reader_build') b0
      from pipeline.uni_adapter_mapping_versions v
     where v.state in ('qualified', 'active')
       and security.mapping_requalify_wanted_v1(v.provider_id, v.version)  -- CF-247 s1928 (part I): the newest qualified version per module, or the active one
       and not exists (select 1 from pipeline.mapping_module_qualifications x where x.provider_id = v.provider_id and x.version = v.version
                        and x.reader_build = v_build
                        and x.saved_at >= greatest(v_conf.confirmed_at, now() - make_interval(days => security.pipeline_num_v1('layer3_rules.requalify_days', 90)::integer)))  -- CF-247 s1934
       and (coalesce(v.qualification->>'reader_build', '') <> v_build or nullif(v.qualification->>'bound_at', '')::timestamptz < v_conf.confirmed_at
            -- CF-247 s1934: an active version is judged again once its last qualification is older than layer3_rules.requalify_days
            or (v.state = 'active' and coalesce(v.qualified_at, '-infinity'::timestamptz)
                                         < now() - make_interval(days => security.pipeline_num_v1('layer3_rules.requalify_days', 90)::integer)))
     order by v.version desc, (v.state = 'active') desc, v.provider_id  -- CF-247 s1928: newest first
     limit v_limit
  loop
    if c.r is null or not pg_input_is_valid(c.r->>'job', 'uuid') or coalesce((c.r->>'passed')::boolean, false) is not true then
      v_out := v_out || jsonb_build_array(jsonb_build_object('provider_id', c.provider_id, 'version', c.version, 'carried', false, 'why', 'no passed qualification with a job'));
      continue;
    end if;
    -- every item the qualifying job read, against a result on the confirmed build for the same stored evidence, university and mapping version
    select count(*), count(nb.job_id), count(*) filter (where nb.o = q0.o),
           (select x from unnest(array_agg(nb.job_id order by nb.recorded_at desc) filter (where nb.job_id is not null)) x limit 1),
           coalesce(jsonb_agg(distinct nb.job_id) filter (where nb.job_id is not null), '[]'::jsonb),
           -- CF-247 s2200: each read item compared part by part, so each module is judged on its own
           coalesce(jsonb_agg(security.reader_output_module_diff_v1(q0.o, nb.o)) filter (where nb.job_id is not null), '[]'::jsonb)
      into v_n, v_cov, v_same, v_job, v_jobs, v_diffs
      -- the base tables of pipeline.reader_job_item_results, by their keys (the view has no index)
      from (select r0.evidence_id, r0.evidence_sha256, r0.route, r0.output - 'request_id' - 'reader' o
              from pipeline.reader_job_items i0
              join pipeline.reader_job_results r0 on r0.evidence_id = i0.evidence_id and r0.route = i0.route and r0.reader_version = i0.result_reader_version
             where i0.job_id = (c.r->>'job')::uuid and r0.status = 'ok') q0
      left join lateral (
        -- CF-247 s1928 (part I): a result on the confirmed build counts when a job of this university and version holds it, whether that job read the page
        -- itself or the submit route gave it the result already read (reader_job_items.result_reader_version); the output must still be identical below
        select i1.job_id, r1.recorded_at, r1.output - 'request_id' - 'reader' o
          from pipeline.reader_job_items i1
          join pipeline.reader_job_results r1 on r1.evidence_id = i1.evidence_id and r1.route = i1.route and r1.reader_version = i1.result_reader_version
          join pipeline.reader_job_manifests mf on mf.job_id = i1.job_id
         where i1.evidence_id = q0.evidence_id and i1.route = q0.route and r1.evidence_sha256 is not distinct from q0.evidence_sha256
           and r1.status = 'ok' and r1.reader_build = v_build
           and exists (select 1 from jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) mp
                        where mp->>'provider_id' = c.provider_id::text and mp->>'mapping_version' = c.version::text)
         order by r1.recorded_at desc limit 1) nb on true;
    -- CF-247 s2200: only the modules the earlier qualification passed may carry; none named, nothing carries
    v_modules := array(select x from jsonb_array_elements_text(case when jsonb_typeof(c.r->'modules_passed') = 'array' then c.r->'modules_passed' else '[]'::jsonb end) x
                        where x in ('fees', 'intakes', 'english', 'entry'));  -- fixed: the modules pipeline.mapping_module_qualifications holds
    if coalesce(v_n, 0) = 0 then
      v_out := v_out || jsonb_build_array(jsonb_build_object('provider_id', c.provider_id, 'version', c.version, 'carried', false, 'why', 'the qualifying job has no stored items'));
      continue;
    elsif v_cov < v_n then
      v_out := v_out || jsonb_build_array(jsonb_build_object('provider_id', c.provider_id, 'version', c.version, 'carried', false,
                                                             'why', 'items not yet read on the confirmed build', 'items', v_n, 'read_on_build', v_cov));
      continue;
    elsif cardinality(v_modules) = 0 then
      v_out := v_out || jsonb_build_array(jsonb_build_object('provider_id', c.provider_id, 'version', c.version, 'carried', false,
                                                             'why', 'the qualification names no modules_passed', 'items', v_n, 'identical', v_same));
      continue;
    end if;
    v_dec := security.carry_forward_module_decision_v1(v_modules, v_n, v_cov, v_diffs);
    v_carry := array(select jsonb_array_elements_text(v_dec->'carry'));
    if cardinality(v_carry) > 0 then
      select j.settings_sha256 into v_settings from pipeline.reader_jobs j where j.id = v_job;
      v_saved := 0;
      foreach m in array v_carry loop
        insert into pipeline.mapping_module_qualifications(provider_id, version, module, baseline, job_id, reader_build, settings_sha256, result, saved_by)
        values (c.provider_id, c.version, m, coalesce(c.r->>'baseline', 'carried'), v_job, v_build, v_settings,
                c.r || jsonb_build_object('carried_forward', jsonb_build_object('from_build', c.b0, 'from_job', c.r->>'job', 'to_build', v_build, 'to_jobs', v_jobs,
                                                                               'items', v_n, 'identical', v_same, 'confirmation', v_conf.id,
                                                                               'module', m, 'module_receipt', v_dec->'receipt'->m,
                                                                               'rule', 's2200 per-module unchanged sample output')),
                'carry_forward');
        v_saved := v_saved + 1;
      end loop;
      insert into pipeline.admin_control_events(area, action, target, detail, actor)
      values ('mapping', 'qualification_carry_forward', c.provider_id::text || ':v' || c.version,
              jsonb_build_object('decision', 'COORD-S1 release 253 §1 (s2200): qualification carried to the confirmed build per module, that module''s sample output unchanged',
                                 'provider_id', c.provider_id, 'version', c.version, 'modules', to_jsonb(v_carry), 'held', v_dec->'held', 'receipt', v_dec->'receipt',
                                 'from_build', c.b0, 'to_build', v_build, 'confirmation', v_conf.id,
                                 'from_job', c.r->>'job', 'to_jobs', v_jobs, 'items', v_n, 'identical', v_same), null);
      v_carried := v_carried + 1;
    end if;
    v_out := v_out || jsonb_build_array(jsonb_build_object('provider_id', c.provider_id, 'version', c.version, 'carried', cardinality(v_carry) > 0,
                                                           'modules', to_jsonb(v_carry), 'held', v_dec->'held', 'items', v_n, 'identical', v_same,
                                                           'why', case when jsonb_array_length(v_dec->'held') > 0 then (select string_agg(k || ': ' || (v_dec->'receipt'->k->>'why'), '; ' order by k)
                                                                                                                         from jsonb_array_elements_text(v_dec->'held') k) end,
                                                           'receipt', v_dec->'receipt'));
    -- s1830 (COORD-20261208-463): re-qualify at once on the job that read every sampled item on the confirmed build (same row rule), once per job,
    -- now when any passed module is held for a difference (s2200)
    if coalesce((v_dec->>'held_for_difference')::boolean, false)
       and v_rq_n < v_rq_max and jsonb_array_length(v_jobs) = 1 and not exists (select 1 from pipeline.admin_control_events ex where ex.action = 'qualification_auto_requalify'
                     and ex.detail->>'provider_id' = c.provider_id::text and ex.detail->>'version' = c.version::text and ex.detail->>'job' = v_job::text) then
      begin
        v_rq := security.uni_adapter_mapping_qualify_v2(c.provider_id, c.version, v_job,
                  'COORD-20261208-441/463: automatic re-qualification on the confirmed build (output changed; row rule unchanged)', 'sample_only');
      exception when others then
        v_rq := jsonb_build_object('error', left(sqlerrm, 300));
      end;
      insert into pipeline.admin_control_events(area, action, target, detail, actor)
      values ('mapping', 'qualification_auto_requalify', format('%s v%s', c.provider_id, c.version),
              jsonb_build_object('decision', 'COORD-20261208-441/463: re-qualify automatically, row rule unchanged', 'provider_id', c.provider_id,
                                 'version', c.version, 'job', v_job, 'build', v_build, 'items', v_n, 'identical', v_same, 'held', v_dec->'held',
                                 'passed', v_rq->'passed', 'saved', v_rq->'saved', 'error', v_rq->'error'), null);
      v_rq_n := v_rq_n + 1;
      v_out := v_out || jsonb_build_array(jsonb_build_object('provider_id', c.provider_id, 'version', c.version, 'requalified_on', v_job,
                                                             'saved', v_rq->'saved', 'error', v_rq->'error'));
    end if;
  end loop;
  return jsonb_build_object('build', v_build, 'confirmation', v_conf.id, 'checked', jsonb_array_length(v_out), 'carried', v_carried, 'versions', v_out);
end $function$;

-- read-back
do $rb$
begin
  if security.reader_output_part_module_v1('key', 'fee') is distinct from 'fees' or security.reader_output_part_module_v1('key', 's2200_unknown') is not null then
    raise exception 's2200 read-back: the part classes are not as written'; end if;
  if (security.reader_output_module_diff_v1('{"fee_status":"read","intakes":[]}', '{"fee_status":"read","intakes":[]}')->'modules') <> '{}'::jsonb then
    raise exception 's2200 read-back: equal outputs differ'; end if;
  if pg_get_functiondef('security.mapping_qualification_carry_forward_v1(integer)'::regprocedure) not like '%carry_forward_module_decision_v1(v_modules, v_n, v_cov, v_diffs)%' then
    raise exception 's2200 read-back: the carry does not use the per-module decision'; end if;
end $rb$;
