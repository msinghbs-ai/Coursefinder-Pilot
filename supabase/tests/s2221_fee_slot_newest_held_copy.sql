-- Guards: CF-247 s2221 FeeSlot-NewestHeldCopy (COORD-S1 release 269 §3). Run after the migration, then rolled back.
-- Measured on the live rows of the Swinburne slot that release 269 §1 names (a course of request 892f99d5 / job 418ea600, its 2027 international
-- tuition), chosen by their row ids; every amount, address, code and time is read from those rows, none is written here. Four held copies:
--   L  149d76fc  the university's fee list, copy of 28 Sep        P11  9f613c63  the course page, copy of 2 Nov (job 418ea600's amount)
--   D2 e1c071aa  the course page, copy of 2 Dec                    D17  7d2d7c04  the course page, copy of 17 Dec (active now)
-- Each case sets the rows' states (and, for (D), two amounts) in this transaction, then calls the writers.
--   (S) release 269's order: L active, P11, D2 and D17 superseded; the 2 Nov page is read again. The native writer (owners d74 and reader job,
--       the same answer) holds it (held:newer_copy_held, both copies named) and L stays active with its amount. Without s2221 this is the write
--       of 26 Dec: the active row cites another address, so s2184 does not compare.
--   (N) a truly newer page still replaces: L active; the 17 Dec copy read with another amount (its amount plus one) is admitted.
--   (W) a withdrawn newer row does not block: L active, D2 and D17 withdrawn (inactive); the 2 Nov page read again is admitted.
--   (E) equal amounts stay unchanged: rows as live (D17 active); the 28 Sep list read again with the same amount answers unchanged. The 2 Nov
--       page read again is held (held:newer_copy_held): D17's copy is stored under the page address with a trailing slash, P11's without, so
--       s2184's exact-address test does not see it and, without s2221, this read would replace the live value. With D2 active (the same
--       address as P11, exactly), the same read is unchanged / newer_copy_kept: s2184 still answers first.
--   (D) the page and the list disagree with neither newest: L active; D2 and D17 hold the 2 Nov amount; the 2 Nov page read again is held
--       (held:page_and_list_disagree), L stays.
--   (F) the fee-list writer: no 2027 fee active; public.svc_fee_schedule_apply for the list copy with the 2 Nov amount skips the row
--       (newer_copy_held); with the newest copy's amount it is not skipped for that reason.
--   (C) the validator's qualified set and the D74 build key are unchanged; the active fee count outside this course is unchanged.
-- Ends with CF-DBTEST-PASSED and the figures. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects created by this file.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v_l uuid := '149d76fc-913d-4cc2-843a-ce91c2152515'; v_p11 uuid := '9f613c63-bae9-4475-935c-8f2c03aa070d';
  v_d2 uuid := 'e1c071aa-e569-4185-9cbc-d297bb083b0a'; v_d17 uuid := '7d2d7c04-6169-472d-aa08-1a1ced52cad6';
  l catalogue.course_fees; p11 catalogue.course_fees; d2 catalogue.course_fees; d17 catalogue.course_fees;
  v_all uuid[]; v_course uuid; n_other0 bigint; n_other1 bigint; r1 jsonb; r2 jsonb; rn jsonb; rw jsonb; re1 jsonb; re2 jsonb; rd jsonb; rf1 jsonb; rf2 jsonb;
  re3 jsonb; v_amt numeric; v_act uuid; v_cricos text; v_prov text; ev record; fd text; out jsonb := '{}'::jsonb;
