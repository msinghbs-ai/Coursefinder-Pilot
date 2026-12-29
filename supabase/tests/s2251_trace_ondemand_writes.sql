-- Guards: CF-247 s2251 Trace-OnDemandWrites (COORD-S1 release 397 §2). Run after the migration, then rolled back; it only reads.
--   (A) the fixture of the release, Curtin 0100023, field intakes: both 2027 starts written by Admit now are in "writes" and in "attempts", last verified
--       is the write's own time, and the finding of 19 December is overtaken by the receipt, not open;
--   (B) for the newest 25 receipts of each on-demand action of the last 10 days, the trace of that course and field shows the field's newest receipt
--       first, with its stored copy, and never dates "last verified" before a held, not invalid write;
--   (C) a write that took a value out, or whose row is no longer active, is "withdrawn", never "filled";
--   (D) every other key of the trace is still there; a field with no receipt has an empty "writes" and nothing overtaken;
--   (E) the time a course's whole trace takes.
-- Ends with CF-DBTEST-PASSED and the figures. No write, no temporary objects (scripts/ci/db-test.sh rolls back).
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  c uuid; f jsonb; r record; w jsonb; v_out text := ''; v_n int := 0; v_withdrawn int := 0; v_over int := 0; v_not_newest int := 0; v_top bigint; v_new jsonb; t timestamptz; v_ms int; v_bad text;
begin
  select r1.course_id into strict c from catalogue.course_registrations r1 where r1.registration_code = '0100023';
  f := security.pim_record_trace_v1(c, 'intakes', false)->'fields'->0;
  if (select count(*) from jsonb_array_elements(f->'writes') x where x->>'action' = 'admit_now_intake_fill' and x->'value'->>'intake_year' = '2027' and x->>'row_status' = 'active') <> 2
     or (select count(*) from jsonb_array_elements(f->'attempts') x where x->>'state' = 'filled' and x->>'source' = 'admit_now_intake_fill' and x->>'evidence_id' is not null) <> 2 then
    raise exception 's2251 (A): the two starts are not in the trace: %', left(f::text, 1500); end if;
  if (f->'state'->'freshness'->>'last_verified_at')::timestamptz is distinct from (f->'writes'->0->>'at')::timestamptz or f->'absence' <> 'null'::jsonb
     or f->'absence_overtaken'->'overtaken_by_receipt' is distinct from f->'writes'->0->'receipt_id' then
    raise exception 's2251 (A): last verified or the overtaken finding: % / % / %', f->'state', f->'absence', f->'absence_overtaken'; end if;
  v_out := format('fixture: last verified %s, attempts %s, overtaken "%s"', f->'state'->'freshness'->>'last_verified_at', (select string_agg(x->>'state' || ' ' || (x->>'source') || ' ' || (x->>'reason'), ' / ')
             from jsonb_array_elements(f->'attempts') x where x ? 'receipt_id'), f->'absence_overtaken'->>'reason');
  if jsonb_typeof(f->'diagnosis') <> 'object' or not (f ?& array['field', 'label', 'producer', 'state', 'attempts', 'absence', 'layer4', 'history', 'consumer_field', 'diagnosis', 'audience']) then
    raise exception 's2251 (D): a key of the trace is gone'; end if;

  for r in
    select q.* from (
      select e.id, e.action, (e.detail->>'course_id')::uuid course_id,
             case when e.detail->>'field' = 'description' then 'description' when e.detail->>'field' = 'application_deadline' then 'deadline'
                  when e.detail->>'table' = 'catalogue.course_intakes' then 'intakes' when e.detail->>'table' = 'catalogue.course_fees' then 'provider_tuition' else 'official_url' end fld,
             row_number() over (partition by e.action, e.detail->>'field' order by e.id desc) rn
        from pipeline.admin_control_events e
       where e.created_at >= now() - interval '10 days' and e.detail->>'contract' = 'pilot_write_v1' and e.area in ('intakes', 'fees', 'course_links', 'courses')
         and e.detail->>'table' in ('catalogue.course_intakes', 'catalogue.course_fees', 'catalogue.course_links', 'catalogue.courses+catalogue.course_links', 'catalogue.courses')) q
     where q.rn <= 25
  loop
    f := security.pim_record_trace_v1(r.course_id, r.fld, false)->'fields'->0;
    v_n := v_n + 1;
    v_top := (f->'writes'->0->>'receipt_id')::bigint;
    if v_top is null or v_top < r.id or f->'writes'->0->>'evidence_id' is null then raise exception 's2251 (B): receipt % (%, %) is not shown: %', r.id, r.action, r.fld, left((f->'writes')::text, 800); end if;
    if v_top > r.id then v_not_newest := v_not_newest + 1; end if;
    select x into v_new from jsonb_array_elements(f->'writes') x where x->>'row_status' = 'active' and not (x->>'took_out')::boolean and coalesce(x->'validator'->>'state', '') <> 'invalid'
     order by (x->>'receipt_id')::bigint desc limit 1;
    if v_new is not null and f->'state'->>'completeness' = 'verified' and coalesce((f->'state'->'freshness'->>'last_verified_at')::timestamptz, '-infinity') < (v_new->>'at')::timestamptz then
      raise exception 's2251 (B): last verified is before the write % of %', v_new->>'receipt_id', r.fld; end if;
    if exists (select 1 from jsonb_array_elements(f->'attempts') x join jsonb_array_elements(f->'writes') y on y->'receipt_id' = x->'receipt_id'
                where (x->>'state' = 'filled') is distinct from (y->>'row_status' = 'active' and not (y->>'took_out')::boolean)) then raise exception 's2251 (C): receipt % is shown in the wrong state', r.id; end if;
    v_withdrawn := v_withdrawn + (select count(*) from jsonb_array_elements(f->'attempts') x where x->>'state' = 'withdrawn');
    if f->'absence_overtaken' <> 'null'::jsonb then v_over := v_over + 1; end if;
  end loop;

  t := clock_timestamp();
  w := security.pim_record_trace_v1(c, null, false);
  v_ms := (extract(epoch from clock_timestamp() - t) * 1000)::int;
  select string_agg(x->>'field', ', ') into v_bad from jsonb_array_elements(w->'fields') x where jsonb_typeof(x->'writes') <> 'array' or (x->'writes' = '[]'::jsonb and x->'absence_overtaken' <> 'null'::jsonb);
  if v_bad is not null then raise exception 's2251 (D): fields % are not as expected', v_bad; end if;
  raise exception 'CF-DBTEST-PASSED s2251: % | % receipts checked over their courses, all shown (% with a newer one first); % withdrawn entries; % findings overtaken | whole trace of one course, % fields: % ms',
    v_out, v_n, v_not_newest, v_withdrawn, v_over, jsonb_array_length(w->'fields'), v_ms;
end $t$;
