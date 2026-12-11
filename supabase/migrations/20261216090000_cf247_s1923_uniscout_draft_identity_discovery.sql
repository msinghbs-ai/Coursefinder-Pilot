-- CF-247 s1923: UniScout drafts carry the identity rule and discovery method its probe proved, so they pass the mapping check (extends s1921).
-- Under the approvals by name of the Platform Admin, 11 Dec 2026 22:56 (item 2) and 23:06/23:07, as COORD-S1 answered on 12 Dec 04:55:
-- "UniScout fills identity.rule cricos_on_page (only when its probe matched every probe page on the course's own CRICOS ...) and discovery.method map
-- (from its own site maps)". GOLD2 order kept. Generic engine work, no catalogue value.
--
-- Measured 05:05 AEDT 12 Dec: 16 UniScout drafts saved since 04:00 fail the mapping check on discovery.method and identity.rule.
-- Change: (1) each probe page records which own code it matched (security.uniscout_own_code_kind_v1: 'cricos' first, else 'course_code');
-- (2) a draft from a proven candidate view gets identity.rule cricos_on_page when every probe page matched on the course's own CRICOS (a match on the
-- university's own course code gives no identity rule here: that rule needs a code pattern a person writes; it is never a title rule), and
-- discovery.method map (UniScout found the pages through its own site maps); existing values in the mapping are kept; (3) the drafts already saved
-- from proven candidates get a new draft version with these two, from their probe pages' stored text. Draft only: qualification and activation stay
-- separate steps (COORD-S1 activates).
-- Replaces: UniScout drafts that cannot pass the mapping check
-- Retires: nothing
-- G1: no job. G2: no new value. G3: no consumer object. Nothing dropped or deleted.

create or replace function security.uniscout_own_code_kind_v1(p_course uuid, p_text text)
returns text
language sql
stable
security definer
set search_path = pg_catalog, public
as $function$
  -- CF-247 s1923: which own code of the course the page text prints, in GOLD2 order: 'cricos', else 'course_code', else null
  select case
    when exists (select 1 from catalogue.course_registrations cr where cr.course_id = p_course and lower(cr.scheme) = 'cricos'
                   and length(btrim(cr.registration_code)) >= 4 and btrim(cr.registration_code) ~ '^[A-Za-z0-9]+$'  -- fixed: a code shorter than 4 characters proves nothing
                   and coalesce(p_text, '') ~* ('\m' || btrim(cr.registration_code) || '\M')) then 'cricos'
    when exists (select 1 from catalogue.courses c where c.id = p_course
                   and length(btrim(coalesce(c.course_code, ''))) >= 4 and btrim(c.course_code) ~ '^[A-Za-z0-9]+$'
                   and coalesce(p_text, '') ~* ('\m' || btrim(c.course_code) || '\M')) then 'course_code'
  end
$function$;
revoke all on function security.uniscout_own_code_kind_v1(uuid, text) from public, anon, authenticated;

