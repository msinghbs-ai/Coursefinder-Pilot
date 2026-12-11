-- CF-247 s1935 (UniScout-Vet, plan item E1, review C1; inside the Platform Admin's approval by name 12 Dec 2026 09:22 of UniScout-Vet steps 1 to 4).
-- Replaces: the university-wide UniScout verdict of s1933 and the all-or-nothing probe (a section missing on one probe page failed the university)
-- Retires: nothing
--
-- 1. A probe page passes on its whole-page checks only: stored, page text, the view marker, the course's own code (candidate views) and the at-scale
--    vet. A field section missing on a page is that FIELD's outcome, not the page's: the profile records per field (profile.probe.fields) passed or
--    SECTION_MISSING. The profile passes when every probe page passes its whole-page checks and at least one expected field is present on every
--    probe page (or no sections are expected).
-- 2. Every probe exception names its fault: capture (no stored copy, no page text, the vet), view (marker or own code) or source (a section the page
--    does not print).
-- 3. security.uniscout_verdict_v1 answers per field: a field passes when the profile passed, that field passed on the probe, and a mapping version
--    holding that field's block was qualified on the confirmed reader build after the profile. The university passes when any field passes;
--    security.uniscout_gate_v1 (unchanged) opens on that. A profile written before this change, with no per-field record, counts every expected
--    field as passed (it passed them all). security.uniscout_field_verdict_v1(provider, field) gives one field's answer.
-- No university, course, URL, word list, pattern, amount, date or period in code. No d74_ function: the D74 build key does not move.

do $$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.uniscout_stage_v1'::regproc) <> '207e4504690145760ffc6c97dcd0995b' then
    raise exception 's1935: security.uniscout_stage_v1 is not the version this change was written against'; end if;
end $$;

do $$
declare v_def text; v_parts text[][] := array[
  -- 1. the page passes on its whole-page checks; a missing section is that field's outcome
  array[$o$v_text ~* v_marker and jsonb_array_length(v_missing) = 0
                   and (v_cand is null$o$,
        $n$v_text ~* v_marker  -- CF-247 s1935: a missing section is that field's outcome, not the page's
                   and (v_cand is null$n$],
  array[$o$when jsonb_array_length(v_missing) = 0 and security.uniscout_probe_vet_v1($o$,
        $n$when security.uniscout_probe_vet_v1($n$],
  -- 2. every exception names its fault
  array[$o$v_exc := v_exc || jsonb_build_array(jsonb_build_object('course_id', s->'course_id', 'url', coalesce(s->>'view_url', s->>'url'),$o$,
        $n$v_exc := v_exc || jsonb_build_array(jsonb_build_object('course_id', s->'course_id', 'url', coalesce(s->>'view_url', s->>'url'),
                   'fault', case when s->>'evidence_id' is null or v_text is null then 'capture'  -- CF-247 s1935
                                 when v_marker is null or not (v_text ~* v_marker)
                                      or (v_cand is not null and not security.uniscout_own_code_on_page_v1((s->>'course_id')::uuid, v_text)) then 'view'
                                 when security.uniscout_probe_vet_v1((s->>'course_id')::uuid, v_text, v_mapping, v_cand) is not null then 'capture'
                                 else 'source' end,$n$],
  -- the profile passes with at least one field present on every probe page; fields recorded
  array[$o$    update pipeline.university_profiles set state = case when v_all then 'passed' else 'failed' end, updated_at = now(), finished_at = now(),$o$,
        $n$    -- CF-247 s1935: at least one expected field must be present on every probe page (none expected: the whole-page checks decide)
    v_all := v_all and (jsonb_array_length(v_sections) = 0 or exists (
               select 1 from jsonb_array_elements_text(v_sections) z
                where position('=' in z) > 0
                  and not exists (select 1 from jsonb_array_elements(v_results) x where x->'missing_sections' ? split_part(z, '=', 1))));
    update pipeline.university_profiles set state = case when v_all then 'passed' else 'failed' end, updated_at = now(), finished_at = now(),$n$],
  array[$o$'probe', jsonb_build_object('pages', v_results, 'passed', v_all, 'marker', v_marker, 'sections', v_sections))$o$,
        $n$'probe', jsonb_build_object('pages', v_results, 'passed', v_all, 'marker', v_marker, 'sections', v_sections,
                                        'fields', coalesce((select jsonb_object_agg(split_part(z, '=', 1),  -- CF-247 s1935: per field
                                                             case when exists (select 1 from jsonb_array_elements(v_results) x where x->'missing_sections' ? split_part(z, '=', 1))
                                                                  then 'SECTION_MISSING' else 'passed' end)
                                                             from jsonb_array_elements_text(v_sections) z where position('=' in z) > 0), '{}'::jsonb)))$n$]];
  i int;
begin
  v_def := pg_get_functiondef('security.uniscout_stage_v1'::regproc);
  for i in 1 .. array_length(v_parts, 1) loop
    if (length(v_def) - length(replace(v_def, v_parts[i][1], ''))) / length(v_parts[i][1]) <> 1 then
      raise exception 's1935: part % of security.uniscout_stage_v1 was not found once', i;
    end if;
    v_def := replace(v_def, v_parts[i][1], v_parts[i][2]);
  end loop;
  execute v_def;
end $$;

create or replace function security.uniscout_verdict_v1(p_provider uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $function$
  -- CF-247 s1935 (review C1): one verdict per field. A field passes when the latest profile passed (and is fresh), the field passed on the probe
  -- (a profile with no per-field record passed every field), and a version holding that field's block was qualified on the confirmed reader build
  -- after the profile. The university passes when any field passes.
  with p as (select u.id, u.state, u.finished_at, u.profile #> '{probe,fields}' f from pipeline.university_profiles u
              where u.provider_id = p_provider order by u.version desc limit 1),
       b as (select c.build from pipeline.reader_build_confirmations c where c.superseded_at is null order by c.confirmed_at desc limit 1),
       ok as (select coalesce((select p.state = 'passed' and p.finished_at >= now() - make_interval(days => security.pipeline_num_v1('uniscout.profile_max_age_days', 30)::int) from p), false) v),
       fl as (select m.module field from pipeline.module_registry m where m.state = 'active' and m.module in ('fees', 'intakes', 'english')),
       per as (
         select fl.field,
                coalesce((select case when jsonb_typeof(p.f) = 'object' and p.f ? fl.field then p.f->>fl.field = 'passed' else true end from p), false) probe_ok,
                (select v.version from pipeline.uni_adapter_mapping_versions v, p, b
                  where v.provider_id = p_provider and v.state in ('qualified', 'active') and v.qualified_at >= p.finished_at
                    and v.qualification->>'reader_build' = b.build
                    and coalesce(security.workflow_requalify_block_v1(v.mapping, fl.field), 'null'::jsonb) not in ('null'::jsonb, '{}'::jsonb, '[]'::jsonb, '""'::jsonb)
                  order by v.version desc limit 1) version
           from fl)
  select jsonb_build_object(
    'passed', (select ok.v from ok) and exists (select 1 from per where per.probe_ok and per.version is not null),
    'fields', coalesce((select jsonb_object_agg(per.field, jsonb_build_object('passed', (select ok.v from ok) and per.probe_ok and per.version is not null,
                                                                               'probe', per.probe_ok, 'mapping_version', per.version)) from per), '{}'::jsonb),
    'profile', (select jsonb_build_object('id', p.id, 'state', p.state, 'finished_at', p.finished_at) from p),
    'build', (select b.build from b))
$function$;
revoke all on function security.uniscout_verdict_v1(uuid) from public, anon, authenticated;

create or replace function security.uniscout_field_verdict_v1(p_provider uuid, p_field text)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $function$
  -- CF-247 s1935: one field's verdict (fees, intakes or english)
  select coalesce((security.uniscout_verdict_v1(p_provider) #>> array['fields', p_field, 'passed'])::boolean, false)
$function$;
revoke all on function security.uniscout_field_verdict_v1(uuid, text) from public, anon, authenticated;