begin
  select * into l from catalogue.course_fees where id = v_l;  select * into p11 from catalogue.course_fees where id = v_p11;
  select * into d2 from catalogue.course_fees where id = v_d2; select * into d17 from catalogue.course_fees where id = v_d17;
  v_all := array[v_l, v_p11, v_d2, v_d17]; v_course := l.course_id;
  if l.id is null or p11.id is null or d2.id is null or d17.id is null or p11.course_id <> v_course or d2.course_id <> v_course or d17.course_id <> v_course
     or l.amount = p11.amount or d17.amount = p11.amount then
    raise exception 's2221 setup: the four rows are not the slot release 269 names'; end if;
  select count(*) into n_other0 from catalogue.course_fees where status = 'active' and course_id <> v_course;
  fd := pg_get_functiondef('security.native_fee_admit_v1(jsonb,jsonb,text)'::regprocedure);
  if fd not like '%security.fee_slot_newest_held_v1(%' or fd not like '%''newer_copy_kept''%' then raise exception 's2221 (A): the writer does not call the shared test'; end if;

  -- (S) release 269's order
  update catalogue.course_fees set status = 'superseded' where id = any (v_all) and status = 'active';
  update catalogue.course_fees set status = 'active' where id = v_l;
  if (select count(*) from catalogue.course_fees where course_id = v_course and fee_year = l.fee_year and status = 'active' and fee_type = l.fee_type) <> 1
     or (select status from catalogue.course_fees where id = v_l) <> 'active' then raise exception 's2221 (S) setup: the list row is not the one active row'; end if;
  r1 := security.native_fee_admit_v1(jsonb_build_array(jsonb_build_object('course_id', v_course, 'fee_year', p11.fee_year, 'audience', p11.audience,
          'fee_type', p11.fee_type, 'amount', p11.amount, 'period', 'year', 'currency_code', p11.currency_code, 'source_id', p11.source_id,
          'source_fee_key', p11.source_fee_key, 'evidence_id', p11.evidence_id)), null, 'd74:s2221-db-test');
  r2 := security.native_fee_admit_v1(jsonb_build_array(jsonb_build_object('course_id', v_course, 'fee_year', p11.fee_year, 'audience', p11.audience,
          'fee_type', p11.fee_type, 'amount', p11.amount, 'period', 'year', 'currency_code', p11.currency_code, 'source_id', p11.source_id,
          'source_fee_key', p11.source_fee_key, 'evidence_id', p11.evidence_id)), null, 'reader_job:s2221-db-test');
  select id, amount into v_act, v_amt from catalogue.course_fees where course_id = v_course and fee_year = l.fee_year and status = 'active' and fee_type = l.fee_type;
  if r1->'counts' <> '{"held:newer_copy_held": 1}'::jsonb or r2->'counts' <> r1->'counts' or v_act <> v_l or v_amt <> l.amount
     or r1->'rows'->0->'newest'->>'evidence_id' <> d17.evidence_id::text or r1->'rows'->0->'incoming'->>'evidence_id' <> p11.evidence_id::text then
    raise exception 's2221 (S): % / % (active %, amount %)', r1->'counts', left((r1->'rows'->0)::text, 500), v_act, v_amt; end if;
  out := out || jsonb_build_object('S', jsonb_build_object('d74', r1->'counts', 'reader_job', r2->'counts', 'kept', v_amt,
           'incoming', r1->'rows'->0->'incoming'->>'captured_at', 'newest', r1->'rows'->0->'newest'->>'captured_at'));

  -- (N) a truly newer page still replaces (L active; the 17 Dec copy with another amount)
  rn := security.native_fee_admit_v1(jsonb_build_array(jsonb_build_object('course_id', v_course, 'fee_year', d17.fee_year, 'audience', d17.audience,
          'fee_type', d17.fee_type, 'amount', d17.amount + 1, 'period', 'year', 'currency_code', d17.currency_code, 'source_id', d17.source_id,
          'source_fee_key', d17.source_fee_key, 'evidence_id', d17.evidence_id)), null, 'reader_job:s2221-db-test');
  select amount into v_amt from catalogue.course_fees where course_id = v_course and fee_year = l.fee_year and status = 'active' and fee_type = l.fee_type;
  if rn->'rows'->0->>'outcome' <> 'admitted' or v_amt <> d17.amount + 1 then raise exception 's2221 (N): % (amount %)', rn->'counts', v_amt; end if;
  out := out || jsonb_build_object('N', jsonb_build_object('counts', rn->'counts', 'amount', v_amt));

  -- (W) a withdrawn newer row does not block (L active, D2 and D17 withdrawn)
  update catalogue.course_fees set status = 'superseded' where course_id = v_course and fee_year = l.fee_year and fee_type = l.fee_type and status = 'active';
  update catalogue.course_fees set amount = d17.amount where id = v_d17;
  update catalogue.course_fees set status = 'inactive' where id in (v_d2, v_d17);
  update catalogue.course_fees set status = 'active' where id = v_l;
  if (select count(*) from catalogue.course_fees where id = any (v_all) and status = 'inactive') <> 2 then raise exception 's2221 (W) setup'; end if;
  rw := security.native_fee_admit_v1(jsonb_build_array(jsonb_build_object('course_id', v_course, 'fee_year', p11.fee_year, 'audience', p11.audience,
          'fee_type', p11.fee_type, 'amount', p11.amount, 'period', 'year', 'currency_code', p11.currency_code, 'source_id', p11.source_id,
          'source_fee_key', p11.source_fee_key, 'evidence_id', p11.evidence_id)), null, 'reader_job:s2221-db-test');
  select amount into v_amt from catalogue.course_fees where course_id = v_course and fee_year = l.fee_year and status = 'active' and fee_type = l.fee_type;
  if rw->'rows'->0->>'outcome' <> 'admitted' or v_amt <> p11.amount then raise exception 's2221 (W): % (amount %)', rw->'counts', v_amt; end if;
  out := out || jsonb_build_object('W', jsonb_build_object('counts', rw->'counts', 'amount', v_amt));

  -- (E) equal amounts stay unchanged (rows as live: D17 active, the others superseded)
  update catalogue.course_fees set status = 'superseded' where id = any (v_all) and status in ('active', 'inactive');
  update catalogue.course_fees set status = 'active' where id = v_d17;
  re1 := security.native_fee_admit_v1(jsonb_build_array(jsonb_build_object('course_id', v_course, 'fee_year', l.fee_year, 'audience', l.audience,
          'fee_type', l.fee_type, 'amount', l.amount, 'period', 'year', 'currency_code', l.currency_code, 'source_id', l.source_id,
          'source_fee_key', l.source_fee_key, 'evidence_id', l.evidence_id)), null, 'd74:s2221-db-test');
  re2 := security.native_fee_admit_v1(jsonb_build_array(jsonb_build_object('course_id', v_course, 'fee_year', p11.fee_year, 'audience', p11.audience,
          'fee_type', p11.fee_type, 'amount', p11.amount, 'period', 'year', 'currency_code', p11.currency_code, 'source_id', p11.source_id,
          'source_fee_key', p11.source_fee_key, 'evidence_id', p11.evidence_id)), null, 'reader_job:s2221-db-test');
  select id, amount into v_act, v_amt from catalogue.course_fees where course_id = v_course and fee_year = l.fee_year and status = 'active' and fee_type = l.fee_type;
  if l.amount <> d17.amount or re1->'counts' <> '{"unchanged": 1}'::jsonb or re2->'counts' <> '{"held:newer_copy_held": 1}'::jsonb
     or re2->'rows'->0->'newest'->>'evidence_id' <> d17.evidence_id::text or v_act <> v_d17 or v_amt <> d17.amount then
    raise exception 's2221 (E): % / % (active %, amount %)', re1->'counts', re2->'counts', v_act, v_amt; end if;
  update catalogue.course_fees set status = 'superseded' where id = v_d17;
  update catalogue.course_fees set status = 'active' where id = v_d2;
  re3 := security.native_fee_admit_v1(jsonb_build_array(jsonb_build_object('course_id', v_course, 'fee_year', p11.fee_year, 'audience', p11.audience,
          'fee_type', p11.fee_type, 'amount', p11.amount, 'period', 'year', 'currency_code', p11.currency_code, 'source_id', p11.source_id,
          'source_fee_key', p11.source_fee_key, 'evidence_id', p11.evidence_id)), null, 'reader_job:s2221-db-test');
  select id, amount into v_act, v_amt from catalogue.course_fees where course_id = v_course and fee_year = l.fee_year and status = 'active' and fee_type = l.fee_type;
  if re3->'counts' <> '{"unchanged:newer_copy_kept": 1}'::jsonb or v_act <> v_d2 or v_amt <> d2.amount then
    raise exception 's2221 (E) same address: % (active %, amount %)', re3->'counts', v_act, v_amt; end if;
  out := out || jsonb_build_object('E', jsonb_build_object('list_again', re1->'counts', 'old_page_again_slash', re2->'counts', 'old_page_again_same_address', re3->'counts'));

  -- (D) the page and the list disagree, neither newest (L active; D2 and D17 hold the 2 Nov amount)
  update catalogue.course_fees set status = 'superseded' where id in (v_d2, v_d17);
  update catalogue.course_fees set amount = p11.amount where id in (v_d2, v_d17);
  update catalogue.course_fees set status = 'active' where id = v_l;
  if (select count(*) from catalogue.course_fees where id in (v_d2, v_d17) and amount = p11.amount and status = 'superseded') <> 2 then raise exception 's2221 (D) setup'; end if;
  rd := security.native_fee_admit_v1(jsonb_build_array(jsonb_build_object('course_id', v_course, 'fee_year', p11.fee_year, 'audience', p11.audience,
          'fee_type', p11.fee_type, 'amount', p11.amount, 'period', 'year', 'currency_code', p11.currency_code, 'source_id', p11.source_id,
          'source_fee_key', p11.source_fee_key, 'evidence_id', p11.evidence_id)), null, 'reader_job:s2221-db-test');
  select id, amount into v_act, v_amt from catalogue.course_fees where course_id = v_course and fee_year = l.fee_year and status = 'active' and fee_type = l.fee_type;
  if rd->'counts' <> '{"held:page_and_list_disagree": 1}'::jsonb or v_act <> v_l or v_amt <> l.amount or rd->'rows'->0->'active'->>'fee_id' <> v_l::text then
    raise exception 's2221 (D): % (active %, amount %)', left((rd->'rows'->0)::text, 500), v_act, v_amt; end if;
  out := out || jsonb_build_object('D', jsonb_build_object('counts', rd->'counts', 'kept', v_amt));

  -- (F) the fee-list writer, no 2027 fee active (D2 and D17 back to their own amounts)
  update catalogue.course_fees set amount = d2.amount where id = v_d2;
  update catalogue.course_fees set amount = d17.amount where id = v_d17;
  update catalogue.course_fees set status = 'superseded' where course_id = v_course and fee_type = l.fee_type and status = 'active';
  select upper(btrim(cr.registration_code)) into v_cricos from catalogue.course_registrations cr where cr.course_id = v_course and lower(cr.scheme) = 'cricos' limit 1;
  select fr.schedule_key, fr.provider_cricos, e.storage_path, e.source_url, e.content_hash into ev
    from pipeline.evidence_artifacts e join pipeline.fee_schedule_registrations fr on fr.url = e.source_url and fr.fee_year = l.fee_year and fr.state = 'active'
   where e.id = l.evidence_id limit 1;
  if ev.schedule_key is null or v_cricos is null then raise exception 's2221 (F) setup: no active list registration for the list copy'; end if;
  rf1 := public.svc_fee_schedule_apply(ev.provider_cricos, l.fee_year, ev.storage_path, ev.source_url, ev.content_hash, ev.schedule_key,
           jsonb_build_array(jsonb_build_object('course_cricos', v_cricos, 'title', '', 'amount', p11.amount)));
  rf2 := public.svc_fee_schedule_apply(ev.provider_cricos, l.fee_year, ev.storage_path, ev.source_url, ev.content_hash, ev.schedule_key,
           jsonb_build_array(jsonb_build_object('course_cricos', v_cricos, 'title', '', 'amount', d17.amount)));
  if coalesce((rf1->>'applied')::int, -1) <> 0 or rf1->'skipped_detail'->0->>'reason' <> 'newer_copy_held'
     or rf1->'skipped_detail'->0->'newest'->>'evidence_id' <> d17.evidence_id::text
     or exists (select 1 from jsonb_array_elements(coalesce(rf2->'skipped_detail', '[]'::jsonb)) s where s->>'reason' in ('newer_copy_held', 'page_and_list_disagree')) then
    raise exception 's2221 (F): % / %', left(rf1::text, 600), left(rf2::text, 600); end if;
  out := out || jsonb_build_object('F', jsonb_build_object('older_list_amount', rf1->'skipped_detail'->0->>'reason', 'newest_amount_applied', rf2->'applied',
           'newest_amount_skipped', rf2->'skipped_detail'));

  -- (C)
  select count(*) into n_other1 from catalogue.course_fees where status = 'active' and course_id <> v_course;
  if n_other1 <> n_other0 then raise exception 's2221 (C): active fees outside the course moved (% to %)', n_other0, n_other1; end if;
  if security.pilot_write_validator_md5_v1() is distinct from '1c92e4add6b3bc266114261881856a20' then raise exception 's2221 (C): the validator md5 moved'; end if;
  if security.d74_build_key_v1() is distinct from '719137ef2ba5062606911eb48a9f99fa' then raise exception 's2221 (C): the D74 build key moved'; end if;
  raise exception 'CF-DBTEST-PASSED s2221: % C validator 1c92e4ad, build key 719137ef, active fees elsewhere % unchanged', out, n_other1;
end $t$;
