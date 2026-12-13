-- CF-247 s1933 (design change part H steps 1 to 4; Platform Admin approval by name 12 Dec 2026 07:59, restated 09:22): qualify the capture recipe and
-- the mapping together, and release a university to the course page cycle on one verdict.
-- Replaces: UniScout's level-only sample, its probe judged without the at-scale vet, requalification samples that ignore the probe pages, and a gate
--           that opened on a passed profile alone
-- Retires: nothing
--
-- 1. Sample: UniScout's linked-course sample spreads over study levels AND primary campuses (one of each level and campus first), size
--    uniscout.sample_pages as before.
-- 2. Probe and vet: probe captures go through capture lane uniscout_probe (s1930: its format profile may ask for a screenshot) and every probe page
--    is judged by the same vet as at scale (security.capture_vet_v1, s1929); a failure is the probe's reason (CAPTURE_<reason>). Whether the target
--    year is printed is recorded per page (year_printed), never a failure by itself.
-- 3. Same pages: security.mapping_qualify_pages_v2 lists the university's passed probe pages first, then the freshest captures, so the recipe and the
--    mapping are qualified on the same pages.
-- 4. One verdict: security.uniscout_verdict_v1(provider) is passed only when the latest profile passed (and is fresh) AND a mapping version holding a
--    fee or intake block was qualified on the confirmed reader build after that profile finished. security.uniscout_gate_v1 opens a university that
--    has no active module only on that verdict (switch uniscout.verdict_required); a university with an active module is not touched.
-- No university, course, URL, word list, pattern, amount, date or period in code. No d74_ function: the D74 build key does not move.

do $$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.uniscout_stage_v1'::regproc) <> '7b3325421093110fbe625fba62beeb9b' then
    raise exception 's1933: security.uniscout_stage_v1 is not the version this change was written against'; end if;
  if (select md5(prosrc) from pg_proc where proname = 'mapping_qualify_pages_v2' and pronamespace = 'security'::regnamespace) <> '96085a130b15dc8d23f2d5b364ee4bbb' then
    raise exception 's1933: security.mapping_qualify_pages_v2 is not the version this change was written against'; end if;
  if (select md5(prosrc) from pg_proc where proname = 'uniscout_gate_v1' and pronamespace = 'security'::regnamespace) <> '1918a47196cf4bc2058a294b9328f605' then
    raise exception 's1933: security.uniscout_gate_v1 is not the version this change was written against'; end if;
end $$;

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values ('pipeline', 'uniscout.verdict_required', 'UniScout: one verdict before scale',
        '1: a university with no active module is released to the course page cycle only when its UniScout profile passed AND a mapping with a fee or intake block was qualified on the confirmed reader build after that profile. 0: a passed profile alone opens it, as before.',
        'number', to_jsonb(1), 0, 1, 'switch', 'UniScout', 'security.uniscout_gate_v1; security.uniscout_verdict_v1', 3971, 'CF-247 s1933 (Platform Admin approval 12 Dec 2026 07:59 and 09:22)')
on conflict (toolset_key, key) do nothing;

create or replace function security.uniscout_probe_vet_v1(p_course uuid, p_text text, p_mapping jsonb, p_candidate jsonb)
returns text
language sql
stable
security definer
set search_path = pg_catalog, public
as $function$
  -- CF-247 s1933 (part H step 2): a probe page judged by the at-scale vet (security.capture_vet_v1, s1929); the whole-page reason or null
  select case when p_text is null then null
              else security.capture_vet_v1(p_course, p_text,
                     case when p_candidate is not null then jsonb_build_object('page_view', p_candidate) else coalesce(p_mapping, '{}'::jsonb) end)->>'fail' end
$function$;
revoke all on function security.uniscout_probe_vet_v1(uuid, text, jsonb, jsonb) from public, anon, authenticated;

