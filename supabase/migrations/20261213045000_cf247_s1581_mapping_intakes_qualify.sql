-- CF-247 s1581 (S1-Build, 3 Dec 2026). Mapping intake patterns by kind, and qualification of a mapping against the pilot's parsed evidence
-- (SS-Pilot finding 17:55: fields-v1 read 0 intakes; ONDEMAND workflow v1.2 §23.2).
-- Replaces: security.uni_adapter_mapping_check_v1 (also checks patterns.intakes, the pilot's kinds dated, row and named; refuses a month-only kind;
--           each error literal is typed text, so a failing check reports its error instead of raising "malformed array literal").
-- Retires: nothing.
--
--   A mapping may carry patterns.intakes: [{kind, re, period?}], kind dated (the page prints day, month and year), row (a period, its year and a
--   campus on one line) or named (a named session with its year), each anchored to its year (C32). A month-only kind is refused until the Platform
--   Admin decides whether a month may be dated from the official calendar period (C32 / Rule B); the rule is not changed here.
--   security.uni_adapter_mapping_qualify_v1(provider, version, job) compares a fields-v1 container job run with that mapping over the pilot's stored
--   pages with what the pilot parsed from the same pages: fees (amount for the year) and intakes (period and year, the mapping's skipped campuses
--   left out). It passes when no fee disagrees, fee coverage and intake agreement reach their settings, and then saves the mapping again as a new
--   qualified version with the comparison attached. A mapping is used for admission only when qualified (unchanged).
-- No cron, job or switch. Nothing dropped or deleted.

do $pre$
begin
  if md5(pg_get_functiondef('security.uni_adapter_mapping_check_v1(jsonb)'::regprocedure)) <> 'dce48be8b0ca55244562aaef2763ec82' then
    raise exception 's1581 pre-check: uni_adapter_mapping_check_v1 is not the expected definition'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'mapping.qualify_fee_coverage_min', 'Mapping qualification: fee coverage', 'Share of the pages where the pilot read a fee for the year on which the mapping must read one too.', 'number', to_jsonb(0.9), 0.5, 1, 'share', 3510,
   'Job sizes', 'security.uni_adapter_mapping_qualify_v1 (s1581)', 'CF-247 s1581'),
  ('pipeline', 'mapping.qualify_fee_disagree_max', 'Mapping qualification: fees that may differ', 'Fees the mapping reads differently from the pilot that a mapping may still qualify with.', 'number', to_jsonb(0), 0, 10, 'fees', 3511,
   'Job sizes', 'security.uni_adapter_mapping_qualify_v1 (s1581)', 'CF-247 s1581'),
  ('pipeline', 'mapping.qualify_intake_agree_min', 'Mapping qualification: intake agreement', 'Share of the pages with intakes for the year (pilot or mapping) on which the two read the same periods.', 'number', to_jsonb(0.9), 0.5, 1, 'share', 3512,
   'Job sizes', 'security.uni_adapter_mapping_qualify_v1 (s1581)', 'CF-247 s1581')
on conflict do nothing;

