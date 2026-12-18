-- CF-247 s2033: rolled back. The snapshot carries delivery rules only where a pattern is set (other fingerprints unchanged); the database judges the
-- container's candidate with bounded protected checks (ambiguity, unmapped labels, scope); without a container proof on the intended build the
-- batch is held and nothing is written.
do $t$
declare pr uuid; jb uuid; r record; yr int := security.d74_reporting_year_v1(); s0 jsonb; s1 jsonb; m1 text; cid uuid; other uuid; res jsonb; why text; n int;
begin
  select x.provider_id, x.job_id into pr, jb from (
    select distinct on (p.id) p.id provider_id, j.id job_id from pipeline.reader_job_manifests mf join pipeline.reader_jobs j on j.id = mf.job_id
      cross join lateral jsonb_array_elements(mf.mappings) map
      join catalogue.providers p on p.id = case when pg_input_is_valid(map->>'provider_id', 'uuid') then (map->>'provider_id')::uuid end and p.lifecycle_status = 'active'
     where j.state = 'done' and j.route = 'fields_v1' and coalesce(j.finished_at, j.created_at) > now() - interval '7 days'
     order by p.id, j.finished_at desc) x
   where exists (select from security.d74_candidate_rows_pages_v1(x.provider_id, x.job_id, 'duration', yr) limit 1) limit 1;
  if pr is null then
    select x.provider_id, x.job_id into pr, jb from (
      select distinct on (p.id) p.id provider_id, j.id job_id from pipeline.reader_job_manifests mf join pipeline.reader_jobs j on j.id = mf.job_id
        cross join lateral jsonb_array_elements(mf.mappings) map
        join catalogue.providers p on p.id = case when pg_input_is_valid(map->>'provider_id', 'uuid') then (map->>'provider_id')::uuid end and p.lifecycle_status = 'active'
       where j.state = 'done' and j.route = 'fields_v1' and coalesce(j.finished_at, j.created_at) > now() - interval '7 days'
       order by p.id, j.finished_at desc) x limit 1;
  end if;
  if pr is null then raise exception 'CF-DBTEST-PASSED s2033 (no done fields_v1 job in the look-back)'; end if;
  select min(c.delivery_mode) into m1 from catalogue.courses c where nullif(btrim(c.delivery_mode), '') is not null;

  -- 1. default off: no pattern, no delivery block, and a pattern leaves every other field's fingerprint as it was
  update pipeline.reader_rules set state = 'retired', retired_at = now() where field = 'all' and rule_key like 'delivery\_%' and state = 'active';
  s0 := security.d74_proof_snapshot_v1(pr, yr, null);
  if s0 ? 'delivery' then raise exception 'delivery block without a pattern'; end if;
  insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason)
  values ('provider', pr, 'all', 'delivery_patterns', '["Delivery mode: ([^\\n]+)"]', 'active', 's2033 test'),
         ('provider', pr, 'all', 'delivery_mode_words', jsonb_build_array('face to face=' || m1), 'active', 's2033 test');
  s1 := security.d74_proof_snapshot_v1(pr, yr, null);
  if not (s1 ? 'delivery') or s1->'delivery'->'mode_words' <> jsonb_build_array('face to face=' || m1) then raise exception 'delivery block missing: %', s1->'delivery'; end if;
  if (s1->'field_shas') - 'delivery' <> (s0->'field_shas') - 'delivery' then raise exception 'another field fingerprint changed'; end if;

  -- 2. a container candidate on a page of the job (synthetic, rolled back), judged by the protected checks
  select ir.* into r from pipeline.reader_job_item_results ir join pipeline.evidence_artifacts e on e.id = ir.evidence_id
   where ir.job_id = jb and ir.route = 'fields_v1' and ir.status = 'ok' limit 1;
  insert into pipeline.d74_container_rows (evidence_id, route, reader_version, stored_by_job, provider_id, field, ordinal, reporting_year, evidence_sha256, portable, why,
                                        value, quote, checks, reader_build, rules_sha, proof_version)
  values (r.evidence_id, r.route, r.reader_version, jb, pr, 'delivery', 1, yr, r.evidence_sha256, true, null,
          jsonb_build_object('n', 2, 'unknown', 0, 'value', null), 'synthetic', '{"domestic_view": false, "quote_on_page": true}'::jsonb, null, s1->'field_shas'->>'delivery', 'd74-proof-v2');
  for r in select * from security.d74_delivery_proofs_from_candidates_v1(pr, jb, yr) loop
    if r.reason in ('ROW_VERIFIED', 'OUT_OF_AUTHORISED_SCOPE', 'AUTHORISED_SCOPE_MISSING', 'FIELD_ALREADY_FILLED', 'CAMPUS_MODE_DISAGREES', 'DELIVERY_WORDS_UNKNOWN') then
      raise exception 'two modes not held: %', r.reason; end if;
    why := r.reason; cid := r.course_id;
  end loop;
  update pipeline.d74_container_rows set value = jsonb_build_object('n', 1, 'unknown', 1, 'value', m1) where field = 'delivery' and stored_by_job = jb;
  for r in select * from security.d74_delivery_proofs_from_candidates_v1(pr, jb, yr) loop
    if r.reason in ('ROW_VERIFIED', 'OUT_OF_AUTHORISED_SCOPE', 'AUTHORISED_SCOPE_MISSING', 'DELIVERY_AMBIGUOUS') then raise exception 'unmapped label not held: %', r.reason; end if;
  end loop;
  update pipeline.d74_container_rows set value = jsonb_build_object('n', 1, 'unknown', 0, 'value', m1) where field = 'delivery' and stored_by_job = jb;
  for r in select * from security.d74_delivery_proofs_from_candidates_v1(pr, jb, yr) loop
    if r.reason = 'ROW_VERIFIED' then raise exception 'verified without an authorised scope'; end if;
    why := r.reason;
  end loop;
  if cid is not null then
    select c.id into other from catalogue.courses c where c.provider_id = pr and c.lifecycle_status = 'active' and c.id <> cid limit 1;
    if other is not null then
      perform security.authorised_key_scope_set_v1(pr, 'delivery', 'd74', array[other], 's2033 test', now() + interval '1 hour', '{}'::jsonb, 's2033 test');
      for r in select * from security.d74_delivery_proofs_from_candidates_v1(pr, jb, yr) loop
        if r.reason = 'ROW_VERIFIED' then raise exception 'verified outside the authorised scope'; end if;
        why := r.reason;
      end loop;
    end if;
  end if;

  -- 3. the batch never reads the page itself: without a container proof on the intended build it is held and writes nothing
  select count(*) into n from pipeline.admin_control_events;
  res := security.d74_delivery_batch_v1(pr, jb, yr, 5);
  if res->>'state' = 'done' and coalesce((res->>'written')::int, 0) > 0 then raise exception 'written without a container proof: %', res; end if;
  if (select count(*) from pipeline.admin_control_events) <> n then raise exception 'a receipt was written'; end if;
  perform * from security.d74_extra_candidates_v1(yr, 5);
  raise exception 'CF-DBTEST-PASSED s2033 provider % job % last reason % batch % source %', pr, jb, why, left(res::text, 200), security.d74_proof_source_v1(pr, jb, 'delivery', yr);
end $t$;
