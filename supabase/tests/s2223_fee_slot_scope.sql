-- Guards: CF-247 s2223 FeeSlot-NewestHeldCopy fix (COORD-S1 release 319 §2; QA #2626). Run after the migration, then rolled back.
-- The same live slot as s2221 (release 269 §1, chosen by row ids; every amount, address, code and time is read from those rows, none is written here):
--   L  149d76fc  the university's fee list, copy of 28 Sep        P11  9f613c63  the course page, copy of 2 Nov
--   D2 e1c071aa  the course page, copy of 2 Dec                    D17  7d2d7c04  the course page, copy of 17 Dec (newest, another amount)
-- Start from s2221 case (F): no active tuition for the course; D17 (newer, another amount) held as superseded. The list copy of L is applied
-- with P11's amount (older than D17, another amount), so the only right answer is applied 0, skipped newer_copy_held naming both copies.
--   (A) a same-year active fee of ANOTHER audience equal to the list amount (L moved to audience 'domestic'): before s2223 it stood in for the
--       international slot and the write went ahead; now applied 0, newer_copy_held, no active international fee, the other audience's row kept.
--   (B) an active international fee with NO year (L undated): before s2223 the unknown comparison skipped the test; now the same answer.
--   (G) controls: with the undated row still active, the newest copy's amount is not held by the shared test; an earlier-year row of another
--       audience is never superseded by the international list (the supersede keeps to the international slot).
--   (C) the validator's qualified set, the D74 build key and the active fee count outside this course are unchanged.
-- Every assertion is null-safe (is distinct from). Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v_l uuid := '149d76fc-913d-4cc2-843a-ce91c2152515'; v_p11 uuid := '9f613c63-bae9-4475-935c-8f2c03aa070d';
  v_d2 uuid := 'e1c071aa-e569-4185-9cbc-d297bb083b0a'; v_d17 uuid := '7d2d7c04-6169-472d-aa08-1a1ced52cad6';
  l catalogue.course_fees; p11 catalogue.course_fees; d2 catalogue.course_fees; d17 catalogue.course_fees;
  v_course uuid; v_cricos text; ev record; ra jsonb; rb jsonb; rg1 jsonb; rg2 jsonb; s jsonb; v_vmd5 text; v_bkey text;
  n_other0 bigint; n_other1 bigint; n_intl int; v_st text; fd text; out jsonb := '{}'::jsonb;
begin
  select * into l from catalogue.course_fees where id = v_l;  select * into p11 from catalogue.course_fees where id = v_p11;
  select * into d2 from catalogue.course_fees where id = v_d2; select * into d17 from catalogue.course_fees where id = v_d17;
  v_course := l.course_id;
  if l.id is null or p11.id is null or d2.id is null or d17.id is null or p11.course_id is distinct from v_course or d17.course_id is distinct from v_course
     or l.amount = p11.amount or d17.amount = p11.amount or l.audience is distinct from 'international' then
    raise exception 's2223 setup: the four rows are not the slot release 269 names'; end if;
  v_vmd5 := security.pilot_write_validator_md5_v1(); v_bkey := security.d74_build_key_v1();
  select count(*) into n_other0 from catalogue.course_fees where status = 'active' and course_id <> v_course;
  fd := pg_get_functiondef('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure);
  if fd not like '%f.audience=''international'' and coalesce(f.status,''active'')=''active'' order by f.fee_year desc nulls last limit 1) cur%'
     or fd not like '%if not coalesce(r.cur is not null and (r.cur->>''fee_year'')::int = p_fee_year, false) then%' then
    raise exception 's2223: the fee-list writer is not the s2223 body'; end if;

  -- setup as s2221 (F): every active tuition row of the course superseded; the list registration of L's copy
  update catalogue.course_fees set status = 'superseded' where course_id = v_course and fee_type = l.fee_type and status = 'active';
  select upper(btrim(cr.registration_code)) into v_cricos from catalogue.course_registrations cr where cr.course_id = v_course and lower(cr.scheme) = 'cricos' limit 1;
  select fr.schedule_key, fr.provider_cricos, e.storage_path, e.source_url, e.content_hash into ev
    from pipeline.evidence_artifacts e join pipeline.fee_schedule_registrations fr on fr.url = e.source_url and fr.fee_year = l.fee_year and fr.state = 'active'
   where e.id = l.evidence_id limit 1;
  if ev.schedule_key is null or v_cricos is null then raise exception 's2223 setup: no active list registration for the list copy'; end if;

  -- (A) a same-year active fee of another audience, equal to the list amount
  update catalogue.course_fees set audience = 'domestic', amount = p11.amount, status = 'active' where id = v_l;
  ra := public.svc_fee_schedule_apply(ev.provider_cricos, l.fee_year, ev.storage_path, ev.source_url, ev.content_hash, ev.schedule_key,
          jsonb_build_array(jsonb_build_object('course_cricos', v_cricos, 'title', '', 'amount', p11.amount)));
  s := ra->'skipped_detail'->0;
  select count(*) into n_intl from catalogue.course_fees where course_id = v_course and fee_year = l.fee_year and audience = 'international'
     and fee_type = l.fee_type and status = 'active';
  select status into v_st from catalogue.course_fees where id = v_l;
  if (ra->>'applied')::int is distinct from 0 or s->>'reason' is distinct from 'newer_copy_held'
     or s->'newest'->>'evidence_id' is distinct from d17.evidence_id::text or s->'incoming'->>'evidence_id' is distinct from ra->>'evidence_id'
     or (s->'incoming'->>'amount')::numeric is distinct from p11.amount or n_intl is distinct from 0 or v_st is distinct from 'active' then
    raise exception 's2223 (A): % (active international %, other audience row %)', left(ra::text, 700), n_intl, v_st; end if;
  out := out || jsonb_build_object('A', jsonb_build_object('applied', ra->'applied', 'reason', s->>'reason', 'incoming', s->'incoming'->>'captured_at',
           'newest', s->'newest'->>'captured_at', 'other_audience_row', v_st));

  -- (B) an active international fee with no year
  update catalogue.course_fees set audience = 'international', fee_year = null where id = v_l;
  rb := public.svc_fee_schedule_apply(ev.provider_cricos, l.fee_year, ev.storage_path, ev.source_url, ev.content_hash, ev.schedule_key,
          jsonb_build_array(jsonb_build_object('course_cricos', v_cricos, 'title', '', 'amount', p11.amount)));
  s := rb->'skipped_detail'->0;
  select count(*) into n_intl from catalogue.course_fees where course_id = v_course and fee_year = l.fee_year and audience = 'international'
     and fee_type = l.fee_type and status = 'active';
  select status into v_st from catalogue.course_fees where id = v_l;
  if (rb->>'applied')::int is distinct from 0 or s->>'reason' is distinct from 'newer_copy_held'
     or s->'newest'->>'evidence_id' is distinct from d17.evidence_id::text or s->'incoming'->>'evidence_id' is distinct from rb->>'evidence_id'
     or n_intl is distinct from 0 or v_st is distinct from 'active' then
    raise exception 's2223 (B): % (active international of the year %, undated row %)', left(rb::text, 700), n_intl, v_st; end if;
  out := out || jsonb_build_object('B', jsonb_build_object('applied', rb->'applied', 'reason', s->>'reason', 'undated_row', v_st));

  -- (G1) control: the newest copy's amount, undated row still active, is not held by the shared test
  rg1 := public.svc_fee_schedule_apply(ev.provider_cricos, l.fee_year, ev.storage_path, ev.source_url, ev.content_hash, ev.schedule_key,
           jsonb_build_array(jsonb_build_object('course_cricos', v_cricos, 'title', '', 'amount', d17.amount)));
  if exists (select 1 from jsonb_array_elements(coalesce(rg1->'skipped_detail', '[]'::jsonb)) x where x->>'reason' in ('newer_copy_held', 'page_and_list_disagree'))
     or rg1->>'applied' is null then
    raise exception 's2223 (G1): %', left(rg1::text, 700); end if;
  out := out || jsonb_build_object('G1', jsonb_build_object('applied', rg1->'applied', 'skipped', rg1->'skipped_detail'));

  -- (G2) control: an earlier-year row of another audience is never superseded by the international list
  update catalogue.course_fees set status = 'superseded' where course_id = v_course and fee_type = l.fee_type and status = 'active';
  update catalogue.course_fees set audience = 'domestic', fee_year = l.fee_year - 1, amount = l.amount, status = 'active' where id = v_l;
  rg2 := public.svc_fee_schedule_apply(ev.provider_cricos, l.fee_year, ev.storage_path, ev.source_url, ev.content_hash, ev.schedule_key,
           jsonb_build_array(jsonb_build_object('course_cricos', v_cricos, 'title', '', 'amount', d17.amount)));
  select status into v_st from catalogue.course_fees where id = v_l;
  if (rg2->>'applied')::int is distinct from 1 or v_st is distinct from 'active' or (rg2->>'superseded_older')::int is distinct from 0 then
    raise exception 's2223 (G2): % (other audience row %)', left(rg2::text, 700), v_st; end if;
  out := out || jsonb_build_object('G2', jsonb_build_object('applied', rg2->'applied', 'superseded_older', rg2->'superseded_older', 'other_audience_row', v_st));

  -- (C)
  select count(*) into n_other1 from catalogue.course_fees where status = 'active' and course_id <> v_course;
  if n_other1 is distinct from n_other0 then raise exception 's2223 (C): active fees outside the course moved (% to %)', n_other0, n_other1; end if;
  if security.pilot_write_validator_md5_v1() is distinct from v_vmd5 then raise exception 's2223 (C): the validator md5 moved'; end if;
  if security.d74_build_key_v1() is distinct from v_bkey then raise exception 's2223 (C): the D74 build key moved'; end if;
  raise exception 'CF-DBTEST-PASSED s2223: % C validator %, build key %, active fees elsewhere % unchanged', out, left(v_vmd5, 8), left(v_bkey, 8), n_other1;
end $t$;
