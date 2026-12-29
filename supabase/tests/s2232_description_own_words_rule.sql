-- Guards: CF-247 s2232 DescriptionWriter-OwnWordsRule (COORD-S1 release 393 §4). Run after the migration, then rolled back.
-- No course, university, address or page text is named here: shapes are invented and live courses are chosen read-only by query.
--   (A) the setting is the claim and marketing words, copied at apply time; every comparison word of release 393 §4 (a) and a claim word are
--       held, by name; after the Settings change that removes the describing words (simulated here, rolled back), describing words pass and
--       the comparison words are still held; the length and sentence checks of description_text_check_v1 are kept;
--   (B) the gap, on invented text: a sentence dropped between two kept ones cuts the text before the gap (never joined); sentences printed
--       together are kept; one sentence, a held lead and an empty page pass through unchanged;
--   (C) live gap: a description this writer wrote whose two sentences are not printed together on its page is reversed (named person,
--       reason) and proved again: the new text is its first sentence only, or the course is held by name;
--   (D) live load: blank candidates at the three universities with the most; every ROW_VERIFIED text holds no held word and every pair of
--       its sentences is printed together; the writer admits through the unchanged route and each description equals its proof's text;
--   (F) the writer's in-call duplicate check is per university (release 398 §2, 399 §3), on live courses chosen by query: two descriptions
--       this writer wrote with one text at two universities are reversed and proved again, then written in one call: both written; one
--       university whose proofs give one text for two of its blank courses, in one call: the first written, the second held DUPLICATE_TEXT;
--   (E) the validator's qualified set, the D74 build key and the active jobs are unchanged.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v jsonb; w text; v_courses uuid[]; v_out jsonb; r jsonb; p record; v_one uuid; v_w jsonb; v_held int := 0; v_cut int := 0; v_adm int := 0;
  v_vmd5 text := security.pilot_write_validator_md5_v1(); v_bkey text := security.d74_build_key_v1(); v_cron bigint; v_reasons text; v_c text; v_proof jsonb := '{}'::jsonb;
  v_pair uuid[]; v_f1 text; v_f2 text; gr record; v_grp uuid[]; p1 record; p2 record;
  ok text := 'This course gives an innovative, vibrant and excellent grounding for people who want to learn how the field works.';
