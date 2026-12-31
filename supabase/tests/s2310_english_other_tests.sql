-- Guards: CF-247 s2310 English-OtherTestsInContainer (COORD-S1 releases 488 section 5 (c) and 492 section 3). Run after its own migration, then rolled back.
-- University, job and pages are picked at run time: a university whose english.tests names a test besides IELTS, and its newest signed read that prints one.
--   (A) no other field is judged again: for universities read today, the fingerprints the new functions build are the ones their stored readings carry, field by field;
--   (B) the rules of the other tests, and their fingerprint, are there only where the university names another test;
--   (C) the container's rows, written here into the signed reading in the container's own form, give the database's rows one for one, also with a proved score;
--       without a clean comparison for the build the database reads, as today; with one, the container's rows are used and those pages are not proved again;
--       (the proofs of two pages of the job are compared, for the time limit; every page of the job carries the container's part);
--       a differing row, or a page the container could not judge, puts the database back;
--   (D) a score whose words stand on both sides of the name is read only while the rule is set, and only the English fingerprint moves;
--   (E) no one but the owner may call the new functions or read the new table; the new part belongs to the English module.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_year int := security.d74_reporting_year_v1(); v_say text[] := '{}'; v_prov uuid; v_job uuid; v_build text; v_n int; v_m int; v_pages uuid[]; v_pick uuid[]; v_ev uuid;
  s jsonb; s2 jsonb; r jsonb; x record; v_sha text; v_db text; v_ck text; v_cur jsonb; v_proof jsonb; v_same int := 0; v_old int := 0; v_txt text; v_at text := '';
begin
  -- the year the stored readings were asked for, so the test says the same on either side of New Year and whatever the setting is that day
  update pipeline.platform_toolset_settings set value = to_jsonb((select m.fee_year from pipeline.reader_jobs j join pipeline.reader_job_manifests m on m.job_id = j.id where j.route = 'fields_v1' and j.state = 'done' and j.items_done > 0 and j.finished_at > now() - interval '6 days'
      group by m.fee_year order by count(*) desc limit 1) - extract(year from (now() at time zone 'Australia/Melbourne'))::int) where toolset_key = 'pipeline' and key = 'd74.intake_reporting_year_ahead';  -- test only: rolled back
  v_year := security.d74_reporting_year_v1();
  -- (A) the newest job of each university read with an active mapping, never a draft; a field is compared only where its module's active version is the one it was read with
  for x in select z.*, r.shas from (
      select * from (
        select distinct on (q.value->>'provider_id') (q.value->>'provider_id')::uuid pid, (q.value->>'mapping_version')::int ver, j.id job, j.finished_at
          from pipeline.reader_jobs j join pipeline.reader_job_manifests m on m.job_id = j.id and jsonb_typeof(m.mappings) = 'array' and jsonb_array_length(m.mappings) = 1
          cross join lateral jsonb_array_elements(m.mappings) q
         where j.route = 'fields_v1' and j.state = 'done' and j.items_done > 0 and j.finished_at > now() - interval '6 days' and q.value->>'mapping_state' = 'active'
         order by q.value->>'provider_id', j.finished_at desc) n order by n.finished_at desc limit 12) z  -- fixed: the time limit
      cross join lateral (select w.output->'d74_proof'->'field_shas' shas from pipeline.reader_job_item_results w
                           where w.job_id = z.job and w.route = 'fields_v1' and w.status = 'ok' and jsonb_typeof(w.output->'d74_proof'->'field_shas') = 'object' limit 1) r
  loop
    v_cur := security.d74_current_shas_v1(x.pid, v_year);
    select count(*) filter (where v_cur->k.key->>0 = k.value), count(*) into v_n, v_m from jsonb_each_text(x.shas) k
     where k.key <> 'english_tests'
       and not exists (select from pipeline.mapping_module_state ms where ms.provider_id = x.pid and ms.active_version is distinct from x.ver and ms.active_version is not null
                          and ms.module = case k.key when 'deadline' then 'intakes' when 'duration' then 'fees' when 'delivery' then 'fees' else k.key end);
    continue when v_m = 0;
    if v_n = v_m then v_same := v_same + 1; else v_old := v_old + 1; v_say := v_say || format('%s: %s of %s fields as read', left(x.pid::text, 8), v_n, v_m); end if;
  end loop;
  if v_same < 3 or v_same < 2 * v_old then raise exception '(A) only % universities keep every fingerprint, % do not: %', v_same, v_old, v_say; end if;  -- fixed: a rule changed since the read moves its own field
  v_say := v_say || format('(A) %s universities keep every fingerprint, %s have a rule changed since their read', v_same, v_old);

  -- (B)
  v_at := v_at || format(' 1=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  select count(*) filter (where (security.d74_current_shas_v1(p.id, v_year) ? 'english_tests') <> z.named), count(*) filter (where z.named) into v_n, v_m
    from (select q.id from catalogue.providers q where q.lifecycle_status = 'active' and exists (select from pipeline.mapping_module_state m where m.provider_id = q.id and m.module = 'english' and m.active_version is not null) order by md5(q.id::text) limit 12) p
    cross join lateral (select exists (select from jsonb_array_elements_text(security.reader_rule_v1(p.id, 'english', 'tests', '[]'::jsonb)) t where upper(t) <> 'IELTS') named) z;
  if v_n <> 0 then raise exception '(B) % universities carry the part without naming another test, or the other way round', v_n; end if;
  select r0.provider_id into v_prov from pipeline.reader_rules r0 where r0.field = 'english' and r0.rule_key = 'tests' and r0.scope = 'provider' and r0.state = 'active'
     and exists (select from jsonb_array_elements_text(r0.value) t where upper(t) <> 'IELTS') order by r0.id limit 1;
  if v_prov is null then raise exception 's2310 setup: no university names another test'; end if;
  -- the bands as printed, so that a page can be proved: a rule row of this test only
  if exists (select from pipeline.reader_rules b where b.scope = 'provider' and b.provider_id = v_prov and b.field = 'english' and b.rule_key = 'band_detail' and b.state = 'active') then
    update pipeline.reader_rules b set value = '"per_band"'::jsonb where b.scope = 'provider' and b.provider_id = v_prov and b.field = 'english' and b.rule_key = 'band_detail' and b.state = 'active';
  else insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason) values ('provider', v_prov, 'english', 'band_detail', '"per_band"'::jsonb, 'active', 'rolled-back test s2310'); end if;
  v_at := v_at || format(' 2=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  s := security.d74_proof_snapshot_v1(v_prov, v_year);
  if jsonb_array_length(s->'english_tests'->'codes') < 1 or (select count(*) from jsonb_each_text(s->'english_tests'->'labels') l where l.value is null) > 0 or not s->'field_shas' ? 'english_tests' then
    raise exception '(B) the snapshot has no complete part for the other tests: %', s->'english_tests'; end if;
  if (security.d74_proof_snapshot_v2(v_prov, v_year, s->'year_context', null)) is distinct from s then raise exception '(B) the two snapshots differ'; end if;
  if encode(sha256(convert_to((s - 'rules_sha' - 'field_shas' - 'registrations' - 'english_tests')::text, 'UTF8')), 'hex') is distinct from s->>'rules_sha' then raise exception '(B) the whole-snapshot fingerprint moved'; end if;
  v_sha := s->'field_shas'->>'english_tests';

  -- (C) a job of one proof chunk that prints another test
  v_at := v_at || format(' 3=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  for x in select j.id, j.reader_build from pipeline.reader_jobs j join pipeline.reader_job_manifests m on m.job_id = j.id
            where j.route = 'fields_v1' and j.state = 'done' and j.finished_at > now() - interval '6 days' and j.items_total between 2 and 25
              and exists (select from jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) q where q.value->>'provider_id' = v_prov::text)
            order by j.finished_at desc limit 6 loop
    -- fixed: the two shortest pages that name another test; the database reads one page in about a second, and this test reads them several times
    v_pick := array(select res.evidence_id from pipeline.reader_job_item_results res join pipeline.evidence_artifacts e on e.id = res.evidence_id
                     where res.job_id = x.id and res.status = 'ok' and exists (select from pipeline.reader_job_results t, jsonb_each_text(s->'english_tests'->'labels') l
                       where t.evidence_id = e.id and t.evidence_sha256 = e.content_hash and t.route = 'page_text_v1' and t.status = 'ok' and t.output->>'text' ~* l.value)
                     order by (select min(length(t.output->>'text')) from pipeline.reader_job_results t where t.evidence_id = e.id and t.evidence_sha256 = e.content_hash and t.route = 'page_text_v1' and t.status = 'ok'), res.evidence_id limit 2);
    continue when cardinality(v_pick) < 2;
    perform set_config('cf.d74_proof_pages', array_to_string(v_pick, ','), true);
    select count(*) into v_n from security.d74_english_test_proofs_v1(v_prov, x.id, v_year);
    if v_n >= 2 then v_job := x.id; v_build := x.reader_build; exit; end if;
  end loop;
  if v_job is null then raise exception 's2310 setup: no job of one chunk prints another test twice'; end if;
  v_at := v_at || format(' 4=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  select md5(string_agg(to_jsonb(v)::text, '|' order by v.evidence_id, v.row_number)), count(*), count(*) filter (where v.reason = 'ROW_VERIFIED') into v_db, v_n, v_m from security.d74_english_test_proofs_v1(v_prov, v_job, v_year) v;
  v_say := v_say || format('(C) job %s: %s rows, %s proved', left(v_job::text, 8), v_n, v_m);
  v_at := v_at || format(' 5=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  r := security.d74_english_test_proof_compare_v1(v_prov, v_job, v_year);
  if r->>'compared' <> 'false' then raise exception '(C) a job without the container''s part was compared: %', r; end if;
  -- the container's part, in its own form (coverage-sweep/d74-proof.ts, englishTestChecks), from the same block reading
  v_at := v_at || format(' 6=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  for x in select res.evidence_id, res.route, res.reader_version, res.output, res.evidence_sha256, e.source_url,
             (select t.output->>'text' from pipeline.reader_job_results t where t.evidence_id = res.evidence_id and t.evidence_sha256 = e.content_hash and t.route = 'page_text_v1' and t.status = 'ok' order by t.recorded_at desc limit 1) txt
             from pipeline.reader_job_item_results res join pipeline.evidence_artifacts e on e.id = res.evidence_id where res.job_id = v_job and res.status = 'ok' loop
    select coalesce(jsonb_agg(jsonb_build_object('ordinal', c.o, 'fact', jsonb_build_object('test', c.code, 'overall', b.b->'overall', 'components', case when b.b->>'complete' = 'true' then
               jsonb_build_object('listening', b.b->'listening', 'reading', b.b->'reading', 'writing', b.b->'writing', 'speaking', b.b->'speaking') end, 'quote', b.b->>'quote'),
             'checks', jsonb_build_object('reporting_year', coalesce(s->'english'->'year_sources' ? 'not_required', false) or security.d74_year_source_v1(v_prov, v_year, s->'english'->'year_sources', b.b->>'quote', x.source_url, x.txt) is not null,
               'block_incomplete', b.b->>'complete' is distinct from 'true', 'quote_len', length(b.b->>'quote') between (s->'english'->'quote_len'->>0)::numeric and (s->'english'->'quote_len'->>1)::numeric,
               'quote_on_page', coalesce(security.gdam_printed_v1(x.txt, b.b->>'quote'), false), 'excluded', coalesce(b.b->>'quote' ~* (s->'english'->>'exclude_rx'), false), 'band_range', b.b->>'complete' = 'true', 'bands_differ', false))
             order by c.o), '[]'::jsonb) into v_proof
      from jsonb_array_elements_text(s->'english_tests'->'codes') with ordinality c(code, o) cross join lateral (select case when x.evidence_id = any (v_pick) then security.english_test_named_block_v2(x.txt, c.code, v_prov) end b) b where b.b is not null;
    update pipeline.reader_job_results w set output = jsonb_set(jsonb_set(x.output, '{d74_proof,field_shas}', coalesce(x.output->'d74_proof'->'field_shas', '{}'::jsonb) || jsonb_build_object('english_tests', v_sha)),
        '{d74_proof,rows}', coalesce((select jsonb_agg(o.value) from jsonb_array_elements(x.output->'d74_proof'->'rows') o where o.value->>'field' <> 'english_tests'), '[]'::jsonb)
          || jsonb_build_array(jsonb_build_object('field', 'english_tests', 'portable', true, 'rows', v_proof, 'checks', jsonb_build_object('domestic_view', security.d74_domestic_course_url_v2(v_prov, x.source_url),
               'international_view', x.output->'international_view' = 'true'::jsonb, 'source_allowed', true))))
     where w.evidence_id = x.evidence_id and w.route = x.route and w.reader_version = x.reader_version;
  end loop;
  v_at := v_at || format(' 7=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  select md5(string_agg(to_jsonb(v)::text, '|' order by v.evidence_id, v.row_number)) into v_ck from security.d74_english_test_proofs_from_container_v1(v_prov, v_job, v_year) v;
  v_at := v_at || format(' 8=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  r := security.d74_english_test_proof_compare_v1(v_prov, v_job, v_year);
  if v_ck is distinct from v_db or (r->>'compared')::boolean is distinct from true or r->>'differences' <> '0' or (r->>'rows')::int <> v_n then
    raise exception '(C) the container''s rows are not the database''s: % %', r, (select jsonb_agg(jsonb_build_object('db', q.d74_reason, 'c', q.candidate_reason, 'dv', q.d74_value, 'cv', q.candidate_value)) from pipeline.d74_proof_equivalence_tests q where not q.equal); end if;
  v_say := v_say || format('compared: %s', r - 'rules_sha');
  v_at := v_at || format(' 9=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  if cardinality(security.d74_container_pages_v1(v_prov, v_job, 'english_tests', v_year)) <> 0 then raise exception '(C) the container''s rows count after one compared job'; end if;
  v_at := v_at || format(' 10=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  insert into pipeline.d74_proof_equivalence_tests (provider_id, job_id, field, reporting_year, reader_build, rules_sha, equal)
    select v_prov, gen_random_uuid(), 'english_tests', v_year, v_build, v_sha, true from generate_series(1, security.pipeline_num_v1('d74.equivalence_min_jobs', 20)::int);
  v_at := v_at || format(' 11=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  v_pages := security.d74_container_pages_v1(v_prov, v_job, 'english_tests', v_year);
  v_at := v_at || format(' 12=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  select count(distinct res.evidence_id) into v_m from pipeline.reader_job_item_results res join pipeline.evidence_artifacts e on e.id = res.evidence_id and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = v_prov where res.job_id = v_job and res.status = 'ok';
  if v_m = 0 or cardinality(v_pages) <> v_m then raise exception '(C) % of % pages are the container''s', cardinality(v_pages), v_m; end if;
  v_at := v_at || format(' 13=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  if exists (select from security.d74_proof_kind_pages_v1(v_prov, v_job, 'english_tests', v_year) k where k.evidence_id = any (v_pages)) then raise exception '(C) a page of the container is proved again'; end if;
  v_at := v_at || format(' 14=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  select md5(string_agg(to_jsonb(v)::text, '|' order by v.evidence_id, v.row_number)) into v_ck from security.d74_english_test_proofs_ck_v1(v_prov, v_job, v_year) v;
  if v_ck is distinct from v_db then raise exception '(C) the chosen rows are not the database''s'; end if;
  -- one page the container could not judge is the database's again; the others stay
  select v.evidence_id into v_ev from security.d74_english_test_proofs_v1(v_prov, v_job, v_year) v where v.evidence_id = any (v_pages) order by v.evidence_id limit 1;
  select w.output into r from pipeline.reader_job_item_results w where w.job_id = v_job and w.evidence_id = v_ev and w.route = 'fields_v1';
  v_at := v_at || format(' 15=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  update pipeline.reader_job_results w set output = jsonb_set(r, '{d74_proof,rows}', (select jsonb_agg(case when o.value->>'field' = 'english_tests' then jsonb_build_object('field', 'english_tests', 'portable', false, 'why', 'test', 'rows', '[]'::jsonb) else o.value end) from jsonb_array_elements(r->'d74_proof'->'rows') o))
   where w.evidence_id = v_ev and w.route = 'fields_v1' and exists (select from pipeline.reader_job_items i where i.job_id = v_job and i.evidence_id = w.evidence_id and i.route = w.route and i.result_reader_version = w.reader_version);
  if v_ev = any (security.d74_container_pages_v1(v_prov, v_job, 'english_tests', v_year)) or cardinality(security.d74_container_pages_v1(v_prov, v_job, 'english_tests', v_year)) <> v_m - 1 then raise exception '(C) a page the container could not judge is still its page'; end if;
  v_at := v_at || format(' 16=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  select md5(string_agg(to_jsonb(v)::text, '|' order by v.evidence_id, v.row_number)) into v_ck from security.d74_english_test_proofs_ck_v1(v_prov, v_job, v_year) v;
  if v_ck is distinct from v_db then raise exception '(C) a page put back to the database gives other rows'; end if;
  if security.d74_english_test_proof_compare_v1(v_prov, v_job, v_year)->>'compared' <> 'false' then raise exception '(C) a job with a page the container could not judge was compared'; end if;
  -- a differing score: the comparison names it and the container's rows stop counting for the build
  v_at := v_at || format(' 17=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  update pipeline.reader_job_results w set output = jsonb_set(r, '{d74_proof,rows}', (select jsonb_agg(case when o.value->>'field' = 'english_tests' then jsonb_set(o.value, '{rows,0,fact,quote}', '"another quote"'::jsonb) else o.value end) from jsonb_array_elements(r->'d74_proof'->'rows') o))
   where w.evidence_id = v_ev and w.route = 'fields_v1' and exists (select from pipeline.reader_job_items i where i.job_id = v_job and i.evidence_id = w.evidence_id and i.route = w.route and i.result_reader_version = w.reader_version);
  v_at := v_at || format(' 18=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  r := security.d74_english_test_proof_compare_v1(v_prov, v_job, v_year);
  if r->>'differences' <> '1' then raise exception '(C) a differing row is not named: %', r; end if;
  v_at := v_at || format(' 19=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  if cardinality(security.d74_container_pages_v1(v_prov, v_job, 'english_tests', v_year)) <> 0 then raise exception '(C) the container''s rows still count after a difference'; end if;
  v_at := v_at || format(' 20=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  select md5(string_agg(to_jsonb(v)::text, '|' order by v.evidence_id, v.row_number)) into v_ck from security.d74_english_test_proofs_ck_v1(v_prov, v_job, v_year) v;
  if v_ck is distinct from v_db then raise exception '(C) after a difference the database''s rows are not used'; end if;

  -- (D) invented words only
  v_txt := 'Overall Academic IELTS band score of 6.5, with no band less than 6.0.';
  if security.ielts_named_block_v2(v_txt, security.ielts_block_rules_v2(v_prov))->>'overall' is not null then raise exception '(D) the form is read without its rule'; end if;
  v_at := v_at || format(' 21=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason)
    values ('provider', v_prov, 'english', 'score_around_name_patterns', '["overall\\s+(?:academic\\s+)?IELTS\\s+(?:band\\s+)?score\\s+of\\s+{n}"]'::jsonb, 'active', 'rolled-back test s2310');
  v_at := v_at || format(' 22=%s', round(extract(epoch from clock_timestamp() - v_t0)));
  r := security.ielts_named_block_v2(v_txt, security.ielts_block_rules_v2(v_prov));
  if r->>'complete' is distinct from 'true' or (r->>'overall')::numeric <> 6.5 or (r->>'lowest')::numeric <> 6 or r->>'quote' <> v_txt then raise exception '(D) the form is not read: %', r; end if;
  if security.ielts_named_block_v2('Overall marks count.' || chr(10) || 'IELTS band score of 6.5', security.ielts_block_rules_v2(v_prov)) is not null then raise exception '(D) words of another line were read'; end if;
  s2 := security.d74_proof_snapshot_v1(v_prov, v_year);
  if s2->'ielts_block'->>'around' is distinct from security.ielts_block_rules_v2(v_prov)->>'around' then raise exception '(D) the container and the database hold different forms'; end if;
  select string_agg(k.key, ',' order by k.key) into v_txt from jsonb_each_text(s2->'field_shas') k where k.value is distinct from s->'field_shas'->>k.key;
  if v_txt is distinct from 'english' then raise exception '(D) fingerprints moved: %', v_txt; end if;

  -- (E)
  if has_function_privilege('anon', 'security.d74_english_test_proofs_from_container_v1(uuid,uuid,integer)', 'execute') or has_function_privilege('authenticated', 'security.d74_english_test_proof_compare_v1(uuid,uuid,integer)', 'execute')
     or has_function_privilege('authenticated', 'security.d74_english_tests_snapshot_v1(uuid,jsonb)', 'execute') or has_table_privilege('authenticated', 'pipeline.d74_proof_equivalence_tests', 'select') then raise exception '(E) open to a signed-in or anonymous caller'; end if;
  if security.reader_output_part_module_v1('field', 'english_tests') is distinct from 'english' or security.reader_output_part_module_v1('field', 'fees') is distinct from 'fees' then raise exception '(E) the part has no module'; end if;
  raise exception 'CF-DBTEST-PASSED s2310: % | %s', array_to_string(v_say, ' ; '), round(extract(epoch from clock_timestamp() - v_t0)::numeric, 1);
exception when query_canceled then raise exception 's2310 time limit; seconds at each step:%; %', v_at, array_to_string(v_say, ' ; ');
end $t$;
