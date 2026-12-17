-- Guards: CF-247 s2001 Engine-IntakeScopedDeadline part 2 (admin #3471): D74's own deadline proof judges each application round the container read with
-- D74's own checks and binds it only to the intake its clause names; an unscoped date of a university with due phrases is held; a university without
-- them is judged as before. One rolled-back transaction after the migration. Prints PASS/FAIL lines.
begin;
create temp table s2001_pages (evidence_id uuid, course_id uuid, content_hash text, storage_path text, evidence_sha256 text, source_url text, bound boolean, output jsonb, printed text) on commit drop;
do $g$ begin execute 'grant select on s2001_pages to postgres'; exception when others then null; end $g$;
create or replace function security.d74_course_pages_v1(p_provider uuid, p_job uuid)
 returns table(evidence_id uuid, output jsonb, content_hash text, source_url text, storage_path text, evidence_sha256 text, printed text, course_id uuid, bound boolean)
 language sql as $$ select x.evidence_id, x.output, x.content_hash, x.source_url, x.storage_path, x.evidence_sha256, x.printed, x.course_id, x.bound from s2001_pages x $$;
do $t$
declare p uuid; c uuid; i3 uuid; i7 uuid; s text; n int;
        pg_text constant text := 'How to apply Start-year (March 2027 intake) applications due 2 January 2027 Mid-year (July 2027) Applications due 31 May 2027 Summer (January 2027) applications due 31 May 2027 applications close 2 January 2027';
begin
  select x.provider_id, x.id into p, c from catalogue.courses x where x.lifecycle_status = 'active'
     and not exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = x.id) order by x.id limit 1;
  update catalogue.course_intakes set status = 'superseded' where course_id = c and status = 'active';
  insert into catalogue.course_intakes (course_id, intake_year, start_date, intake_label, status) values (c, 2027, '2027-03-01', 'Semester 1', 'active') returning id into i3;
  insert into catalogue.course_intakes (course_id, intake_year, start_date, intake_label, status) values (c, 2027, '2027-07-26', 'Semester 2', 'active') returning id into i7;
  perform security.reader_rule_set_v1('provider', p, 'intakes', 'date_formats', '["FMDD FMMonth YYYY"]'::jsonb, 's2001 fixture');
  insert into s2001_pages values (gen_random_uuid(), c, 'h1', 'fx/1', 'h1', 'https://uni.invalid/c/how-to-apply', true,
    jsonb_build_object('international_view', true, 'closing_date', jsonb_build_object('date', '2027-01-02', 'quote', 'applications close 2 January 2027'),
      'd74_proof', jsonb_build_object('rows', jsonb_build_array(jsonb_build_object('field', 'deadline', 'rows', jsonb_build_array(
        jsonb_build_object('ordinal', 2, 'fact', jsonb_build_object('date', '2027-01-02', 'quote', 'Start-year (March 2027 intake) applications due 2 January 2027', 'intake_year', 2027, 'intake_month', 3)),
        jsonb_build_object('ordinal', 3, 'fact', jsonb_build_object('date', '2027-05-31', 'quote', 'Mid-year (July 2027) Applications due 31 May 2027', 'intake_year', 2027, 'intake_month', 7)),
        jsonb_build_object('ordinal', 4, 'fact', jsonb_build_object('date', '2027-05-31', 'quote', 'Summer (January 2027) applications due 31 May 2027', 'intake_year', 2027, 'intake_month', 1)))))) ),
    pg_text);

  -- 1. without due phrases: judged exactly as before (only the unscoped date, no round rows)
  perform security.reader_rule_set_v1('provider', p, 'intakes', 'deadline_due_phrases', null, 's2001 fixture: none');
  select string_agg(x.row_number || ':' || x.reason, ',' order by x.row_number) into s from security.d74_deadline_proofs_v1(p, gen_random_uuid(), 2027) x where x.row_number < 1000;
  select count(*) into n from security.d74_deadline_proofs_v1(p, gen_random_uuid(), 2027) x where x.reason = 'DEADLINE_NOT_SCOPED_TO_INTAKE';
  if s = '1:ROW_VERIFIED' and n = 0 then raise notice 'PASS 1 a university without due phrases keeps its unscoped judgement'; else raise notice 'FAIL 1 % %', s, n; end if;

  -- 2-4. with due phrases
  perform security.reader_rule_set_v1('provider', p, 'intakes', 'deadline_due_phrases', '["applications? due"]'::jsonb, 's2001 fixture');
  select string_agg(x.row_number || ':' || x.reason || ':' || coalesce(x.intake_id::text, '-') || ':' || x.deadline, ',' order by x.row_number) into s
    from security.d74_deadline_proofs_v1(p, gen_random_uuid(), 2027) x;
  if s like '1:DEADLINE_NOT_SCOPED_TO_INTAKE:%' then raise notice 'PASS 2 the unscoped date of a university with due phrases is held'; else raise notice 'FAIL 2 %', s; end if;
  if s like '%2001:ROW_VERIFIED:' || i3 || ':2027-01-02%' and s like '%3001:ROW_VERIFIED:' || i7 || ':2027-05-31%'
    then raise notice 'PASS 3 each round binds only to the intake its clause names'; else raise notice 'FAIL 3 %', s; end if;
  if s like '%4001:DEADLINE_INTAKE_NOT_HELD:-%' then raise notice 'PASS 4 a round whose intake is not held stays held'; else raise notice 'FAIL 4 %', s; end if;

  -- 5. D74's own checks: a round whose quote is not on the stored page is held
  update s2001_pages set printed = 'How to apply Start-year (March 2027 intake) applications due 2 January 2027';
  select string_agg(x.row_number || ':' || x.reason, ',' order by x.row_number) into s from security.d74_deadline_proofs_v1(p, gen_random_uuid(), 2027) x where x.row_number >= 1000;
  if s = '2001:ROW_VERIFIED,3001:QUOTE_NOT_ON_PAGE,4001:QUOTE_NOT_ON_PAGE' then raise notice 'PASS 5 D74 checks each round''s quote on the stored page itself'; else raise notice 'FAIL 5 %', s; end if;
end $t$;
rollback;