begin
  select count(*) into v_cron from cron.job where active;
  -- (A)
  if (select array_agg(x order by x) from jsonb_array_elements_text((select value from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'admit_now.description_held_words')) x)
     is distinct from (select array_agg(distinct x order by x) from pipeline.platform_toolset_settings s, jsonb_array_elements_text(s.value) x
                        where s.toolset_key = 'pipeline' and s.key in ('enrich.course_description_claim_words', 'enrich.course_description_marketing_words')) then
    raise exception 's2232 (A setting): not the claim and marketing words'; end if;
  v := security.admit_now_description_text_check_v1(ok);
  if (v->>'ok')::boolean then raise exception 's2232 (A seed holds describing words until Settings removes them): %', v; end if;
  -- the Settings change COORD-S1 makes with a reason (393 §4 (a)), simulated here and rolled back
  update pipeline.platform_toolset_settings set value = (select jsonb_agg(x) from jsonb_array_elements_text(value) x
                                                         where x not in ('innovative', 'vibrant', 'excellent', 'excellence', 'exceptional', 'outstanding', 'cutting-edge', 'first-class', 'renowned', 'prestigious'))
   where toolset_key = 'pipeline' and key = 'admit_now.description_held_words';
  v := security.admit_now_description_text_check_v1(ok);
  if not (v->>'ok')::boolean then raise exception 's2232 (A describing words): %', v; end if;
  foreach w in array array['best', 'leading', 'top', 'premier', 'number one', '#1', 'world-class', 'world class', 'world-leading', 'finest', 'elite', 'unrivalled', 'unparalleled', 'award-winning'] loop
    v := security.admit_now_description_text_check_v1('This course is ' || w || ' in its field and gives people the grounding they need to learn how the field works.');
    if (v->>'ok')::boolean or not (v->'banned') ? w then raise exception 's2232 (A comparison word %): %', w, v; end if;
  end loop;
  select x into w from jsonb_array_elements_text((select value from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'enrich.course_description_claim_words')) x
   where x ~ '^[a-z]+$' order by x limit 1;
  v := security.admit_now_description_text_check_v1('This course is ' || w || ' and gives people the grounding they need to learn how the field works in practice.');
  if (v->>'ok')::boolean or not (v->'banned') ? w then raise exception 's2232 (A claim word %): %', w, v; end if;
  v := security.admit_now_description_text_check_v1('Too short.');
  if (v->>'ok')::boolean or v->>'problems' not like '%characters%' then raise exception 's2232 (A length kept): %', v; end if;
  v := security.admit_now_description_text_check_v1(ok || ' ' || ok || ' ' || ok);
  if (v->>'ok')::boolean then raise exception 's2232 (A sentences kept): %', v; end if;

  -- (B)
  v := security.description_lead_unbroken_v1('{"text":"One a. Three c.","sentences":["One a.","Three c."],"kept":2,"available":3}', E'Head\nOne a.\n\nTwo b. Three c.');
  if v->>'text' <> 'One a.' or v->'sentences' <> '["One a."]' or (v->>'kept')::int <> 1 or (v->>'cut_at_gap')::boolean is not true then raise exception 's2232 (B gap): %', v; end if;
  v := security.description_lead_unbroken_v1('{"text":"One a. Two b.","sentences":["One a.","Two b."],"kept":2}', E'One a.\n\n  Two b. Three c.');
  if v->>'text' <> 'One a. Two b.' or v ? 'cut_at_gap' then raise exception 's2232 (B together): %', v; end if;
  v := security.description_lead_unbroken_v1('{"text":"One a. Two b. Four d.","sentences":["One a.","Two b.","Four d."],"kept":3}', 'One a. Two b. Three c. Four d.');
  if v->>'text' <> 'One a. Two b.' or (v->>'kept')::int <> 2 then raise exception 's2232 (B gap at three): %', v; end if;
  v := security.description_lead_unbroken_v1('{"text":"One a.","sentences":["One a."],"kept":1}', 'x');
  if v->>'text' <> 'One a.' or v ? 'cut_at_gap' then raise exception 's2232 (B one sentence): %', v; end if;
  if security.description_lead_unbroken_v1('{"text":null,"reason":"DESCRIPTION_NO_SENTENCES"}', 'x')->>'reason' <> 'DESCRIPTION_NO_SENTENCES'
     or security.description_lead_unbroken_v1('{"text":"One a. Three c.","sentences":["One a.","Three c."]}', null)->>'text' <> 'One a. Three c.' then
    raise exception 's2232 (B pass through)'; end if;

  -- (C) live gap: a description this writer wrote whose first two sentences are not printed together on its page
  select (e.detail->>'course_id')::uuid into v_one
    from pipeline.admin_control_events e
    join catalogue.courses c on c.id = (e.detail->>'course_id')::uuid and c.description = e.detail->'after'->>'description'
    join pipeline.reader_job_results t on t.evidence_id = (e.detail->'evidence'->>'id')::uuid and t.route = 'page_text_v1' and t.status = 'ok'
                                      and t.evidence_sha256 = e.detail->'evidence'->>'sha256'
   where e.action = 'pilot_write_v1' and e.detail->>'by' = 'AdmitNow' and e.detail->>'field' = 'description' and e.detail->>'contract' = 'pilot_write_v1'
     and jsonb_array_length(e.detail->'quotes') = 2
     and not security.gdam_printed_v1(t.output->>'text', (e.detail->'quotes'->>0) || ' ' || (e.detail->'quotes'->>1))
   order by e.id limit 1;
  if v_one is null then raise exception 's2232 (C) setup: no written description with a gap was found'; end if;
  v_w := security.course_description_machine_withdraw_v1(v_one, 's2232 rolled-back reverse', gen_random_uuid());
  if coalesce((v_w->>'ok')::boolean, false) is not true then raise exception 's2232 (C) reverse: %', v_w; end if;
  select * into p from security.admit_now_description_proofs_v1(array[v_one]);
  if p.reason = 'ROW_VERIFIED' and (jsonb_array_length(p.sentences) <> 1 or p.detail not like '%cut before a sentence the reading dropped%') then
    raise exception 's2232 (C): the gap was joined: % %', p.description, p.detail; end if;
  if p.reason <> 'ROW_VERIFIED' and p.reason not in ('DESCRIPTION_SHAPE', 'DESCRIPTION_POLICY', 'DUPLICATE_TEXT', 'LAYER4_PENDING') then
    raise exception 's2232 (C): held for another reason: % %', p.reason, p.detail; end if;
  v_c := p.reason || coalesce(' (' || p.detail || ')', '');

  -- (D) live load
  with x as (select distinct on (q.evidence_id) q.evidence_id, q.output from pipeline.reader_job_results q
              where q.route = 'description_v1' and q.status = 'ok' order by q.evidence_id, q.recorded_at desc),
       cand as (select k2.id, k2.provider_id from x
                  join pipeline.coverage_course_pages g on g.evidence_id = x.evidence_id and g.status = 'bound'
                  join catalogue.courses k2 on k2.id = g.course_id and k2.lifecycle_status = 'active' and nullif(btrim(coalesce(k2.description, '')), '') is null
                 where x.output->>'status' = 'read' and x.output->>'source' = 'section'),
       top as (select c.provider_id from cand c group by 1 order by count(*) desc, c.provider_id limit 3),  -- fixed: three universities
       pick as (select c.id, c.provider_id, row_number() over (partition by c.provider_id order by c.id) rn from cand c join top t using (provider_id))
  select array_agg(id order by provider_id, rn) into v_courses from pick where rn <= 16;  -- fixed: a sample of each
  if coalesce(cardinality(v_courses), 0) < 20 then raise exception 's2232 (D) setup: % candidates', cardinality(v_courses); end if;
  for p in select * from security.admit_now_description_proofs_v1(v_courses) loop
    if p.reason = 'ROW_VERIFIED' then
      if coalesce(jsonb_array_length(security.admit_now_description_text_check_v1(p.description)->'banned'), 0) > 0 then raise exception 's2232 (D): a held word passes in %', p.course_id; end if;
      if exists (select 1 from jsonb_array_elements_text(p.sentences) with ordinality a(s, i) join jsonb_array_elements_text(p.sentences) with ordinality b(s, i) on b.i = a.i + 1
                  where not security.gdam_printed_v1((select t.output->>'text' from pipeline.reader_job_results t where t.evidence_id = p.evidence_id and t.route = 'page_text_v1'
                                                       and t.status = 'ok' and t.evidence_sha256 is not distinct from p.sha256 order by t.recorded_at desc limit 1), a.s || ' ' || b.s)) then
        raise exception 's2232 (D): two sentences not printed together in %', p.course_id; end if;
      if p.detail like '%cut before%' then v_cut := v_cut + 1; end if;
      v_proof := v_proof || jsonb_build_object(p.course_id::text, p.description);
    elsif p.reason = 'DESCRIPTION_POLICY' then v_held := v_held + 1;
    end if;
  end loop;
  v_out := security.admit_now_description_v1(v_courses, 's2232 rolled-back load (release 393 §4)');
  for r in select * from jsonb_array_elements(v_out->'rows') loop
    if r->>'outcome' = 'ADMITTED' then
      v_adm := v_adm + 1;
      if (select description from catalogue.courses where id = (r->>'course_id')::uuid) is distinct from v_proof->>(r->>'course_id') then
        raise exception 's2232 (D): course % holds other text than its proof', r->>'course_id'; end if;
    end if;
  end loop;
  if v_adm = 0 then raise exception 's2232 (D): nothing admitted: %', v_out->'counts'; end if;
  select string_agg(key || ' ' || value, ', ' order by key) into v_reasons from jsonb_each_text(v_out->'counts');

  -- (F) the in-call duplicate check is per university. (F1) two universities whose own pages print one text: two descriptions this writer wrote
  -- with one text at two universities (found by query) are reversed (named person, reason) and proved again, then written in one call
  for gr in
    select array[(a.detail->>'course_id')::uuid, (b.detail->>'course_id')::uuid] ids
      from pipeline.admin_control_events a
      join pipeline.admin_control_events b on b.action = a.action and b.detail->>'by' = 'AdmitNow' and b.detail->>'field' = 'description'
                                         and b.detail->>'provider_id' > a.detail->>'provider_id'
                                         and lower(b.detail->'after'->>'description') = lower(a.detail->'after'->>'description')
      join catalogue.courses ca on ca.id = (a.detail->>'course_id')::uuid and ca.description = a.detail->'after'->>'description'
      join catalogue.courses cb on cb.id = (b.detail->>'course_id')::uuid and cb.description = b.detail->'after'->>'description'
     where a.action = 'pilot_write_v1' and a.detail->>'by' = 'AdmitNow' and a.detail->>'field' = 'description'
     order by a.id, b.id limit 6  -- fixed: pairs tried
  loop
    v_w := security.course_description_machine_withdraw_v1(gr.ids[1], 's2232 rolled-back reverse (F1)', gen_random_uuid());
    if coalesce((v_w->>'ok')::boolean, false) is not true then continue; end if;
    v_w := security.course_description_machine_withdraw_v1(gr.ids[2], 's2232 rolled-back reverse (F1)', gen_random_uuid());
    if coalesce((v_w->>'ok')::boolean, false) is not true then continue; end if;
    select * into p1 from security.admit_now_description_proofs_v1(gr.ids[1:1]);
    select * into p2 from security.admit_now_description_proofs_v1(gr.ids[2:2]);
    if p1.reason = 'ROW_VERIFIED' and p2.reason = 'ROW_VERIFIED' and lower(p1.description) = lower(p2.description) and p1.provider_id <> p2.provider_id then
      v_pair := gr.ids; exit; end if;
  end loop;
  if v_pair is null then raise exception 's2232 (F1) setup: no two universities whose proofs give one text'; end if;
  v_out := security.admit_now_description_v1(v_pair, 's2232 rolled-back (F1) two universities, one text (release 399 §3)');
  if (select count(*) from jsonb_array_elements(v_out->'rows') r2 where r2->>'outcome' = 'ADMITTED') <> 2 then
    raise exception 's2232 (F1): two universities printing one text are not both written: %', v_out->'rows'; end if;
  v_f1 := 'two universities, one text: both written';
  v_pair := null;
  -- (F2) one university whose own pages print one text for two blank courses (groups found by query; the first two the proofs verify)
  for gr in
    with x as (select distinct on (q.evidence_id) q.evidence_id, q.output from pipeline.reader_job_results q
                where q.route = 'description_v1' and q.status = 'ok' order by q.evidence_id, q.recorded_at desc),
         c as (select k.id, k.provider_id, lower(security.description_passage_lead_v1(x.output->>'passage')->>'text') t from x
                 join pipeline.coverage_course_pages gg on gg.evidence_id = x.evidence_id and gg.status = 'bound'
                 join catalogue.courses k on k.id = gg.course_id and k.lifecycle_status = 'active' and nullif(btrim(coalesce(k.description, '')), '') is null
                where x.output->>'status' = 'read' and x.output->>'source' = 'section')
    select array_agg(c.id order by c.id) ids from c where c.t is not null group by c.provider_id, c.t having count(distinct c.id) > 1 order by min(c.id::text)
  loop
    select array_agg(q.course_id order by q.course_id) into v_grp from security.admit_now_description_proofs_v1(gr.ids) q where q.reason = 'ROW_VERIFIED';
    if coalesce(cardinality(v_grp), 0) >= 2 then
      select * into p1 from security.admit_now_description_proofs_v1(v_grp[1:1]);
      select * into p2 from security.admit_now_description_proofs_v1(v_grp[2:2]);
      if lower(p1.description) = lower(p2.description) and p1.provider_id = p2.provider_id then v_pair := v_grp[1:2]; exit; end if;
    end if;
  end loop;
  if v_pair is null then raise exception 's2232 (F2) setup: no university whose proofs give one text for two courses'; end if;
  v_out := security.admit_now_description_v1(v_pair, 's2232 rolled-back (F2) one university, one text twice (release 399 §3)');
  if (select string_agg(r2->>'outcome', ',' order by r2->>'course_id') from jsonb_array_elements(v_out->'rows') r2) is distinct from 'ADMITTED,DUPLICATE_TEXT' then
    raise exception 's2232 (F2): one university, one text twice: %', v_out->'rows'; end if;
  v_f2 := 'one university, one text twice: first written, second DUPLICATE_TEXT';

  -- (E)
  if security.pilot_write_validator_md5_v1() is distinct from v_vmd5 then raise exception 's2232 (E): the validator moved'; end if;
  if security.d74_build_key_v1() is distinct from v_bkey then raise exception 's2232 (E): the D74 build key moved'; end if;
  if (select count(*) from cron.job where active) <> v_cron then raise exception 's2232 (E): the active jobs moved'; end if;
  raise exception 'CF-DBTEST-PASSED s2232 description own words rule: A to F; (C) %; (D) % named, % admitted, % held for words, % cut at a gap; outcomes %; (F) %; %',
    v_c, cardinality(v_courses), v_adm, v_held, v_cut, v_reasons, v_f1, v_f2;
end $t$;
