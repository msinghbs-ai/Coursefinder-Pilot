-- Guards: CF-247 s2228 AdmitNow-Field-Description (approved 20 Dec 2026, release 116 item 4; A15; COORD-S1 release 370 §1). Run after the migration, then rolled back.
-- The first load of release 370 §1, rolled back: up to 50 courses at the three universities with the most candidates (active, description blank,
-- a description_v1 `read` passage from a section on the course's own bound page), chosen here read-only; no course, university or value is named.
--   (A) every ADMITTED course: the description now equals the proof's text; that text is the opening of the passage (white space made single),
--       whole sentences only, within enrich.course_description_max_chars and _max_sentences; every kept sentence is printed on the complete
--       page_text_v1 reading of the same bytes; one pilot_write_v1 receipt (catalogue.courses, description, reversible, reverse to blank); one
--       machine-rule Layer 4 decision by the system account; one live row in pipeline.course_description_machine_admissions; both feeds read back.
--   (B) every course the writer did not admit is listed with a named reason and its description is unchanged (still blank).
--   (C) held controls, chosen read-only: a course whose description is already filled (FIELD_ALREADY_FILLED, text unchanged) and a course whose
--       newest description_v1 reading is `read_meta` (DESCRIPTION_READ_META, nothing written).
--   (D) the same call again on the admitted courses writes nothing (FIELD_ALREADY_FILLED).
--   (E) the reverse: security.course_description_machine_withdraw_v1 on one admitted course (a named person, a reason) puts the blank back.
--   (F) the validator's qualified set, the D74 build key and the active jobs are unchanged.
-- Counts per university and per reason are printed. Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v_courses uuid[]; v_provs uuid[]; v_out jsonb; v_out2 jsonb; r jsonb; p record; k catalogue.courses%rowtype; bad jsonb := '[]'::jsonb;
  v_filled uuid; v_meta uuid; v_ctl jsonb; v_w jsonb; v_one uuid; v_norm text; v_max int; v_smax int; n int;
  v_vmd5 text := security.pilot_write_validator_md5_v1(); v_bkey text := security.d74_build_key_v1(); v_cron bigint;
  v_per jsonb := '{}'::jsonb; v_proof jsonb := '{}'::jsonb;
begin
  select count(*) into v_cron from cron.job where active;
  v_max := security.pipeline_num_v1('enrich.course_description_max_chars', 360)::int;
  v_smax := security.pipeline_num_v1('enrich.course_description_max_sentences', 2)::int;

  -- the candidates, read-only: blank active courses whose bound page's newest description_v1 reading is a `read` passage from a section
  with x as (select distinct on (q.evidence_id) q.evidence_id, q.output from pipeline.reader_job_results q
              where q.route = 'description_v1' and q.status = 'ok' order by q.evidence_id, q.recorded_at desc),
       cand as (select k2.id, k2.provider_id from x
                  join pipeline.coverage_course_pages g on g.evidence_id = x.evidence_id and g.status = 'bound'
                  join catalogue.courses k2 on k2.id = g.course_id and k2.lifecycle_status = 'active' and nullif(btrim(coalesce(k2.description, '')), '') is null
                 where x.output->>'status' = 'read' and x.output->>'source' = 'section'),
       top as (select c.provider_id from cand c group by 1 order by count(*) desc, c.provider_id limit 3),
       pick as (select c.id, c.provider_id, row_number() over (partition by c.provider_id order by c.id) rn from cand c join top t using (provider_id))
  select array_agg(id order by provider_id, rn), array_agg(distinct provider_id) into v_courses, v_provs from pick where rn <= 17;
  if coalesce(cardinality(v_courses), 0) < 30 or coalesce(cardinality(v_provs), 0) <> 3 then
    raise exception 's2228 setup: % candidate courses at % universities', cardinality(v_courses), cardinality(v_provs);
  end if;
  v_courses := v_courses[1:50];

  -- held controls, read-only
  select k2.id into v_filled from catalogue.courses k2 join pipeline.coverage_course_pages g on g.course_id = k2.id and g.status = 'bound'
   where k2.lifecycle_status = 'active' and nullif(btrim(coalesce(k2.description, '')), '') is not null order by k2.id limit 1;
  -- a read_meta course among the candidate universities, whose identity passes (identity is read on 20 at most)
  with x as (select distinct on (q.evidence_id) q.evidence_id, q.output from pipeline.reader_job_results q
              where q.route = 'description_v1' and q.status = 'ok' order by q.evidence_id, q.recorded_at desc),
       m as materialized (select g.course_id, g.evidence_id, k2.provider_id from x join pipeline.coverage_course_pages g on g.evidence_id = x.evidence_id and g.status = 'bound'
                            join catalogue.courses k2 on k2.id = g.course_id and k2.lifecycle_status = 'active' and nullif(btrim(coalesce(k2.description, '')), '') is null
                           where x.output->>'status' = 'read_meta' and k2.provider_id = any (v_provs)
                             and not exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = k2.id and i.field_code = 'course_description_first_read' and i.status = 'pending')
                             and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = k2.id and l.field in ('description', 'course_description', 'all'))
                           order by g.course_id limit 20)
  select m.course_id into v_meta from m
   where (select count(*) = 1 and bool_and(i.course_id = m.course_id) from security.stored_copy_identity_v1(m.provider_id, m.evidence_id) i)
   order by m.course_id limit 1;
  if v_filled is null or v_meta is null then raise exception 's2228 setup: controls not found (filled %, read_meta %)', v_filled, v_meta; end if;

  -- the proofs, before the write, kept for the checks
  for p in select * from security.admit_now_description_proofs_v1(v_courses) loop
    v_proof := v_proof || jsonb_build_object(p.course_id::text, jsonb_build_object('reason', p.reason, 'text', p.description, 'sentences', p.sentences, 'evidence_id', p.evidence_id, 'sha', p.sha256));
  end loop;

  v_out := security.admit_now_description_v1(v_courses, 's2228 rolled-back first load (release 370 section 1)');

  for r in select * from jsonb_array_elements(v_out->'rows') loop
    v_per := jsonb_set(v_per, array[r->>'provider_id'], coalesce(v_per->(r->>'provider_id'), '{}'::jsonb)
                       || jsonb_build_object(r->>'outcome', coalesce((v_per->(r->>'provider_id')->>(r->>'outcome'))::int, 0) + 1));
    select * into k from catalogue.courses where id = (r->>'course_id')::uuid;
    if r->>'outcome' = 'ADMITTED' then
      -- (A)
      if k.description is distinct from v_proof->(r->>'course_id')->>'text' then bad := bad || to_jsonb('A text ' || (r->>'course_id')); end if;
      if length(k.description) > v_max or jsonb_array_length(v_proof->(r->>'course_id')->'sentences') > v_smax then bad := bad || to_jsonb('A limits ' || (r->>'course_id')); end if;
      select btrim(regexp_replace(q.output->>'passage', '\s+', ' ', 'g')) into v_norm from pipeline.reader_job_results q
       where q.evidence_id = (r->>'evidence_id')::uuid and q.route = 'description_v1' and q.status = 'ok'
         and q.evidence_sha256 is not distinct from v_proof->(r->>'course_id')->>'sha' order by q.recorded_at desc limit 1;
      if position(k.description in coalesce(v_norm, '')) <> 1 then bad := bad || to_jsonb('A not the opening ' || (r->>'course_id')); end if;
      if length(v_norm) > length(k.description) and substr(v_norm, length(k.description) + 1, 1) <> ' ' then bad := bad || to_jsonb('A cut inside a word ' || (r->>'course_id')); end if;
      if right(k.description, 1) !~ '[.!?]' then bad := bad || to_jsonb('A does not end a sentence ' || (r->>'course_id')); end if;
      if exists (select 1 from jsonb_array_elements_text(v_proof->(r->>'course_id')->'sentences') s
                  where not coalesce(security.gdam_printed_v1((select t.output->>'text' from pipeline.reader_job_results t
                                                                where t.evidence_id = (r->>'evidence_id')::uuid and t.route = 'page_text_v1' and t.status = 'ok'
                                                                  and t.evidence_sha256 is not distinct from v_proof->(r->>'course_id')->>'sha'
                                                                order by t.recorded_at desc limit 1), s), false)) then
        bad := bad || to_jsonb('A sentence not printed ' || (r->>'course_id')); end if;
      select count(*) into n from pipeline.admin_control_events e where e.id = (r->>'receipt_id')::bigint and e.action = 'pilot_write_v1'
         and e.detail->>'table' = 'catalogue.courses' and e.detail->>'field' = 'description' and (e.detail->>'reversible')::boolean
         and e.detail->'reverse' = jsonb_build_object('description', null) and e.detail->>'course_id' = r->>'course_id';
      if n <> 1 then bad := bad || to_jsonb('A receipt ' || (r->>'course_id')); end if;
      select count(*) into n from pipeline.layer4_decisions d where d.id = (r->>'decision_id')::uuid and d.actor_id = 'c0ffee00-0000-4000-8000-000000000150'::uuid
         and d.layer2_state->>'machine_rule' = 'admitnow-description-v1' and d.layer2_state->>'actor_kind' = 'machine';
      if n <> 1 then bad := bad || to_jsonb('A decision ' || (r->>'course_id')); end if;
      select count(*) into n from pipeline.course_description_machine_admissions a where a.course_id = k.id and a.outcome = 'admitted' and a.withdrawn_at is null
         and a.rule = 'admitnow-description-v1' and a.after_description = k.description and a.checks->>'decision_id' = r->>'decision_id';
      if n <> 1 then bad := bad || to_jsonb('A admission row ' || (r->>'course_id')); end if;
      if coalesce(r->>'consumer_v2', '') = '' or coalesce(r->>'consumer_v3', '') = '' then bad := bad || to_jsonb('A feeds not read back ' || (r->>'course_id')); end if;
    else
      -- (B)
      if coalesce(r->>'outcome', '') !~ '^[A-Z_0-9]+$' then bad := bad || to_jsonb('B unnamed reason ' || (r->>'course_id')); end if;
      if nullif(btrim(coalesce(k.description, '')), '') is not null then bad := bad || to_jsonb('B written though held ' || (r->>'course_id')); end if;
    end if;
  end loop;
  if coalesce((v_out->>'admitted')::int, 0) < 1 then bad := bad || to_jsonb('A nothing admitted'::text); end if;
  if jsonb_array_length(v_out->'rows') <> cardinality(v_courses) then bad := bad || to_jsonb('B rows ' || jsonb_array_length(v_out->'rows') || ' of ' || cardinality(v_courses)); end if;

  -- (C)
  select description into v_norm from catalogue.courses where id = v_filled;
  v_ctl := security.admit_now_description_v1(array[v_filled, v_meta], 's2228 rolled-back held controls');
  if (select r2->>'outcome' from jsonb_array_elements(v_ctl->'rows') r2 where r2->>'course_id' = v_filled::text) is distinct from 'FIELD_ALREADY_FILLED'
     or (select description from catalogue.courses where id = v_filled) is distinct from v_norm then bad := bad || to_jsonb('C filled control'::text); end if;
  if (select r2->>'outcome' from jsonb_array_elements(v_ctl->'rows') r2 where r2->>'course_id' = v_meta::text) is distinct from 'DESCRIPTION_READ_META'
     or (select nullif(btrim(coalesce(description, '')), '') from catalogue.courses where id = v_meta) is not null then bad := bad || to_jsonb('C read_meta control'::text); end if;

  -- (D)
  v_one := (select (r2->>'course_id')::uuid from jsonb_array_elements(v_out->'rows') r2 where r2->>'outcome' = 'ADMITTED' order by 1 limit 1);
  if v_one is not null then
    v_out2 := security.admit_now_description_v1(array(select (r2->>'course_id')::uuid from jsonb_array_elements(v_out->'rows') r2 where r2->>'outcome' = 'ADMITTED'), 's2228 rolled-back second call');
    if coalesce((v_out2->>'admitted')::int, -1) <> 0
       or exists (select 1 from jsonb_array_elements(v_out2->'rows') r2 where r2->>'outcome' <> 'FIELD_ALREADY_FILLED') then bad := bad || to_jsonb('D second call wrote or held otherwise'::text); end if;
    -- (E)
    v_w := security.course_description_machine_withdraw_v1(v_one, 's2228 rolled-back reverse', gen_random_uuid());
    if coalesce((v_w->>'ok')::boolean, false) is not true or (select nullif(btrim(coalesce(description, '')), '') from catalogue.courses where id = v_one) is not null then
      bad := bad || jsonb_build_object('E reverse', v_w); end if;
  end if;

  -- (F)
  if security.pilot_write_validator_md5_v1() is distinct from v_vmd5 then bad := bad || to_jsonb('F validator changed'::text); end if;
  if security.d74_build_key_v1() is distinct from v_bkey then bad := bad || to_jsonb('F D74 build key changed'::text); end if;
  if (select count(*) from cron.job where active) is distinct from v_cron then bad := bad || to_jsonb('F active jobs changed'::text); end if;

  if jsonb_array_length(bad) > 0 then
    raise exception 's2228 test FAILED · %', jsonb_build_object('bad', bad, 'controls_out', (select jsonb_agg(jsonb_build_object('o', r2->>'outcome', 'd', r2->>'detail')) from jsonb_array_elements(v_ctl->'rows') r2), 'counts', v_out->'counts', 'per_university', v_per,
                                                         'refused', (select jsonb_agg(distinct r2->>'detail') from jsonb_array_elements(v_out->'rows') r2 where r2->>'outcome' = 'WRITE_REFUSED'),
                                                         'controls', v_ctl->'rows')::text;
  end if;
  raise exception 'CF-DBTEST-PASSED s2228 · %', jsonb_build_object('courses', cardinality(v_courses), 'counts', v_out->'counts', 'per_university', v_per,
                                                                   'controls', v_ctl->'counts', 'second_call', v_out2->'counts', 'reverse', v_w->>'ok',
                                                                   'sample', (select jsonb_agg(jsonb_build_object('course', left(r2->>'course_id', 8), 'chars', r2->'chars', 'v2', r2->'consumer_v2', 'v3', r2->'consumer_v3'))
                                                                                from (select * from jsonb_array_elements(v_out->'rows') r2 where r2->>'outcome' = 'ADMITTED' limit 5) z(r2)))::text;
end $t$;