create or replace function security.uni_adapter_mapping_check_v1(p jsonb) returns jsonb
language plpgsql stable set search_path = '' as $fn$
declare v_err text[] := '{}'; k text; v text; x jsonb;
begin
  if p is null or jsonb_typeof(p) <> 'object' then return jsonb_build_object('ok', false, 'errors', jsonb_build_array('mapping is not an object')); end if;
  if coalesce(p->'page_view'->>'type', '') not in ('none', 'intl_url', 'query', 'cookie', 'local_storage', 'click', 'not_found') then v_err := v_err || 'page_view.type'::text; end if;
  if coalesce(p->'discovery'->>'method', '') not in ('map', 'constructed', 'catalogue', 'crawl', 'schedule') then v_err := v_err || 'discovery.method'::text; end if;
  if coalesce(p->'identity'->>'rule', '') not in ('cricos_on_page', 'cricos_schedule', 'cricos_or_title', 'title') then v_err := v_err || 'identity.rule'::text; end if;
  for k, v in select y.key, y.value #>> '{}' from jsonb_each(coalesce(p->'patterns', '{}'::jsonb)) y where y.key in ('fee', 'fee_year_block', 'intake') loop
    if not security.pattern_year_anchored_v1(v) then v_err := v_err || ('patterns.' || k || ' is not anchored to its year (C32)'); end if;  -- C32
  end loop;
  -- s1581: intake patterns by kind
  if p->'patterns' ? 'intakes' then
    if jsonb_typeof(p->'patterns'->'intakes') <> 'array' then v_err := v_err || 'patterns.intakes is not a list'::text;
    else
      for x in select * from jsonb_array_elements(p->'patterns'->'intakes') loop
        if x->>'kind' = 'month' then v_err := v_err || 'patterns.intakes: a month-only pattern waits for the Platform Admin decision (C32 / Rule B)'::text;
        elsif coalesce(x->>'kind', '') not in ('dated', 'row', 'named') then v_err := v_err || 'patterns.intakes: kind is dated, row or named'::text;
        elsif not security.pattern_year_anchored_v1(x->>'re') then v_err := v_err || ('patterns.intakes (' || (x->>'kind') || ') is not anchored to its year (C32)');
        end if;
      end loop;
    end if;
  end if;
  if p ? 'fee' then
    if coalesce(p->'fee'->>'period', '') not in ('session', 'semester', 'trimester', 'term', 'year', 'first_year', 'total') then v_err := v_err || 'fee.period'::text; end if;
    if p->'fee'->>'period' in ('session', 'semester', 'trimester', 'term') and coalesce((p->'fee'->>'periods_per_year')::numeric, 0) <= 0 then v_err := v_err || 'fee.periods_per_year'::text; end if;
  end if;
  if p->'fee_schedule' is not null and not coalesce((p->'fee_schedule'->>'skip_vet')::boolean, false) then v_err := v_err || 'fee_schedule.skip_vet must be true (C27)'::text; end if;
  return jsonb_build_object('ok', cardinality(v_err) = 0, 'errors', to_jsonb(v_err));
end $fn$;
comment on function security.uni_adapter_mapping_check_v1(jsonb) is 'CF-247 s1568, s1581: check an OnDemand mapping (shape, year-anchored patterns C32 incl. intake kinds dated/row/named, month-only refused pending decision, known fee period C26, VET skip C27).';

