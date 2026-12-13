-- CF-247 s1921: UniScout probes a candidate international view for a university with no declared view, and drafts it when it is proven
-- (extends s1901). Under the approvals by name of the Platform Admin, 11 Dec 2026 22:56 (item 2: "run UniScout on its own for any university
-- without a proven view") and 23:06/23:07, as COORD-S1 set out on 12 Dec 03:30. Generic engine work: the candidates and the marker are settings.
--
-- Measured 03:50 AEDT 12 Dec: all 79 UniScout profiles of the last 3 hours failed, 78 with NO_DECLARED_VIEW: the 1,150 universities behind the
-- UniScout gate have no mapping page_view, and UniScout only confirmed a view a mapping already declared. On their stored course pages (995 with
-- page text at 102 of these universities) the word "international" is printed on 945 and the course's own CRICOS code on 489; both on 455 pages at
-- 29 universities. So the plain course page passes the check for many of them, and the own-code test is the one that discriminates.
-- Change, in security.uniscout_stage_v1:
--   1. With no declared page_view, UniScout takes the first candidate of uniscout.view_candidates (default: the plain course page) that has not
--      already failed a profile of this university inside uniscout.profile_max_age_days; with none left, NO_DECLARED_VIEW as before.
--   2. The probe captures uniscout.probe_pages linked course pages through that candidate (own host only).
--   3. A probe page passes when its page text prints the marker (uniscout.default_marker) and every expected section, AND the course's own CRICOS
--      code or own course code (OWN_CODE_NOT_ON_PAGE otherwise). All probe pages must pass.
--   4. A passing profile records the candidate as its international view (proven_by uniscout_probe) and drafts it into a mapping (DRAFT ONLY:
--      qualification and activation stay separate gates); a refused draft is recorded on the profile, not raised.
-- Site-map waiting is unchanged: UniScout already waits while pipeline.university_site_maps rows are starting or running (the profile's own copy of
-- the map state is the state at request time, so it reads "starting").
-- Replaces: NO_DECLARED_VIEW for every university without a mapping view
-- Retires: nothing
-- G1: no job. G2: uniscout.view_candidates, uniscout.default_marker. G3: no consumer object. Nothing dropped or deleted.

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values ('pipeline', 'uniscout.view_candidates', 'UniScout: candidate international views (no declared view)',
        'Page views UniScout probes, in order, for a university with no declared view: {"type":"none"} is the plain course page; {"type":"query","query":"?a=b"} adds a query. One candidate per run; a candidate that failed is skipped next time.',
        'list', '[{"type":"none"}]'::jsonb, null, null, null, 'UniScout', 'security.uniscout_stage_v1, security.uniscout_view_candidate_v1', 3940, 'CF-247 s1921 (COORD-S1 12 Dec 03:30)'),
       ('pipeline', 'uniscout.default_marker', 'UniScout: international marker for a candidate view',
        'Regular expression a probed candidate page must print (with the expected sections and the course''s own CRICOS or course code) for the candidate to pass.',
        'text', to_jsonb('\minternational\M'::text), null, null, null, 'UniScout', 'security.uniscout_stage_v1', 3941, 'CF-247 s1921 (COORD-S1 12 Dec 03:30)')
on conflict do nothing;

create or replace function security.uniscout_view_candidate_v1(p_provider uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $function$
  -- CF-247 s1921: the first candidate view (uniscout.view_candidates) that the capture route can build, is a plain-page or query view, and has not
  -- failed a UniScout profile of this university inside uniscout.profile_max_age_days
  select c.v from jsonb_array_elements(case when jsonb_typeof(security.toolset_setting('pipeline', 'uniscout.view_candidates')) = 'array'
                                            then security.toolset_setting('pipeline', 'uniscout.view_candidates') else '[]'::jsonb end) with ordinality c(v, o)
   where jsonb_typeof(c.v) = 'object' and c.v->>'type' in ('none', 'query') and security.page_view_buildable_v1(c.v)
     and not exists (select 1 from pipeline.university_profiles u
                      where u.provider_id = p_provider and u.state = 'failed' and u.profile #> '{probe,candidate}' = c.v
                        and u.created_at >= now() - make_interval(days => security.pipeline_num_v1('uniscout.profile_max_age_days', 30)::int))
   order by c.o limit 1
$function$;
revoke all on function security.uniscout_view_candidate_v1(uuid) from public, anon, authenticated;

create or replace function security.uniscout_candidate_url_v1(p_provider uuid, p_link text, p_cand jsonb)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $function$
-- CF-247 s1921: the address of a candidate view for one course link: the link itself (type none) or the link with the candidate's query; own host only
declare v_base text; v_url text; v_q text;
begin
  v_base := regexp_replace(split_part(btrim(coalesce(p_link, '')), '#', 1), '^https?://', 'https://', 'i');
  if v_base !~* '^https://[^/?#@[:space:]]+' or v_base ~ '[[:space:]]' or length(v_base) > 1000 then return null; end if;  -- fixed: the capture's own address limit
  if p_cand->>'type' = 'query' then
    v_q := btrim(ltrim(btrim(coalesce(p_cand->>'query', '')), '?'));
    if v_q = '' then return null; end if;
    v_base := case when position(lower(v_q) in lower(split_part(v_base, '?', 2))) > 0 then v_base
                   else v_base || case when position('?' in v_base) > 0 then '&' else '?' end || v_q end;
  elsif coalesce(p_cand->>'type', '') <> 'none' then
    return null;
  end if;
  v_url := 'https://' || lower(substring(v_base from '^https://([^/?#]+)')) || coalesce(substring(v_base from '^https://[^/?#]+([/?].*)$'), '/');
  if security.provider_page_host_v1(p_provider, v_url) is distinct from 'own' then return null; end if;
  return jsonb_build_object('url', v_url, 'type', p_cand->>'type', 'candidate', true);
end
$function$;
revoke all on function security.uniscout_candidate_url_v1(uuid, text, jsonb) from public, anon, authenticated;

create or replace function security.uniscout_own_code_on_page_v1(p_course uuid, p_text text)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $function$
  -- CF-247 s1921: the page text prints the course's own CRICOS code or its own course code (whole word, case ignored)
  select coalesce(p_text, '') <> '' and exists (
    select 1 from (select btrim(cr.registration_code) code from catalogue.course_registrations cr where cr.course_id = p_course and lower(cr.scheme) = 'cricos'
                   union select btrim(c.course_code) from catalogue.courses c where c.id = p_course) k
     where length(coalesce(k.code, '')) >= 4 and k.code ~ '^[A-Za-z0-9]+$'  -- fixed: a code shorter than 4 characters proves nothing
       and p_text ~* ('\m' || k.code || '\M'))
$function$;
revoke all on function security.uniscout_own_code_on_page_v1(uuid, text) from public, anon, authenticated;

do $$
declare v_def text; v_n integer; i integer;
  a text[]; b text[]; ex int[];
begin
  if (select md5(prosrc) from pg_proc where proname = 'uniscout_stage_v1' and pronamespace = 'security'::regnamespace) <> 'e09586d97c428800b53ba62f33a15a76' then
    raise exception 's1921: security.uniscout_stage_v1 is not the expected live body (CF-247 s1901)';
  end if;
  a := array[
    E'  v_n int; v_new jsonb;',
    E'    if v_mapping is null or jsonb_typeof(v_mapping->''page_view'') <> ''object'' then\n      v_exc := v_exc || jsonb_build_array(jsonb_build_object(''reason'', ''NO_DECLARED_VIEW''));\n    end if;\n',
    E'        v_view := security.declared_view_url_v1(r.provider_id, s->>''url'', v_year);\n',
    E'jsonb_build_object(''sample'', v_sample, ''probe'', jsonb_build_object(''pages'', v_pages))',
    E'    v_marker := nullif(btrim(coalesce(v_mapping #>> ''{page_view,marker}'', '''')), '''');\n',
    E'and v_text ~* v_marker and jsonb_array_length(v_missing) = 0, false);',
    E'                                  else ''SECTIONS_MISSING: ''',
    E'''international_view'', coalesce(v_mapping->''page_view'', ''null''::jsonb),',
    E'    if v_all and v_mapping is not null then\n      v_new := v_mapping\n',
    E'      if (v_new - ''uniscout'') is distinct from (v_mapping - ''uniscout'') then\n',
    E'        update pipeline.university_profiles set profile = profile || jsonb_build_object(''drafted_mapping'', v_draft) where id = p.id;\n      end if;\n'];
  b := array[
    E'  v_cand jsonb;  -- CF-247 s1921\n  v_n int; v_new jsonb;',
    E'    -- CF-247 s1921: with no declared view, probe the first untried candidate view (uniscout.view_candidates)\n'
    || E'    if v_mapping is null or jsonb_typeof(v_mapping->''page_view'') <> ''object'' then\n'
    || E'      v_cand := security.uniscout_view_candidate_v1(r.provider_id);\n'
    || E'      if v_cand is null then\n'
    || E'        v_exc := v_exc || jsonb_build_array(jsonb_build_object(''reason'', ''NO_DECLARED_VIEW''));\n'
    || E'      end if;\n'
    || E'    end if;\n',
    E'        v_view := case when v_cand is null then security.declared_view_url_v1(r.provider_id, s->>''url'', v_year)\n'
    || E'                       else security.uniscout_candidate_url_v1(r.provider_id, s->>''url'', v_cand) end;  -- CF-247 s1921\n',
    E'jsonb_build_object(''sample'', v_sample, ''probe'', jsonb_build_object(''pages'', v_pages, ''candidate'', v_cand))',
    E'    v_cand := case when jsonb_typeof(p.profile #> ''{probe,candidate}'') = ''object'' then p.profile #> ''{probe,candidate}'' end;  -- CF-247 s1921\n'
    || E'    v_marker := nullif(btrim(coalesce(case when v_cand is not null then security.toolset_setting(''pipeline'', ''uniscout.default_marker'') #>> ''{}''\n'
    || E'                                           else v_mapping #>> ''{page_view,marker}'' end, '''')), '''');\n',
    E'and v_text ~* v_marker and jsonb_array_length(v_missing) = 0\n'
    || E'                   and (v_cand is null or security.uniscout_own_code_on_page_v1((s->>''course_id'')::uuid, v_text)), false);  -- CF-247 s1921',
    E'                                  when v_cand is not null and not security.uniscout_own_code_on_page_v1((s->>''course_id'')::uuid, v_text) then ''OWN_CODE_NOT_ON_PAGE''  -- CF-247 s1921\n'
    || E'                                  else ''SECTIONS_MISSING: ''',
    E'''international_view'', coalesce(case when v_cand is not null then v_cand || jsonb_build_object(''marker'', v_marker, ''proven_by'', ''uniscout_probe'') end,\n'
    || E'                                           v_mapping->''page_view'', ''null''::jsonb),  -- CF-247 s1921',
    E'    if v_all and (v_mapping is not null or v_cand is not null) then  -- CF-247 s1921: a proven candidate is drafted too\n'
    || E'      v_new := coalesce(v_mapping, ''{}''::jsonb)\n'
    || E'        || case when v_cand is not null then jsonb_build_object(''page_view'', v_cand || jsonb_build_object(''marker'', v_marker)) else ''{}''::jsonb end\n',
    E'      if (v_new - ''uniscout'') is distinct from (coalesce(v_mapping, ''{}''::jsonb) - ''uniscout'') then\n'
    || E'        begin  -- CF-247 s1921: a refused draft is recorded on the profile, not raised\n',
    E'        update pipeline.university_profiles set profile = profile || jsonb_build_object(''drafted_mapping'', v_draft) where id = p.id;\n'
    || E'        exception when others then\n'
    || E'          update pipeline.university_profiles set profile = profile || jsonb_build_object(''draft_refused'', left(sqlerrm, 300)) where id = p.id;\n'
    || E'        end;\n'
    || E'      end if;\n'];
  v_def := pg_get_functiondef((select oid from pg_proc where proname = 'uniscout_stage_v1' and pronamespace = 'security'::regnamespace));
  for i in 1 .. array_length(a, 1) loop
    v_n := (length(v_def) - length(replace(v_def, a[i], ''))) / length(a[i]);
    if v_n <> 1 then raise exception 's1921: edit % found % time(s)', i, v_n; end if;
    v_def := replace(v_def, a[i], b[i]);
  end loop;
  execute v_def;
  if position('CF-247 s1921' in (select prosrc from pg_proc where proname = 'uniscout_stage_v1' and pronamespace = 'security'::regnamespace)) = 0 then
    raise exception 's1921: the edit did not take';
  end if;
end
$$;
