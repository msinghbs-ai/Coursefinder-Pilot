CREATE OR REPLACE FUNCTION security.d74_proof_key_parts_v1(p_provider uuid, p_kind text, p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_field text := case p_kind when 'english_tests' then 'english' else p_kind end;  -- fixed: the field whose reader rules each proof kind reads
  v_root text := case p_kind
    when 'fees' then 'security.d74_fee_proofs_v2(uuid,uuid,integer)'
    when 'english' then 'security.d74_english_proofs_v2(uuid,uuid,integer)'
    when 'english_tests' then 'security.d74_english_test_proofs_v1(uuid,uuid,integer)'
    when 'intakes' then 'security.d74_intake_proofs_v1(uuid,uuid,integer)' end;  -- fixed: each proof kind's prover entry point
  v_fns oid[]; v_names text[]; v_code text; v_src text; v_settings text; v_rules text; v_country text; v_mapping text; v_calendar text;
begin
  if v_root is null then raise exception 'INVALID_INPUT: proof kind %', p_kind using errcode = '22023'; end if;
  -- the prover and every function it calls, read from the live code (a function named schema.name( in a body, in security, public or pipeline)
  with recursive walk(o) as (
    select v_root::regprocedure::oid
    union
    select p2.oid from walk w join pg_catalog.pg_proc p on p.oid = w.o
      cross join lateral regexp_matches(p.prosrc, '\m(security|public|pipeline)\.([a-z0-9_]+)\s*\(', 'g') m
      join pg_catalog.pg_namespace n2 on n2.nspname = m[1]
      join pg_catalog.pg_proc p2 on p2.pronamespace = n2.oid and p2.proname = m[2])
  select array_agg(w.o order by w.o::regprocedure::text) into v_fns from walk w;
  select md5(string_agg(o::regprocedure::text || ':' || md5(p.prosrc), ',' order by o::regprocedure::text)),
         string_agg(p.prosrc, E'\n' order by o::regprocedure::text), array_agg(o::regprocedure::text order by o::regprocedure::text)
    into v_code, v_src, v_names from unnest(v_fns) o join pg_catalog.pg_proc p on p.oid = o;
  -- the step that stores the rows, not walked (it calls every kind's prover)
  v_code := md5(v_code || '|' || (select md5(p.prosrc) from pg_catalog.pg_proc p where p.oid = 'security.d74_proof_scoped_rows_v1(uuid,uuid,integer,text,uuid[])'::regprocedure));
  -- the settings that code reads: literal keys of pipeline_num_v1('key' and toolset_setting('toolset', 'key' (followed by || = a prefix)
  with k as (
    select 'pipeline'::text tk, m[1] k, m[2] is not null pre from regexp_matches(v_src, 'pipeline_num_v1\(\s*''([^'']+)''(\s*\|\|)?', 'g') m
    union
    select m[1], m[2], m[3] is not null from regexp_matches(v_src, 'toolset_setting\(\s*''([^'']+)''\s*,\s*''([^'']+)''(\s*\|\|)?', 'g') m)
  select coalesce(md5(string_agg(s.toolset_key || ':' || s.key || '=' || s.value::text, ',' order by s.toolset_key, s.key)), '-') into v_settings
    from pipeline.platform_toolset_settings s
   where exists (select from k where k.tk = s.toolset_key and (s.key = k.k or (k.pre and left(s.key, length(k.k)) = k.k)));
  -- the reader rules the proof can read for this provider: its own rows, and the global rows it falls back to (field and 'all' only)
  select coalesce(md5(string_agg(r.scope || ':' || r.id || ':' || md5(r.value::text), ',' order by r.id)), '-') into v_rules
    from pipeline.reader_rules r
   where r.state = 'active' and r.field in (v_field, 'all')
     and ((r.scope = 'provider' and r.provider_id = p_provider)
       or (r.scope = 'global' and not exists (select from pipeline.reader_rules o
                                               where o.scope = 'provider' and o.provider_id = p_provider and o.field = r.field
                                                 and o.rule_key = r.rule_key and o.state = 'active')));
  select coalesce(md5(string_agg(r.id || ':' || md5(r.value::text), ',' order by r.id)), '-') into v_country
    from pipeline.reader_rules_country r
   where p_provider is not null and r.state = 'active' and r.field in (v_field, 'all')
     and r.country_code = (select c.iso_alpha2 from catalogue.providers p join ref.countries c on c.id = p.country_id where p.id = p_provider)
     and not exists (select from pipeline.reader_rules o where o.scope = 'provider' and o.provider_id = p_provider and o.field = r.field
                        and o.rule_key = r.rule_key and o.state = 'active');
  -- this provider's mapping state and calendar decisions (as in security.d74_job_inputs_key_v1)
  select concat_ws('|',
    (select coalesce(string_agg(s.module || ':' || coalesce(s.active_version::text, '-') || ':' || coalesce(s.updated_at::text, '-'), ',' order by s.module), '-')
       from pipeline.mapping_module_state s where s.provider_id = p_provider),
    (select coalesce(string_agg(v.version::text || ':' || v.state || ':' || coalesce(v.qualified_at::text, '-'), ',' order by v.version), '-')
       from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider and v.state in ('qualified', 'active'))) into v_mapping;
  select count(*)::text || ':' || coalesce(max(c.decided_at)::text, '-') || ':' || coalesce(max(c.approved_at)::text, '-') || ':' || coalesce(max(c.withdrawn_at)::text, '-')
    into v_calendar from pipeline.calendar_qualify_decisions c where c.provider_id = p_provider;
  return jsonb_build_object('kind', p_kind, 'field', v_field, 'year', p_year, 'code', v_code, 'functions', to_jsonb(v_names), 'settings', v_settings,
                            'rules', v_rules, 'country_rules', v_country, 'mapping', md5(v_mapping), 'calendar', v_calendar);
end $function$