create or replace function security.uni_adapter_mapping_qualify_v1(p_provider uuid, p_version int, p_job uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare v pipeline.uni_adapter_mapping_versions%rowtype; j pipeline.reader_jobs%rowtype; r jsonb; v_year int; v_skip text[]; v_pass boolean; v_save jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  select * into v from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider and x.version = p_version;
  select * into j from pipeline.reader_jobs x where x.id = p_job;
  if v.provider_id is null or j.id is null then raise exception 'INVALID_INPUT: unknown mapping version or job' using errcode = '22023'; end if;
  if j.state <> 'done' or j.route <> 'fields_v1' then raise exception 'INVALID_INPUT: the job must be a finished fields_v1 job' using errcode = '22023'; end if;
  v_year := coalesce((select (x.output->'fee'->>'year')::int from pipeline.reader_job_results x where x.job_id = p_job and x.output->'fee'->>'year' is not null limit 1),
                     extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1);  -- fixed: next year's fees when the job read none
  v_skip := array(select lower(s) from jsonb_array_elements_text(coalesce(v.mapping->'intake_locations'->'skip', '[]'::jsonb)) s);
  with x as (
    select res.evidence_id, res.output o, e.metadata->'parsed' pv
      from pipeline.reader_job_results res join pipeline.evidence_artifacts e on e.id = res.evidence_id
      join catalogue.courses c on c.id = e.entity_id
     where res.job_id = p_job and c.provider_id = p_provider and res.status = 'ok' and e.metadata ? 'pilot'),
  f as (select x.*, (x.pv->'fee'->>'amount')::numeric pa, nullif(x.pv->'fee'->>'year', '')::int py, (x.o->'fee'->>'amount')::numeric ca from x),
  i as (select f.evidence_id,
               (select coalesce(array_agg(distinct (z->>'period') || '|' || (z->>'year') order by (z->>'period') || '|' || (z->>'year')), '{}') from jsonb_array_elements(coalesce(f.o->'intakes', '[]'::jsonb)) z
                 where (z->>'year')::int = v_year) ci,
               (select coalesce(array_agg(distinct (z->>'label') || '|' || (z->>'year') order by (z->>'label') || '|' || (z->>'year')), '{}') from jsonb_array_elements(coalesce(f.pv->'intakes', '[]'::jsonb)) z
                 where nullif(z->>'year', '')::int = v_year and not (lower(coalesce(z->>'location', '')) = any (v_skip))) pi
          from f)
  select jsonb_build_object(
    'pages', (select count(*) from f), 'year', v_year,
    'fee_pilot_read', (select count(*) from f where pa is not null and coalesce(py, v_year) = v_year),
    'fee_mapping_read', (select count(*) from f where ca is not null),
    'fee_agree', (select count(*) from f where pa is not null and ca is not null and pa = ca),
    'fee_disagree', (select count(*) from f where pa is not null and ca is not null and pa <> ca and coalesce(py, v_year) = v_year),
    'intake_pages', (select count(*) from i where cardinality(ci) > 0 or cardinality(pi) > 0),
    'intake_agree', (select count(*) from i where (cardinality(ci) > 0 or cardinality(pi) > 0) and ci = pi),
    'intake_mapping_only', (select count(*) from i where cardinality(ci) > 0 and cardinality(pi) = 0),
    'intake_pilot_only', (select count(*) from i where cardinality(ci) = 0 and cardinality(pi) > 0)) into r;
  v_pass := (r->>'fee_disagree')::int <= security.pipeline_num_v1('mapping.qualify_fee_disagree_max', 0)
        and ((r->>'fee_pilot_read')::int = 0 or (r->>'fee_agree')::numeric / greatest((r->>'fee_pilot_read')::numeric, 1) >= security.pipeline_num_v1('mapping.qualify_fee_coverage_min', 0.9))
        and ((r->>'intake_pages')::int = 0 or (r->>'intake_agree')::numeric / greatest((r->>'intake_pages')::numeric, 1) >= security.pipeline_num_v1('mapping.qualify_intake_agree_min', 0.9))
        and ((r->>'fee_mapping_read')::int > 0 or (r->>'intake_agree')::int > 0);
  r := r || jsonb_build_object('job', p_job, 'version_tested', p_version, 'passed', v_pass, 'thresholds', jsonb_build_object(
         'fee_disagree_max', security.pipeline_num_v1('mapping.qualify_fee_disagree_max', 0), 'fee_coverage_min', security.pipeline_num_v1('mapping.qualify_fee_coverage_min', 0.9),
         'intake_agree_min', security.pipeline_num_v1('mapping.qualify_intake_agree_min', 0.9)));
  if v_pass and v.state = 'draft' then
    v_save := security.uni_adapter_mapping_save_v1(p_provider, v.mapping, 'qualified', jsonb_build_object('against_pilot', r), coalesce(nullif(btrim(p_reason), ''), 'qualified against the pilot''s parsed evidence'),
                                                    'qualified from version ' || p_version || ' by job ' || p_job);
  end if;
  return r || jsonb_build_object('saved', v_save);
end $fn$;
revoke all on function security.uni_adapter_mapping_qualify_v1(uuid, int, uuid, text) from public, anon, authenticated;
comment on function security.uni_adapter_mapping_qualify_v1(uuid, int, uuid, text) is 'CF-247 s1581: compare a fields-v1 container job run with a mapping version against the pilot''s parsed evidence; a passing draft is saved again as a new qualified version with the comparison.';
