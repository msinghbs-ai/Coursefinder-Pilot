-- CF-247 s2183 Untether-Equivalence (COORD-S1 release 192 §3; acceptance case T10): the malformed-reading migration measured on live rows, rolled
-- back. No university, address, course code, amount or year is written here.
--   (a) definitions: Admit now no longer casts a fee year, amount, start date or start year inside the job's query without checking its form.
--   (b) live readings of the last 7 days (the 21-day count is release 192 §3's): fee readings whose year or amount is malformed, and start readings whose date or year is malformed (release
--       192 §3 says none): so the change moves no live outcome.
--   (c) nothing moves: active fee and start counts are the same at the start and at the end of the test.
-- Ends with CF-DBTEST-PASSED and the measures. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare out jsonb; f0 bigint; i0 bigint; f1 bigint; i1 bigint; fd text; idf text; mf bigint; mi bigint;
begin
  select count(*) into f0 from catalogue.course_fees where status = 'active';
  select count(*) into i0 from catalogue.course_intakes where status = 'active';
  -- (a)
  fd := pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure);
  idf := pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure);
  if fd not like '%and (r.output->''fee''->>''year'') ~ ''^[0-9]{4}$''%' or fd not like '%''malformed_readings''%' then
    raise exception 's2183 (a): the fee writer still reads a malformed year or amount into the job query'; end if;
  if idf like '%(x.v->>''date'')::date d,%' or idf not like '%''malformed_reading''%' then
    raise exception 's2183 (a): the start date writer still casts a malformed date inside the job query'; end if;
  -- (b)
  select count(*) into mf from pipeline.reader_job_item_results r
   where r.recorded_at > now() - interval '7 days' and r.status = 'ok' and jsonb_typeof(r.output->'fee') = 'object' and (r.output->'fee'->>'year') is not null  -- fixed: the measuring window
     and (r.output->'fee'->>'year' !~ '^[0-9]{4}$' or r.output->'fee'->>'amount' !~ '^[0-9]{1,9}([.][0-9]{1,2})?$');
  select count(*) into mi from pipeline.reader_job_item_results r
   cross join lateral jsonb_array_elements(case when jsonb_typeof(r.output->'intakes') = 'array' then r.output->'intakes' else '[]'::jsonb end) x(v)
   where r.recorded_at > now() - interval '7 days' and r.status = 'ok'  -- fixed: the measuring window
     and ((x.v->>'date' is not null and not pg_input_is_valid(x.v->>'date', 'date')) or (x.v->>'year' is not null and not pg_input_is_valid(x.v->>'year', 'integer')));
  -- (c)
  select count(*) into f1 from catalogue.course_fees where status = 'active';
  select count(*) into i1 from catalogue.course_intakes where status = 'active';
  if f1 <> f0 or i1 <> i0 then raise exception 's2183 (c): active counts moved'; end if;
  out := jsonb_build_object('a', 'both writers check the form first', 'b', jsonb_build_object('malformed_fee_readings_7d', mf, 'malformed_start_readings_7d', mi),
                            'c', jsonb_build_object('active_fees', f1, 'active_starts', i1));
  raise exception 'CF-DBTEST-PASSED s2183 %', out;
end $t$;