do $$
declare v_def text; v_n integer; i integer; a text[]; b text[]; r record; v_kinds text[]; v_map jsonb; v_d jsonb;
begin
  if (select md5(prosrc) from pg_proc where proname = 'uniscout_stage_v1' and pronamespace = 'security'::regnamespace) <> 'bb5c61f20128d5ffe7a7f1efab90aec7' then
    raise exception 's1923: security.uniscout_stage_v1 is not the expected live body (CF-247 s1922)';
  end if;
  a := array[
    E'''missing_sections'', v_missing, ''passed'', v_ok));',
    E'        || case when v_cand is not null then jsonb_build_object(''page_view'', v_cand || jsonb_build_object(''marker'', v_marker)) else ''{}''::jsonb end\n',
    E'coalesce(v_mapping->''discovery'', ''{}''::jsonb) || jsonb_build_object(''include_paths'''];
  b := array[
    E'''missing_sections'', v_missing, ''passed'', v_ok,\n'
    || E'                     ''own_code'', case when v_cand is not null and v_text is not null then security.uniscout_own_code_kind_v1((s->>''course_id'')::uuid, v_text) end));  -- CF-247 s1923',
    E'        || case when v_cand is not null then jsonb_build_object(''page_view'', v_cand || jsonb_build_object(''marker'', v_marker)) else ''{}''::jsonb end\n'
    || E'        -- CF-247 s1923: identity.rule cricos_on_page only when every probe page matched on the course''s own CRICOS\n'
    || E'        || case when v_cand is not null and coalesce(v_mapping #>> ''{identity,rule}'', '''') = '''' and jsonb_array_length(v_results) > 0\n'
    || E'                     and not exists (select 1 from jsonb_array_elements(v_results) x where x->>''own_code'' is distinct from ''cricos'')\n'
    || E'                then jsonb_build_object(''identity'', coalesce(v_mapping->''identity'', ''{}''::jsonb) || jsonb_build_object(''rule'', ''cricos_on_page'')) else ''{}''::jsonb end\n',
    E'coalesce(v_mapping->''discovery'', case when v_cand is not null then jsonb_build_object(''method'', ''map'') else ''{}''::jsonb end)'
    || E' || jsonb_build_object(''include_paths'''];
  v_def := pg_get_functiondef((select oid from pg_proc where proname = 'uniscout_stage_v1' and pronamespace = 'security'::regnamespace));
  for i in 1 .. array_length(a, 1) loop
    v_n := (length(v_def) - length(replace(v_def, a[i], ''))) / length(a[i]);
    if v_n <> 1 then raise exception 's1923: edit % found % time(s)', i, v_n; end if;
    v_def := replace(v_def, a[i], b[i]);
  end loop;
  execute v_def;
  if position('CF-247 s1923' in (select prosrc from pg_proc where proname = 'uniscout_stage_v1' and pronamespace = 'security'::regnamespace)) = 0 then
    raise exception 's1923: the edit did not take';
  end if;

  -- drafts already saved from proven candidate views get a new draft version with the identity rule and discovery method their probe proved
  for r in select u.* from pipeline.university_profiles u
            where u.state = 'passed' and u.profile #>> '{international_view,proven_by}' = 'uniscout_probe' and u.profile ? 'drafted_mapping' loop
    select array_agg(security.uniscout_own_code_kind_v1((pg->>'course_id')::uuid,
             (select t.output->>'text' from pipeline.evidence_artifacts ea
                join pipeline.reader_job_results t on t.evidence_id = ea.id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 is not distinct from ea.content_hash
               where ea.id = (pg->>'evidence_id')::uuid order by t.recorded_at desc limit 1)))
      into v_kinds from jsonb_array_elements(r.profile #> '{probe,pages}') pg;
    select x.mapping into v_map from pipeline.uni_adapter_mapping_versions x
     where x.provider_id = r.provider_id and x.version = (r.profile #>> '{drafted_mapping,version}')::int;
    continue when v_map is null;
    v_map := v_map
      || case when coalesce(v_map #>> '{identity,rule}', '') = '' and coalesce(cardinality(v_kinds), 0) > 0 and 'cricos' = all (v_kinds)
              then jsonb_build_object('identity', coalesce(v_map->'identity', '{}'::jsonb) || jsonb_build_object('rule', 'cricos_on_page')) else '{}'::jsonb end
      || case when coalesce(v_map #>> '{discovery,method}', '') = ''
              then jsonb_build_object('discovery', coalesce(v_map->'discovery', '{}'::jsonb) || jsonb_build_object('method', 'map')) else '{}'::jsonb end;
    begin
      v_d := security.uni_adapter_mapping_save_v1(r.provider_id, v_map, 'draft', jsonb_build_object('uniscout_profile', r.id),
               'workflow run ' || r.run_id || ' UniScout (CF-247 s1923): identity rule and discovery method the probe proved', 'uniscout:' || r.id || ':s1923');
      update pipeline.university_profiles set profile = profile || jsonb_build_object('drafted_mapping', v_d, 'probe_own_codes', to_jsonb(v_kinds)) where id = r.id;
    exception when others then
      update pipeline.university_profiles set profile = profile || jsonb_build_object('draft_refused', left(sqlerrm, 300)) where id = r.id;
    end;
  end loop;
end
$$;
