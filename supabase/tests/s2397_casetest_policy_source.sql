-- CF-247 s2397 CaseTest-PolicySource, rolled back. Universities, settings, pages and jobs are picked at run time; nothing is named here.
--   (1) English settings that take the score from a policy page, in two countries: the course page's case is proved from the setting's own sentence; with another expected score, or with the sentence changed, it is refused by name; a course that no rule names gets no score;
--   (2) own pages that are no course's page count as the page that must stay empty, in two countries; a page of a course never does by this way; a page on which the reader read a value fails;
--   (3) the two helpers are closed to signed-in users, and no case or setting of today changes its verdict.
-- A missing prerequisite fails the test (test setup). Ends with CF-DBTEST-PASSED. All rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare x record; c record; v jsonb; w jsonb; b jsonb; v_exp jsonb; v_pos text[] := '{}'; v_neg text[] := '{}'; n_pos int := 0; n_neg int := 0; v_why jsonb := '{}'::jsonb; v_m jsonb; v_n int; v_bad int := 0; v_ev uuid; v_un int; n_un int := 0; v_any jsonb; v_map record; v_new text; n_fresh int := 0;
begin
  -- (1)
  for x in
    select distinct on (m.provider_id) m.provider_id, m.version, k.iso_alpha2::text cc, m.mapping->'english' en, j.id job
      from pipeline.uni_adapter_mapping_versions m join catalogue.providers p on p.id = m.provider_id and p.lifecycle_status = 'active' join ref.countries k on k.id = p.country_id
      join pipeline.reader_job_manifests f on exists (select 1 from jsonb_array_elements(case when jsonb_typeof(f.mappings) = 'array' then f.mappings else '[]'::jsonb end) q
                                                       where q->>'provider_id' = m.provider_id::text and q->>'mapping_version' = m.version::text)
      join pipeline.reader_jobs j on j.id = f.job_id and j.route = 'fields_v1' and j.state = 'done' and j.created_at > now() - interval '5 days'
     where m.mapping->'english'->>'contract' = 'english_policy_v1'
       and not exists (select 1 from jsonb_array_elements(case when jsonb_typeof(m.mapping->'english'->'evidence') = 'array' then m.mapping->'english'->'evidence' else '[{}]'::jsonb end) q where not q ? 'year')  -- settings that state the policy's year
     order by m.provider_id, m.version desc, j.created_at desc limit 40
  loop
    exit when n_pos >= 16 and cardinality(v_pos) >= 3;
    v_n := 0; v_un := 0;
    -- a setting whose policy copy names no university in its record is refused (and by the writer too); here it is tried again on the newest copy of the same address, as its next draft must name it
    select m.mapping::text txt into v_map from pipeline.uni_adapter_mapping_versions m where m.provider_id = x.provider_id and m.version = x.version;
    v_new := v_map.txt;
    for c in select o.id old_id, o.content_hash old_sha, z.id new_id, z.content_hash new_sha from jsonb_array_elements(case when jsonb_typeof(x.en->'evidence') = 'array' then x.en->'evidence' else '[]'::jsonb end) q
                join pipeline.evidence_artifacts o on o.id = case when pg_input_is_valid(q->>'id', 'uuid') then (q->>'id')::uuid end and pipeline.evidence_provider_v1(o.entity_id, o.metadata, o.id) is null
                join lateral (with u as materialized (select a.* from pipeline.evidence_artifacts a where a.source_url = o.source_url and a.captured_at > o.captured_at)
                              select a.id, a.content_hash from u a where pipeline.evidence_provider_v1(a.entity_id, a.metadata, a.id) = x.provider_id order by a.captured_at desc limit 1) z on true loop
      v_new := replace(replace(v_new, c.old_id::text, c.new_id::text), c.old_sha, c.new_sha);
    end loop;
    if v_new <> v_map.txt then
      insert into pipeline.uni_adapter_mapping_versions select (jsonb_populate_record(null::pipeline.uni_adapter_mapping_versions, to_jsonb(m) || jsonb_build_object('version', 900000 + x.version, 'state', 'draft', 'mapping', v_new::jsonb))).*
        from pipeline.uni_adapter_mapping_versions m where m.provider_id = x.provider_id and m.version = x.version;
      x.version := 900000 + x.version; x.en := v_new::jsonb->'english'; n_fresh := n_fresh + 1;
    end if;
    select jsonb_build_object('overall', l.value->'IELTS'->'overall', 'minimum_band', coalesce(l.value->'IELTS'->'min_each', l.value->'IELTS'->'overall')) into v_any from jsonb_each(x.en->'levels') l
     where jsonb_typeof(l.value->'IELTS'->'overall') = 'number' order by l.key limit 1;
    for c in select r.evidence_id, g.course_id from pipeline.reader_job_item_results r join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound' and g.provider_id = x.provider_id
              where r.job_id = x.job and r.status = 'ok' and r.output->'ielts' = 'null'::jsonb order by r.evidence_id limit 40 loop
      exit when v_n >= 4;
      v := security.english_policy_rule_v1(x.en, c.course_id);
      if v ? 'reason' then  -- a course that the policy leaves out, or that no rule names, gets no score from it, whatever score of the policy the case claims
        if v_un < 2 and v_any is not null then
          perform security.mapping_qualify_case_set_v1(x.provider_id, x.version, 'english', c.evidence_id, v_any, false, 's2397 database test');
          w := security.mapping_case_verdict_v1(x.provider_id, x.version, 'english', x.job, c.evidence_id);
          if w ? 'policy_proof' then raise exception '(1) a course no rule names gets a score: %', w; end if;
          continue when (w->>'matched')::boolean;  -- its own page prints that very score: proved there, as before, never by the policy
          v_un := v_un + 1; if w->>'why' like '%' || (v->>'reason') || '%' then n_un := n_un + 1; end if;
        end if;
        continue;
      end if;
      b := x.en->'levels'->(v->>'level')->'IELTS'; continue when jsonb_typeof(b) is distinct from 'object';
      b := security.engine_english_bands_v1(jsonb_build_object('test', 'IELTS', 'overall', b->'overall', 'min_each', b->'min_each', 'bands', coalesce(b->'bands', '{}'::jsonb)));
      continue when b is null or (select count(*) from jsonb_object_keys(b->'bands')) <> 4;
      v_exp := jsonb_build_object('overall', b->'overall', 'minimum_band', (select min(z.value::text::numeric) from jsonb_each(b->'bands') z), 'components', b->'bands');
      perform security.mapping_qualify_case_set_v1(x.provider_id, x.version, 'english', c.evidence_id, v_exp, false, 's2397 database test');
      w := security.mapping_case_verdict_v1(x.provider_id, x.version, 'english', x.job, c.evidence_id);
      continue when (w->>'matched')::boolean and not w ? 'policy_proof';  -- its own page prints the score: proved there, as before
      if (w->>'matched')::boolean then
        if w #>> '{policy_proof,course_id}' is distinct from c.course_id::text then raise exception '(1) the proof names another course: %', w; end if;
        v_n := v_n + 1; n_pos := n_pos + 1; if not x.cc = any (v_pos) then v_pos := v_pos || x.cc; end if;
        perform security.mapping_qualify_case_set_v1(x.provider_id, x.version, 'english', c.evidence_id, jsonb_set(v_exp, '{overall}', to_jsonb((v_exp->>'overall')::numeric + 0.5)), false, 's2397 database test');
        if (security.mapping_case_verdict_v1(x.provider_id, x.version, 'english', x.job, c.evidence_id)->>'matched')::boolean then raise exception '(1) another score is proved'; end if;
        -- the same setting with a sentence that is not printed
        if v_n = 1 then
          insert into pipeline.uni_adapter_mapping_versions select (jsonb_populate_record(null::pipeline.uni_adapter_mapping_versions, to_jsonb(m) || jsonb_build_object('version', 999999, 'state', 'draft',
                   'mapping', jsonb_set(m.mapping, array['english', 'levels', v->>'level', 'IELTS', 'quote'], jsonb_build_array('a sentence that no page prints, ' || (v_exp->>'overall') || ' and ' || (v_exp->>'minimum_band')))))).*
            from pipeline.uni_adapter_mapping_versions m where m.provider_id = x.provider_id and m.version = x.version;
          v_m := security.case_english_policy_proof_v1(x.provider_id, 999999, c.evidence_id, v_exp);
          if v_m->'ok' is distinct from 'false'::jsonb then raise exception '(1) proved without its sentence: %', v_m; end if;
          delete from pipeline.uni_adapter_mapping_versions m where m.provider_id = x.provider_id and m.version = 999999;
        end if;
      else v_n := v_n + 1; v_why := jsonb_set(v_why, array[x.cc || ': ' || (w->>'why')], to_jsonb(coalesce((v_why->>(x.cc || ': ' || (w->>'why')))::int, 0) + 1)); end if;
    end loop;
  end loop;
  if cardinality(v_pos) < 2 then raise exception '(1) proved in %, % cases; refusals %', v_pos, n_pos, v_why; end if;

  if n_un = 0 then raise exception '(1) no course without a rule was tried'; end if;

  -- (2)
  for x in
    with cc0 as materialized (
      select r.evidence_id, r.job_id, r.recorded_at, e.entity_id, e.metadata, e.source_url, f.mappings, jsonb_array_length(case when jsonb_typeof(r.output->'intakes') = 'array' then r.output->'intakes' else '[]'::jsonb end) n
        from pipeline.reader_jobs j join pipeline.reader_job_item_results r on r.job_id = j.id and r.status = 'ok' join pipeline.evidence_artifacts e on e.id = r.evidence_id join pipeline.reader_job_manifests f on f.job_id = r.job_id
       where j.route = 'fields_v1' and j.state = 'done' and j.created_at > now() - interval '5 days' and not exists (select 1 from pipeline.coverage_course_pages g where g.evidence_id = r.evidence_id) limit 4000),
    d as materialized (select distinct on (cc0.evidence_id) cc0.*, pipeline.evidence_provider_v1(cc0.entity_id, cc0.metadata, cc0.evidence_id) provider_id from cc0 order by cc0.evidence_id, cc0.recorded_at desc),
    k as (select d.evidence_id, d.job_id, d.provider_id, d.n, k.iso_alpha2::text cc, (select min(m.version) from jsonb_array_elements(case when jsonb_typeof(d.mappings) = 'array' then d.mappings else '[]'::jsonb end) q
                 join pipeline.uni_adapter_mapping_versions m on m.provider_id = d.provider_id and q->>'provider_id' = d.provider_id::text and q->>'mapping_version' = m.version::text) version
            from d join catalogue.providers p on p.id = d.provider_id and p.lifecycle_status = 'active' join ref.countries k on k.id = p.country_id
           where not exists (select 1 from pipeline.coverage_course_pages g where g.provider_id = d.provider_id and g.url = d.source_url))
    select z.* from (select k.*, row_number() over (partition by k.cc order by k.n, k.evidence_id) rn from k where k.version is not null) z where z.rn <= 120 order by z.rn, z.cc
  loop
    exit when n_neg >= 4 and cardinality(v_neg) >= 2;
    continue when not security.case_empty_page_in_scope_v1(x.provider_id, 'intakes', x.evidence_id);
    perform security.mapping_qualify_case_set_v1(x.provider_id, x.version, 'intakes', x.evidence_id, null, true, 's2397 database test');
    w := security.mapping_case_verdict_v1(x.provider_id, x.version, 'intakes', x.job_id, x.evidence_id);
    if (w->>'matched')::boolean is distinct from (x.n = 0) then raise exception '(2) a page with % starts read answers %', x.n, w; end if;
    if x.n = 0 then n_neg := n_neg + 1; if not x.cc = any (v_neg) then v_neg := v_neg || x.cc; end if; else v_bad := v_bad + 1; end if;
  end loop;
  if n_neg = 0 then raise exception 'test setup: no own page without a course in the jobs of these days'; end if;
  select g.evidence_id into v_ev from pipeline.coverage_course_pages g where g.status = 'bound' and g.evidence_id is not null and g.provider_id is not null limit 1;
  if security.case_empty_page_in_scope_v1((select g.provider_id from pipeline.coverage_course_pages g where g.evidence_id = v_ev limit 1), 'intakes', v_ev) then raise exception '(2) a course''s page counts as no course''s page'; end if;

  -- (3)
  if has_function_privilege('authenticated', 'security.case_empty_page_in_scope_v1(uuid,text,uuid)', 'execute') or has_function_privilege('authenticated', 'security.case_english_policy_proof_v1(uuid,integer,uuid,jsonb)', 'execute') then raise exception '(3) open to a signed-in user'; end if;
  raise exception 'CF-DBTEST-PASSED s2397: % cases proved from the policy sentence in %, refused %; % settings on a fresh copy; % courses without a rule get none; % own pages without a course stay empty in %, % with a start read fail', n_pos, v_pos, v_why, n_fresh, n_un, n_neg, v_neg, v_bad;
end $t$;
