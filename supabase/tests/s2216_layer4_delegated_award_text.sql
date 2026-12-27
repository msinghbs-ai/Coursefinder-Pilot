-- Guards: CF-247 s2216 Layer4-DelegatedDecision, the award's own text (COORD-S1 release 305 §2; inside the approved name Layer4-DelegatedDecision). Rolled back.
-- The case is release 305 §2's: award 891d08f5, whose page prints "up to 30%" while its headline reads as a flat 30%. The quote is read from the
-- award's own stored copy inside this transaction (the reader's page text), not typed here.
--   (A) award_text with a quote that says "up to": award_value_text set, award_value_is_maximum true, the label reads "Up to …"; every linked active
--       course is published in the same step and a linked course's search document shows the maximum; the courses with their own rate keep
--       their saving; the receipt holds before, after and the publish;
--   (B) its reverse: text, flag and label back as they were, published again, the search document no longer shows the maximum;
--   (C) a quote that does not say "up to" sets the text and leaves the flag as it was; reversed;
--   (D) refusals: a text the quote does not print (QUOTE_DOES_NOT_PRINT_THE_TEXT); a quote not on the copy (QUOTE_NOT_ON_COPY); no text;
--   (E) the other kinds keep their contract: an unknown kind is refused naming award_text among the kinds.
-- Ends with CF-DBTEST-PASSED and the outcomes. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects created by this file.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare
  v_s uuid; v_ev uuid; v_page text; v_quote text; v_quote2 text; v_text0 text; v_max0 boolean; v_label0 text; v_course uuid;
  v_kept0 int; v_kept1 int; r jsonb; v_rec bigint; t0 timestamptz := now(); v_out text := ''; v_n int;
