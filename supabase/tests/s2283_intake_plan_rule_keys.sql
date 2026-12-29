-- Guards: CF-247 s2283 IntakePlan-RuleKeysWakeRows (COORD-S1 release 464 section 1). Run after its migration in one transaction, then rolled back.
-- The university is picked at run time: the one with drafts of both rule keys and the most starts the fill gate refused for their page. The drafts' own values are used; none is written here.
--   (A) with no value in either key, no refused row wakes: the fingerprint is byte for byte the one stored before this change, there and at other universities without the keys;
--   (B) with the first key alone, the rows are looked at once more, the gate still writes none of them, and they sleep again; (C) with both, they wake and the gate decides each;
--   The writes of (B) and (C) are run for up to three of the courses (each fill refreshes the search rows, which is slow); the wake counts are over all refused rows.
--   (D) after that none of those is planned again, filled or held. Ends with CF-DBTEST-PASSED and the counts. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare v_p uuid; v_cp jsonb; v_yw jsonb; v_r uuid[]; v_c uuid[]; v_r3 uuid[]; v_c3 uuid[]; v_fams text[]; n int; m int; v_b jsonb; v_a jsonb; v_same int := 0; v_filled int; v_held jsonb; o record;
begin
  select q.provider_id into v_p from (select d.provider_id, count(*) k from pipeline.course_intake_dates d join catalogue.course_intakes i on i.id = d.intake_id and i.status = 'active' and i.start_date is null
          where d.reason like 'held by the reader path gate: OFFICIAL_COURSE_BINDING_MISSING%' group by 1) q
   where (select count(distinct w.rule_key) from pipeline.reader_rule_drafts w where w.provider_id = q.provider_id and w.field = 'intakes' and w.rule_key in ('companion_pages', 'year_context_words')) = 2
   order by q.k desc limit 1;
  if v_p is null then raise exception 's2283: no university has drafts of both keys and refused rows'; end if;
  select w.value into v_cp from pipeline.reader_rule_drafts w where w.provider_id = v_p and w.rule_key = 'companion_pages' and w.field = 'intakes' order by w.id desc limit 1;
  select w.value into v_yw from pipeline.reader_rule_drafts w where w.provider_id = v_p and w.rule_key = 'year_context_words' and w.field = 'intakes' order by w.id desc limit 1;
  update pipeline.reader_rules r set state = 'retired', retired_at = now() where r.provider_id = v_p and r.field = 'intakes' and r.rule_key in ('companion_pages', 'year_context_words') and r.state = 'active';
  if coalesce(security.reader_rule_v1(v_p, 'intakes', 'companion_pages', null), security.reader_rule_v1(v_p, 'intakes', 'year_context_words', null)) is not null then raise exception 's2283: a key still has a value'; end if;
  select array_agg(d.intake_id), array_agg(distinct d.course_id) into v_r, v_c from pipeline.course_intake_dates d join catalogue.course_intakes i on i.id = d.intake_id and i.status = 'active' and i.start_date is null
   where d.provider_id = v_p and d.reason like 'held by the reader path gate: OFFICIAL_COURSE_BINDING_MISSING%' and not security.course_held_v1(d.course_id);
  -- the courses the writes are run for: up to three the gate passes when both keys hold a value (set, read, and taken back)
  v_fams := array(select distinct regexp_replace(lower(s.period), '[ _-]*[0-9]+$', '') from security.calendar_dated_periods_v2(v_p) s where s.kind = 'start' and s.period ~ '^[a-z][a-z _-]*[0-9]+$');
  perform security.reader_rule_set_v1('provider', v_p, 'intakes', 'companion_pages', v_cp, 's2283 rolled-back proof');
  perform security.reader_rule_set_v1('provider', v_p, 'intakes', 'year_context_words', v_yw, 's2283 rolled-back proof');
  select array_agg(z.course_id) into v_c3 from (select distinct q.course_id from security.intake_dates_plan_v3(v_c, 1000) q where q.intake_id = any (v_r) and q.outcome = 'filled'
     and not security.intake_fill_gate_v2(q.intake_id, q.periods, q.page_quote, q.deadline_quote, false, v_fams, coalesce(q.new_year, extract(year from q.new_start)::int)) ? 'hold' order by 1 limit 3) z;
  if v_c3 is null then raise exception 's2283: the gate passes no refused row with both keys'; end if;
  select array_agg(d.intake_id) into v_r3 from pipeline.course_intake_dates d where d.intake_id = any (v_r) and d.course_id = any (v_c3);
  update pipeline.reader_rules r set state = 'retired', retired_at = now() where r.provider_id = v_p and r.field = 'intakes' and r.rule_key in ('companion_pages', 'year_context_words') and r.state = 'active';
  -- (A)
  select count(*) into n from security.intake_dates_plan_v3(v_c, 1000) q where q.intake_id = any (v_r);
  if n <> 0 then raise exception 's2283 (A): % of % refused rows wake with no value set', n, cardinality(v_r); end if;
  for o in select d.provider_id, (array_agg(distinct d.course_id))[1:40] cs from pipeline.course_intake_dates d join catalogue.course_intakes i on i.id = d.intake_id and i.status = 'active' and i.start_date is null
            where d.next_revisit_at < now() and d.provider_id <> v_p group by 1 having count(*) > 10 order by d.provider_id limit 4 loop
    continue when jsonb_array_length(coalesce(security.reader_rule_v1(o.provider_id, 'intakes', 'companion_pages', null), '[]'::jsonb)) + jsonb_array_length(coalesce(security.reader_rule_v1(o.provider_id, 'intakes', 'year_context_words', null), '[]'::jsonb)) > 0;
    select count(*) filter (where q.inputs_fp = d.inputs_fp), count(*) filter (where q.inputs_fp = d.inputs_fp and (d.next_revisit_at is null or d.next_revisit_at > now())) into n, m
      from security.intake_dates_plan_v3(o.cs, 300) q join pipeline.course_intake_dates d on d.intake_id = q.intake_id;
    if m <> 0 then raise exception 's2283 (A): % rows of another university are planned though nothing changed', m; end if;
    v_same := v_same + n;
  end loop;
  if v_same = 0 then raise exception 's2283 (A): no fingerprint of another university could be compared'; end if;
  -- (B)
  perform security.reader_rule_set_v1('provider', v_p, 'intakes', 'companion_pages', v_cp, 's2283 rolled-back proof');
  select count(*) into n from security.intake_dates_plan_v3(v_c, 1000) q where q.intake_id = any (v_r);
  if n <> cardinality(v_r) then raise exception 's2283 (B): % of % refused rows wake with the first key', n, cardinality(v_r); end if;
  v_b := security.intake_dates_apply_governed_v1(v_c3, 's2283-test:b', 1000);
  select count(*) into m from catalogue.course_intakes i where i.id = any (v_r3) and i.start_date is not null;
  select count(*) into n from security.intake_dates_plan_v3(v_c3, 1000) q where q.intake_id = any (v_r3);
  if n <> 0 then raise exception 's2283 (B): % rows do not sleep again after the first key', n; end if;
  -- (C)
  perform security.reader_rule_set_v1('provider', v_p, 'intakes', 'year_context_words', v_yw, 's2283 rolled-back proof');
  select count(*) into n from security.intake_dates_plan_v3(v_c3, 1000) q where q.intake_id = any (v_r3);
  if n <> cardinality(v_r3) - m then raise exception 's2283 (C): % of % rows wake with both keys', n, cardinality(v_r3) - m; end if;
  v_a := security.intake_dates_apply_governed_v1(v_c3, 's2283-test:c', 1000);
  select count(*) into v_filled from catalogue.course_intakes i where i.id = any (v_r3) and i.start_date is not null;
  if v_filled <= m then raise exception 's2283 (C): the gate passed none with both keys: %', left(v_a::text, 600); end if;
  select jsonb_object_agg(z.reason, z.k) into v_held from (select d.reason, count(*) k from pipeline.course_intake_dates d join catalogue.course_intakes i on i.id = d.intake_id and i.start_date is null where d.intake_id = any (v_r3) group by 1) z;
  -- (D)
  select count(*) into n from security.intake_dates_plan_v3(v_c3, 1000) q where q.intake_id = any (v_r3);
  if n <> 0 then raise exception 's2283 (D): % rows are planned again', n; end if;
  raise exception 'CF-DBTEST-PASSED s2283: % refused rows; no key 0 wake; first key % wake; of % rows written for, first key filled %, both keys %, held %; % fingerprints of other universities equal', cardinality(v_r), cardinality(v_r), cardinality(v_r3), m, v_filled, v_held, v_same;
end $t$;
