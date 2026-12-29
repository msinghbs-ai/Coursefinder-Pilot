-- Guards: CF-247 s2251 Trace-OnDemandWrites (COORD-S1 releases 397 §2, 424 §1). Run after the migration, then rolled back. Nothing here writes a
-- catalogue value; the receipts and outcomes of part (C) are test rows, each undone in its own sub-block.
--   (A) the fixture named in the order (Curtin 0100023, field intakes): both 2027 starts written by Admit now are in the trace with their receipt
--       ids and evidence, last verified is their write, and the finding of 19 December is no longer the reason;
--   (B) the live function before this change is rebuilt from the new one and must have the live md5. On 90 courses with a receipt of the last 3 days
--       and 30 without, every field gives the same diagnosis (class, cause, recovery cause, actions; the detail too, except the date inside a
--       held value's), the same attempts once the receipt lines are taken out, and the same everything else. Only a held value moves its date or
--       its finding, and only with a receipt that stands;
--   (C) no receipt counts that should not: a newer receipt naming other evidence, a value taken down, a receipt the validator found invalid;
--   (D) one provider page (pim_provider_trace_v1) gives the same classes, and its time before and after is printed.
--   (E) up to 25 of the newest receipts of every writer and field of the last 10 days: each is on its course's trace, or newer ones of the same field are;
--       a line says written only for a row still held (or the course's own columns), and no line says filled.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit

do $t$
declare
  d text; o text; a int; b int; v_course uuid; v_new jsonb; v_old jsonb; n jsonb; p jsonb; f text; i int; v_courses uuid[]; c uuid;
  v_out jsonb := '{}'::jsonb; v_fields int := 0; v_with int := 0; v_dates int := 0; v_findings int := 0; v_lines int := 0; v_by jsonb := '{}'::jsonb;
  r record; v_rows uuid[]; v_ids bigint[]; v_id bigint; v_case text; v_prov uuid; t0 timestamptz; t1 numeric; t2 numeric; v_msg text; v_was text;
begin
  -- the function as it was, rebuilt from the new one, under another name
  d := pg_get_functiondef('security.pim_record_trace_v1(uuid,text,boolean)'::regprocedure);
  d := replace(d, E'  v_wr jsonb; v_abs_old jsonb;  -- s2251\n', '');
  a := position('    -- s2251: the write receipts of the rows that keep this field' in d);
  b := position('    select coalesce(jsonb_agg(jsonb_build_object(''id'', l.id, ''field_code'', l.field_code,' in d);
  if a = 0 or b <= a then raise exception 's2251 test: the new part was not found'; end if;
  d := left(d, a - 1) || substr(d, b);
  d := replace(d, '''attempts'', v_items, ''writes'', v_wr, ''absence'', v_abs, ''absence_superseded'', v_abs_old, ''layer4'', v_l4,', '''attempts'', v_items, ''absence'', v_abs, ''layer4'', v_l4,');
  if md5(d) is distinct from '7bf052ba5c394441a9cc7274a5463e95' then raise exception 's2251 test: the rebuilt function is not the one that was live (%)', md5(d); end if;
  execute replace(d, 'FUNCTION security.pim_record_trace_v1(', 'FUNCTION security.pim_record_trace_s2251_before(');

  -- (A)
  select cr.course_id into v_course from catalogue.course_registrations cr where cr.registration_code = '0100023' and lower(cr.scheme) = 'cricos';
  p := security.pim_record_trace_s2251_before(v_course, 'intakes', true)->'fields'->0;
  n := security.pim_record_trace_v1(v_course, 'intakes', true)->'fields'->0;
  select array_agg(x.id order by x.id) into v_rows from catalogue.course_intakes x where x.course_id = v_course and x.status = 'active';
  select array_agg(q.id order by q.id) into v_ids from (select max(e.id) id from pipeline.admin_control_events e
   where (e.detail->>'row_id') = any (select unnest(v_rows)::text) and ((e.detail->>'contract') = 'pilot_write_v1' or e.action = 'pilot_write_v1') group by e.detail->>'row_id') q;
  if cardinality(v_ids) is distinct from cardinality(v_rows) or cardinality(v_rows) < 2 then raise exception 's2251 (A): the fixture has changed: rows %, receipts %', v_rows, v_ids; end if;
  if (select count(*) from jsonb_array_elements(n->'attempts') x where (x->>'receipt_id')::bigint = any (v_ids) and x->>'state' = 'written' and x->>'evidence_id' is not null
        and (x->>'stands')::boolean) is distinct from cardinality(v_ids)::bigint then raise exception 's2251 (A): the receipts are not in the attempts: %', n->'attempts'; end if;
  if (n->'state'->'freshness'->>'last_verified_at')::timestamptz is distinct from (select min(e.created_at) from pipeline.admin_control_events e where e.id = any (v_ids))
     or n->'state'->'freshness'->>'last_verified_by' is distinct from 'write_receipt' then raise exception 's2251 (A): last verified: %', n->'state'->'freshness'; end if;
  if p->'absence' is null or jsonb_typeof(p->'absence') <> 'object' or jsonb_typeof(n->'absence') <> 'null'
     or (n->'absence_superseded') - 'superseded_at' is distinct from p->'absence' then raise exception 's2251 (A): the finding: before %, after %', p->'absence', n->'absence_superseded'; end if;
  if (n->'diagnosis') - 'detail' is distinct from (p->'diagnosis') - 'detail' then raise exception 's2251 (A): the diagnosis moved: % / %', p->'diagnosis', n->'diagnosis'; end if;
  v_out := v_out || jsonb_build_object('A', jsonb_build_object('receipts', to_jsonb(v_ids), 'before', p->'state'->'freshness'->>'last_verified_at', 'after', n->'state'->'freshness'->>'last_verified_at',
                                       'finding_before', p->'absence'->>'reason', 'finding_after', n->'absence'));

  -- (B)
  select array_agg(x.course) into v_courses from (
    (select distinct on (md5(e.detail->>'course_id')) (e.detail->>'course_id')::uuid course from pipeline.admin_control_events e
      where e.area in ('intakes', 'course_links', 'fees', 'courses') and e.created_at > now() - interval '3 days' and e.detail->>'contract' = 'pilot_write_v1'
        and pg_input_is_valid(e.detail->>'course_id', 'uuid') order by md5(e.detail->>'course_id') limit 90)
    union
    (select k.id from catalogue.courses k where k.lifecycle_status = 'active' and k.last_verified_at < now() - interval '30 days' order by k.id limit 30)) x;
  foreach c in array v_courses loop
    v_old := security.pim_record_trace_s2251_before(c, null, false)->'fields'; v_new := security.pim_record_trace_v1(c, null, false)->'fields';
    if jsonb_array_length(v_old) is distinct from jsonb_array_length(v_new) then raise exception 's2251 (B): % fields differ', c; end if;
    for i in 0 .. jsonb_array_length(v_new) - 1 loop
      p := v_old->i; n := v_new->i; f := n->>'field'; v_fields := v_fields + 1;
      if (n->'diagnosis') - 'detail' is distinct from (p->'diagnosis') - 'detail'
         or (n->'diagnosis'->>'class' <> 'verified' and n->'diagnosis'->'detail' is distinct from p->'diagnosis'->'detail') then
        raise exception 's2251 (B): % % diagnosis: before %, after %', c, f, p->'diagnosis', n->'diagnosis'; end if;
      if (select coalesce(jsonb_agg(x order by x->>'updated_at' desc, x->>'id'), '[]'::jsonb) from jsonb_array_elements(n->'attempts') x where not x ? 'receipt_id')
         is distinct from (select coalesce(jsonb_agg(x order by x->>'updated_at' desc, x->>'id'), '[]'::jsonb) from jsonb_array_elements(p->'attempts') x) then
        raise exception 's2251 (B): % % attempts differ', c, f; end if;
      if (n - 'attempts' - 'writes' - 'absence' - 'absence_superseded' - 'diagnosis' - 'state') is distinct from (p - 'attempts' - 'absence' - 'diagnosis' - 'state')
         or (n->'state') - 'freshness' is distinct from (p->'state') - 'freshness' then raise exception 's2251 (B): % % another part differs', c, f; end if;
      if n->'absence' is distinct from p->'absence' then
        if n->'state'->>'completeness' is distinct from 'verified' or n->'writes'->>'last_written_at' is null or (n->'absence_superseded') - 'superseded_at' is distinct from p->'absence' then
          raise exception 's2251 (B): % % the finding moved without a standing write', c, f; end if;
        v_findings := v_findings + 1;
      end if;
      if n->'state'->'freshness' is distinct from p->'state'->'freshness' then
        if n->'state'->>'completeness' is distinct from 'verified' or n->'writes'->>'every_row_written_since' is null
           or n->'writes'->'held_rows' is distinct from n->'writes'->'held_rows_with_receipt'
           or (n->'state'->'freshness'->>'last_verified_at')::timestamptz <= coalesce((p->'state'->'freshness'->>'last_verified_at')::timestamptz, '-infinity') then
          raise exception 's2251 (B): % % the date moved without every row written', c, f; end if;
        v_dates := v_dates + 1;
      end if;
      if jsonb_array_length(n->'writes'->'receipts') > 0 then
        v_with := v_with + 1; v_lines := v_lines + jsonb_array_length(n->'writes'->'receipts');
        v_by := v_by || jsonb_build_object(f, coalesce((v_by->>f)::int, 0) + 1);
      end if;
    end loop;
  end loop;
  if v_with < 90 then raise exception 's2251 (B): only % fields show a receipt', v_with; end if;
  v_out := v_out || jsonb_build_object('B', jsonb_build_object('courses', cardinality(v_courses), 'fields', v_fields, 'fields_with_receipts', v_with, 'receipt_lines', v_lines,
                                       'by_field', v_by, 'dates_moved', v_dates, 'findings_answered', v_findings, 'diagnoses_moved', 0));

  -- (C)
  p := security.pim_record_trace_s2251_before(v_course, 'intakes', false)->'fields'->0; v_was := p->'state'->'freshness'->>'last_verified_at';
  foreach v_case in array array['one row, other evidence', 'both rows taken down', 'both receipts invalid'] loop
    begin
      if v_case = 'one row, other evidence' then
        insert into pipeline.admin_control_events (area, action, target, detail) values ('s2251', 's2251_test', v_rows[1]::text, jsonb_build_object('contract', 'pilot_write_v1',
          'table', 'catalogue.course_intakes', 'row_id', v_rows[1], 'write', 'fill', 'after', '{}'::jsonb, 'evidence', jsonb_build_object('id', gen_random_uuid())));
      elsif v_case = 'both rows taken down' then
        insert into pipeline.admin_control_events (area, action, target, detail)
        select 's2251', 's2251_test', ci.id::text, jsonb_build_object('contract', 'pilot_write_v1', 'table', 'catalogue.course_intakes', 'row_id', ci.id, 'write', 'withdraw',
               'after', jsonb_build_object('status', 'inactive'), 'evidence_id', ci.evidence_id) from catalogue.course_intakes ci where ci.id = any (v_rows);
      else
        insert into pipeline.pilot_write_outcomes (receipt_event_id, state, reason, area, action, validator_version) select x, 'invalid', 's2251 test', 's2251', 's2251_test', 's2251' from unnest(v_ids) x;
      end if;
      n := security.pim_record_trace_v1(v_course, 'intakes', false)->'fields'->0;
      if n->'state'->'freshness'->>'last_verified_at' is distinct from v_was then raise exception 's2251 (C) %: the date moved to %', v_case, n->'state'->'freshness'; end if;
      if v_case <> 'one row, other evidence' and n->'absence' is distinct from p->'absence' then raise exception 's2251 (C) %: the finding moved', v_case; end if;
      if v_case = 'both rows taken down' and (select count(*) from jsonb_array_elements(n->'attempts') x where x->>'state' = 'taken_down') <> cardinality(v_rows) then
        raise exception 's2251 (C) %: not shown as taken down: %', v_case, n->'attempts'; end if;
      raise exception using errcode = 'P0001', message = 'S2251-UNDO';
    exception when raise_exception then
      get stacked diagnostics v_msg = message_text;
      if v_msg <> 'S2251-UNDO' then raise exception '%', v_msg; end if;
    end;
  end loop;
  if (security.pim_record_trace_v1(v_course, 'intakes', false)->'fields'->0->'state'->'freshness'->>'last_verified_by') is distinct from 'write_receipt' then
    raise exception 's2251 (C): the cases were not undone'; end if;
  if security.pim_field_writes_v1(v_course, 'campus', 5)->'receipts' <> '[]'::jsonb then raise exception 's2251 (C): a field with no receipt table shows one'; end if;
  v_out := v_out || jsonb_build_object('C', '3 of 3 refused');

  -- (D)
  select k.provider_id into v_prov from catalogue.courses k where k.id = v_course;
  t0 := clock_timestamp();
  select jsonb_object_agg(z.k, z.n) into v_old from (select security.pim_record_trace_s2251_before(k.id, 'intakes', false)->'fields'->0->'diagnosis'->>'class' k, count(*) n
    from (select id from catalogue.courses where provider_id = v_prov and lifecycle_status = 'active' order by id limit security.pipeline_num_v1('pim.trace_page_size', 150)::int) k group by 1) z;
  t1 := round(extract(epoch from clock_timestamp() - t0) * 1000); t0 := clock_timestamp();
  v_new := security.pim_provider_trace_v1(v_prov, 'intakes', null, null, 0);
  t2 := round(extract(epoch from clock_timestamp() - t0) * 1000);
  if v_new->'by_class' is distinct from v_old then raise exception 's2251 (D): the provider page differs: % / %', v_old, v_new->'by_class'; end if;
  v_out := v_out || jsonb_build_object('D', jsonb_build_object('courses', v_new->'courses_read', 'classes', v_old, 'ms_before', t1, 'ms_after', t2));

  -- (E)
  v_fields := 0; v_lines := 0;
  for r in
    select q.* from (
      select e.id, (e.detail->>'course_id')::uuid course_id,
             case when e.detail->>'field' in ('description', 'duration', 'delivery') then e.detail->>'field' when e.detail->>'field' = 'application_deadline' then 'deadline'
                  when e.detail->>'table' = 'catalogue.course_intakes' then 'intakes' when e.detail->>'table' = 'catalogue.course_fees' then 'provider_tuition'
                  when e.detail->>'table' = 'catalogue.course_english_requirements' then 'english' else 'official_url' end fld,
             row_number() over (partition by e.action, e.detail->>'field', e.detail->>'write' order by e.id desc) rn
        from pipeline.admin_control_events e
       where e.created_at >= now() - interval '10 days' and e.detail->>'contract' = 'pilot_write_v1' and e.area in ('intakes', 'fees', 'course_links', 'courses', 'english')
         and e.detail->>'table' in ('catalogue.course_intakes', 'catalogue.course_fees', 'catalogue.course_links', 'catalogue.courses+catalogue.course_links', 'catalogue.courses',
                                    'catalogue.course_english_requirements') and pg_input_is_valid(e.detail->>'course_id', 'uuid')) q
     where q.rn <= 25
  loop
    n := security.pim_record_trace_v1(r.course_id, r.fld, false)->'fields'->0; v_fields := v_fields + 1;
    if not exists (select 1 from jsonb_array_elements(n->'writes'->'receipts') x where (x->>'receipt_id')::bigint = r.id) then
      if jsonb_array_length(n->'writes'->'receipts') < security.pipeline_num_v1('pim.trace_recent_items', 5)::int
         or (select min((x->>'receipt_id')::bigint) from jsonb_array_elements(n->'writes'->'receipts') x) < r.id then
        raise exception 's2251 (E): receipt % of % is not on the trace of %', r.id, r.fld, r.course_id; end if;
      v_lines := v_lines + 1;
    end if;
    if exists (select 1 from jsonb_array_elements(n->'attempts') ln(j) join jsonb_array_elements(n->'writes'->'receipts') wr(j) on wr.j->'receipt_id' = ln.j->'receipt_id'
                where ln.j->>'state' = 'filled' or (ln.j->>'state' = 'written') is distinct from (coalesce(wr.j->>'write', '') not in ('withdraw', 'reverse') and ((wr.j->>'held')::boolean or wr.j->>'table' = 'catalogue.courses'))) then
      raise exception 's2251 (E): a line of % % has the wrong word: %', r.course_id, r.fld, n->'attempts'; end if;
  end loop;
  if v_fields < 100 then raise exception 's2251 (E): only % receipts to check', v_fields; end if;
  v_out := v_out || jsonb_build_object('E', jsonb_build_object('receipts', v_fields, 'on_their_trace', v_fields - v_lines, 'behind_newer_ones', v_lines));

  raise exception 'CF-DBTEST-PASSED s2251 (A) to (E): %', v_out;
end $t$;