begin
  select s.id, s.evidence_id, s.award_value_text, s.award_value_is_maximum, scholarship.value_label(s.id) into v_s, v_ev, v_text0, v_max0, v_label0
    from scholarship.scholarships s where s.id::text like '891d08f5-%';
  if v_s is null then raise exception 's2216 fixture: award 891d08f5 is not held'; end if;
  if v_max0 then raise exception 's2216 fixture: the award is already a maximum'; end if;
  select regexp_replace(r.output ->> 'text', '\s+', ' ', 'g') into v_page from pipeline.reader_job_results r join pipeline.evidence_artifacts e on e.id = r.evidence_id
   where r.evidence_id = v_ev and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash order by r.recorded_at desc limit 1;
  v_quote := substring(v_page from '(?i)(up to [0-9]+% off tuition fees)');
  v_quote2 := btrim(substring(v_page from '(?i)([0-9]+%, [0-9]+% or [0-9]+% [^.]{8,60})'));
  if v_quote is null or v_quote2 is null then raise exception 's2216 fixture: the stored copy does not print the expected passages'; end if;
  select m.course_id into v_course from scholarship.course_mappings m join catalogue.courses c on c.id = m.course_id and c.lifecycle_status = 'active'
   where m.scholarship_id = v_s and m.mapping_state = 'mapped' and not exists (select 1 from scholarship.course_tier_assignments a where a.mapping_id = m.id)
   order by m.course_id limit 1;
  select count(*) into v_kept0 from scholarship.course_financial_calculations f join scholarship.course_tier_assignments a on a.mapping_id = f.mapping_id
   where f.scholarship_id = v_s and f.calculation_status = 'calculated';

  -- (A) "up to"
  r := security.delegated_scholarship_decide_v1('award_text',
         jsonb_build_array(jsonb_build_object('scholarship_id', v_s, 'rule', 1, 'evidence_id', v_ev, 'quote', v_quote, 'text', v_quote)),
         's2216 test: the page prints up to', 's2216 rolled-back test');
  if (r->>'decided')::int <> 1 then raise exception 's2216 (A): %', r; end if;
  v_rec := (r#>>'{items,0,receipt}')::bigint;
  if not exists (select 1 from scholarship.scholarships s where s.id = v_s and s.award_value_text = v_quote and s.award_value_is_maximum)
     or scholarship.value_label(v_s) not like 'Up to %' then
    raise exception 's2216 (A): the award was not set: %', scholarship.value_label(v_s); end if;
  if not coalesce((select d.detail->'after' ? 'published' and d.detail->'after' ? 'savings' from pipeline.admin_control_events d where d.id = v_rec), false)
     or (select d.detail#>>'{before,label}' from pipeline.admin_control_events d where d.id = v_rec) is distinct from v_label0 then
    raise exception 's2216 (A): the receipt does not hold the label before and the publish'; end if;
  if not exists (select 1 from search.course_documents d, jsonb_array_elements(coalesce(d.scholarship_options, '[]'::jsonb)) o
                  where d.course_id = v_course and d.generated_at >= t0 and o->>'name' = (select s.name from scholarship.scholarships s where s.id = v_s)
                    and (o->>'is_maximum')::boolean and o->>'award_value_text' like 'Up to %') then
    raise exception 's2216 (A): the search document does not show the maximum'; end if;
  select count(*) into v_kept1 from scholarship.course_financial_calculations f join scholarship.course_tier_assignments a on a.mapping_id = f.mapping_id
   where f.scholarship_id = v_s and f.calculation_status = 'calculated';
  if v_kept1 <> v_kept0 then raise exception 's2216 (A): courses with their own rate lost their saving (% then %)', v_kept0, v_kept1; end if;
  v_out := v_out || 'A up to: ' || scholarship.value_label(v_s) || ', published, ' || v_kept1 || ' own-rate savings kept; ';

  -- (B) reverse
  r := security.delegated_scholarship_reverse_v1(v_rec, 's2216 test reverse', 's2216 rolled-back test');
  if not exists (select 1 from scholarship.scholarships s where s.id = v_s and s.award_value_text is not distinct from v_text0 and s.award_value_is_maximum = v_max0)
     or scholarship.value_label(v_s) is distinct from v_label0 then
    raise exception 's2216 (B): not restored: %', r; end if;
  if exists (select 1 from search.course_documents d, jsonb_array_elements(coalesce(d.scholarship_options, '[]'::jsonb)) o
              where d.course_id = v_course and o->>'name' = (select s.name from scholarship.scholarships s where s.id = v_s) and (o->>'is_maximum')::boolean) then
    raise exception 's2216 (B): the search document still shows the maximum'; end if;
  v_out := v_out || 'B reversed: ' || v_label0 || '; ';

  -- (C) a quote without "up to": the text is set, the flag stays
  r := security.delegated_scholarship_decide_v1('award_text',
         jsonb_build_array(jsonb_build_object('scholarship_id', v_s, 'rule', 1, 'evidence_id', v_ev, 'quote', v_quote2, 'text', v_quote2)),
         's2216 test: the tier sentence', 's2216 rolled-back test');
  if (r->>'decided')::int <> 1 or not exists (select 1 from scholarship.scholarships s where s.id = v_s and s.award_value_text = v_quote2 and s.award_value_is_maximum = v_max0) then
    raise exception 's2216 (C): %', r; end if;
  r := security.delegated_scholarship_reverse_v1((r#>>'{items,0,receipt}')::bigint, 's2216 test reverse', 's2216 rolled-back test');
  if not exists (select 1 from scholarship.scholarships s where s.id = v_s and s.award_value_text is not distinct from v_text0) then raise exception 's2216 (C) reverse: %', r; end if;
  v_out := v_out || 'C no up to: text set, flag kept, reversed; ';

  -- (D) refusals
  r := security.delegated_scholarship_decide_v1('award_text',
         jsonb_build_array(jsonb_build_object('scholarship_id', v_s, 'rule', 1, 'evidence_id', v_ev, 'quote', v_quote, 'text', 'a text the quote does not print'),
                           jsonb_build_object('scholarship_id', v_s, 'rule', 1, 'evidence_id', v_ev, 'quote', v_quote || ' and words the copy does not hold', 'text', v_quote),
                           jsonb_build_object('scholarship_id', v_s, 'rule', 1, 'evidence_id', v_ev, 'quote', v_quote)),
         's2216 test refusals', 's2216 rolled-back test');
  if (r->>'refused')::int <> 3 or r#>>'{items,0,reason}' not like 'REFUSED: QUOTE_DOES_NOT_PRINT_THE_TEXT%'
     or r#>>'{items,1,reason}' not like 'REFUSED: QUOTE_NOT_ON_COPY%' or r#>>'{items,2,reason}' not like 'INVALID_INPUT: give the award''s text%' then
    raise exception 's2216 (D): %', r; end if;
  if not exists (select 1 from scholarship.scholarships s where s.id = v_s and s.award_value_text is not distinct from v_text0 and s.award_value_is_maximum = v_max0) then
    raise exception 's2216 (D): a refused item changed the award'; end if;
  v_out := v_out || 'D three refusals, nothing changed; ';

  -- (E) the kinds
  begin
    perform security.delegated_scholarship_decide_v1('award_value', jsonb_build_array(jsonb_build_object('scholarship_id', v_s)), 'x', 'y');
    raise exception 's2216 (E): an unknown kind was accepted';
  exception when others then
    if sqlerrm not like 'INVALID_INPUT: kind is scope, country_limit, course_tier or award_text%' then raise; end if;
  end;
  v_out := v_out || 'E kinds named; ';

  raise exception 'CF-DBTEST-PASSED s2216: %', v_out;
end $t$;