do $$
declare v_def text; v_parts text[][] := array[
  -- 1. sample over levels and primary campuses
  array[$o$row_number() over (partition by y.study_level_id order by md5(y.course_id::text || p_run::text)) rn,$o$,
        $n$row_number() over (partition by y.study_level_id, y.campus_id order by md5(y.course_id::text || p_run::text)) rn,  -- CF-247 s1933: levels and campuses$n$],
  array[$o$dense_rank() over (order by y.study_level_id::text) lvl$o$,
        $n$dense_rank() over (order by y.study_level_id::text, y.campus_id::text) lvl$n$],
  array[$o$select distinct on (c.id) c.id course_id, c.study_level_id, l.url from catalogue.courses c$o$,
        $n$select distinct on (c.id) c.id course_id, c.study_level_id, l.url,
                     (select cc.campus_id from catalogue.course_campuses cc where cc.course_id = c.id order by cc.is_primary desc nulls last, cc.campus_id limit 1) campus_id
                     from catalogue.courses c$n$],
  -- 2a. probe captures through capture lane uniscout_probe
  array[E'        begin\n          v_res := security.ondemand_page_capture_v3(r.provider_id, v_view->>''url'', v_reason || '': probe through the declared ''',
        E'        perform set_config(''cf.capture_lane'', ''uniscout_probe'', true);  -- CF-247 s1933: the probe''s own capture lane (s1930)\n        begin\n          v_res := security.ondemand_page_capture_v3(r.provider_id, v_view->>''url'', v_reason || '': probe through the declared '''],
  array[E'      end loop;\n      update pipeline.university_profiles set state = ''probing'', updated_at = now(),',
        E'      end loop;\n      perform set_config(''cf.capture_lane'', '''', true);  -- CF-247 s1933\n      update pipeline.university_profiles set state = ''probing'', updated_at = now(),'],
  -- 2b. the at-scale vet on every probe page; the year printed or not is recorded
  array[$o$and (v_cand is null or security.uniscout_own_code_on_page_v1((s->>'course_id')::uuid, v_text)), false);  -- CF-247 s1921$o$,
        $n$and (v_cand is null or security.uniscout_own_code_on_page_v1((s->>'course_id')::uuid, v_text)), false);  -- CF-247 s1921
      v_ok := v_ok and security.uniscout_probe_vet_v1((s->>'course_id')::uuid, v_text, v_mapping, v_cand) is null;  -- CF-247 s1933: the at-scale vet$n$],
  array[$o$'missing_sections', v_missing, 'passed', v_ok,$o$,
        $n$'missing_sections', v_missing, 'passed', v_ok,
                     'vet', security.uniscout_probe_vet_v1((s->>'course_id')::uuid, v_text, v_mapping, v_cand),  -- CF-247 s1933
                     'year_printed', case when v_text is not null then position(security.d74_reporting_year_v1()::text in v_text) > 0 end,$n$],
  array[$o$else 'SECTIONS_MISSING: ' || (select string_agg(m2, ', ') from jsonb_array_elements_text(v_missing) m2) end));$o$,
        $n$when jsonb_array_length(v_missing) = 0 and security.uniscout_probe_vet_v1((s->>'course_id')::uuid, v_text, v_mapping, v_cand) is not null
                                    then 'CAPTURE_' || security.uniscout_probe_vet_v1((s->>'course_id')::uuid, v_text, v_mapping, v_cand)  -- CF-247 s1933
                                  else 'SECTIONS_MISSING: ' || (select string_agg(m2, ', ') from jsonb_array_elements_text(v_missing) m2) end));$n$]];
  i int;
begin
  v_def := pg_get_functiondef('security.uniscout_stage_v1'::regproc);
  for i in 1 .. array_length(v_parts, 1) loop
    if (length(v_def) - length(replace(v_def, v_parts[i][1], ''))) / length(v_parts[i][1]) <> 1 then
      raise exception 's1933: part % of security.uniscout_stage_v1 was not found once', i;
    end if;
    v_def := replace(v_def, v_parts[i][1], v_parts[i][2]);
  end loop;
  execute v_def;
end $$;

create or replace function security.mapping_qualify_pages_v2(p_provider uuid, p_version integer)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_pat text; v_q text; v_max int := security.pipeline_num_v1('mapping.qualify_pages_max', 300)::int; v_pages jsonb; v_n int; v_probe uuid[];
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if not exists (select 1 from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider and v.version = p_version) then
    raise exception 'INVALID_INPUT: no such mapping version' using errcode = '22023';
  end if;
  select nullif(v.mapping->>'url_pattern', ''), nullif(v.mapping->'page_view'->>'query', '') into v_pat, v_q
    from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider and v.version = p_version;
  v_pat := replace(v_pat, '{year}', security.d74_reporting_year_v1()::text);  -- s1767 (defect 16): {year} is the reporting year, as at runtime
  -- CF-247 s1933 (part H step 3): the probe pages of the university's latest passed UniScout profile that passed their vet come first
  select array_agg((x->>'evidence_id')::uuid) into v_probe
    from (select u.profile from pipeline.university_profiles u where u.provider_id = p_provider and u.state = 'passed' order by u.version desc limit 1) u
    cross join lateral jsonb_array_elements(case when jsonb_typeof(u.profile->'probe'->'pages') = 'array' then u.profile->'probe'->'pages' else '[]'::jsonb end) x
   where (x->>'passed')::boolean is true and coalesce(x->>'evidence_id', '') ~ '^[0-9a-f-]{36}$';
  -- the latest stored HTML capture of each address that fits the version's course-page pattern (and its view query), on the provider's hosts;
  -- CF-247 s1925: with no url_pattern, the latest capture of each of the provider's own course pages; the freshest captures come first
  select coalesce(jsonb_agg(z.id order by (z.id = any(coalesce(v_probe, '{}'::uuid[]))) desc, z.captured_at desc nulls last, z.u), '[]'::jsonb), count(*) into v_pages, v_n from (
    select y.* from (
      select distinct on (lower(regexp_replace(e.source_url, '#.*$', ''))) e.id, lower(regexp_replace(e.source_url, '#.*$', '')) u, e.captured_at
        from (select p_provider id union all select c.id from catalogue.courses c where c.provider_id = p_provider) ents
        join pipeline.evidence_artifacts e on e.entity_id = ents.id  -- the provider's own captures and its courses' pages
       where e.storage_path is not null and e.mime_type = 'text/html' and e.content_hash ~ '^[0-9a-f]{64}$'
         and (case when v_pat is null then ents.id <> p_provider else e.source_url ~* v_pat end)
         and (v_q is null or position(lower(v_q) in lower(e.source_url)) > 0)
         and exists (select 1 from unnest(security.provider_hosts_v1(p_provider)) h
                      where lower(substring(e.source_url from '^https?://([^/?#:]+)')) = h or lower(substring(e.source_url from '^https?://([^/?#:]+)')) like '%.' || h)
       order by lower(regexp_replace(e.source_url, '#.*$', '')), (e.id = any(coalesce(v_probe, '{}'::uuid[]))) desc, e.captured_at desc nulls last, e.created_at desc) y
     order by (y.id = any(coalesce(v_probe, '{}'::uuid[]))) desc, y.captured_at desc nulls last, y.u
     limit v_max) z;
  return jsonb_build_object('provider_id', p_provider, 'version', p_version, 'url_pattern', v_pat, 'view_query', v_q, 'pages', v_pages, 'count', v_n, 'max', v_max,
                            'baseline', 'sample_only', 'order', 'probe_pages_then_freshest', 'probe_pages', coalesce(cardinality(v_probe), 0));
end $function$;

create or replace function security.uniscout_verdict_v1(p_provider uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $function$
  -- CF-247 s1933 (part H step 4): one verdict for the recipe (the latest UniScout profile) and the mapping (a version with a fee or intake block
  -- qualified on the confirmed reader build after that profile finished)
  with p as (select u.id, u.state, u.finished_at from pipeline.university_profiles u where u.provider_id = p_provider order by u.version desc limit 1),
       b as (select c.build from pipeline.reader_build_confirmations c where c.superseded_at is null order by c.confirmed_at desc limit 1),
       m as (select v.version, v.qualified_at from pipeline.uni_adapter_mapping_versions v, p, b
              where v.provider_id = p_provider and v.state in ('qualified', 'active') and v.qualified_at >= p.finished_at
                and v.qualification->>'reader_build' = b.build
                and (coalesce(security.workflow_requalify_block_v1(v.mapping, 'fees'), 'null'::jsonb) <> 'null'::jsonb
                     or coalesce(security.workflow_requalify_block_v1(v.mapping, 'intakes'), 'null'::jsonb) <> 'null'::jsonb)
              order by v.version desc limit 1)
  select jsonb_build_object(
    'passed', coalesce((select p.state = 'passed' and p.finished_at >= now() - make_interval(days => security.pipeline_num_v1('uniscout.profile_max_age_days', 30)::int) from p), false)
              and exists (select 1 from m),
    'profile', (select jsonb_build_object('id', p.id, 'state', p.state, 'finished_at', p.finished_at) from p),
    'mapping', (select jsonb_build_object('version', m.version, 'qualified_at', m.qualified_at) from m),
    'build', (select b.build from b))
$function$;
revoke all on function security.uniscout_verdict_v1(uuid) from public, anon, authenticated;

create or replace function security.uniscout_gate_v1(p_provider uuid)
returns text
language sql
stable
security definer
set search_path to ''
as $function$
  select case
    when security.pipeline_num_v1('uniscout.required', 1) < 1 then null
    when exists (select 1 from pipeline.mapping_module_state s where s.provider_id = p_provider and s.active_version is not null)
         and security.pipeline_num_v1('uniscout.required_with_active_mapping', 0) < 1 then null
    when (select u.state = 'passed' and u.finished_at >= now() - make_interval(days => security.pipeline_num_v1('uniscout.profile_max_age_days', 30)::int)
            from pipeline.university_profiles u where u.provider_id = p_provider order by u.version desc limit 1) then
      -- CF-247 s1933 (part H step 4): with no active module, one verdict for the recipe and the mapping releases the university
      case when security.pipeline_num_v1('uniscout.verdict_required', 1) < 1 or (security.uniscout_verdict_v1(p_provider)->>'passed')::boolean then null
           else 'UNISCOUT_VERDICT_PENDING' end
    else 'UNISCOUT_PROBE_NOT_PASSED' end
$function$;
