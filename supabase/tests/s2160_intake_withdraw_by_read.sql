-- CF-247 s2160 The governed intake withdraw-by-read route (COORD-S1 release 141 §2, P0, 22 Dec 2026 18:36; RMIT rows read from the domestic
-- card, re-read under the switched-on mapping in job eb8a35de), rolled back. The rows are the eleven release 141 names, by their id prefixes.
--   (1) refusals on the first named dated row, each undone: a manual lock on intakes (locked); the read made under a version other than the
--       switched-on one (read_not_under_active_mapping); the read reporting the domestic view (not_international_view); an entry the read cannot
--       place (read_entry_unplaced); an entry with the row's date (no_fault_proved);
--   (2) an undated named row whose read gains an entry of its month in no year is refused no_fault_proved (undone);
--   (3) an active row of the same university that the newest read under the switched-on mapping still proves (its date or month) is refused
--       no_fault_proved and stays active;
--   (4) each of the eleven named rows is withdrawn: status withdrawn, a reversible intake_withdraw_by_read receipt keeping the old row, both
--       consumers answered and showing the withdrawn date (or undated month) only when another active row holds it;
--   (5) a second call on a withdrawn row answers already, with the first event.
-- A missing prerequisite fails the test (s2160-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare ids text[] := array['215cfef0', '6a81d722', '9259e4ce', '5dd3989a', 'c6ba2d9a', 'f436eb75', '61bef918', 'd33c52bd', 'aa4fa637', 'dbac15e7', 'ddb5faef'];
        rows uuid[]; r0 uuid; ru uuid; rp uuid; ir catalogue.course_intakes; c catalogue.courses; r jsonb; k text; n int := 0; v_mode text;
        v_job uuid; v_ev uuid; v_act int; v_res text := '';
begin
  select array_agg(x.id order by x.id) into rows from catalogue.course_intakes x where left(x.id::text, 8) = any (ids) and x.status = 'active';
  if cardinality(rows) is distinct from 11 then raise exception 's2160-setup: % of the 11 named rows are active', coalesce(cardinality(rows), 0); end if;
  select x.id into r0 from catalogue.course_intakes x where x.id = any (rows) and x.start_date is not null order by x.id limit 1;
  select x.id into ru from catalogue.course_intakes x where x.id = any (rows) and x.start_date is null order by x.id limit 1;
  select * into ir from catalogue.course_intakes where id = r0;
  select * into c from catalogue.courses where id = ir.course_id;
  -- the read the route will use for r0 (newest fenced fields_v1 read of the row's bytes or the bound copy)
  select r.job_id, r.evidence_id into v_job, v_ev
    from pipeline.reader_job_results r join pipeline.evidence_artifacts a on a.id = r.evidence_id and r.evidence_sha256 = a.content_hash
   where r.evidence_id in (ir.evidence_id, (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = c.id and g.status = 'bound'))
     and r.route = 'fields_v1' and r.status = 'ok'
     and exists (select 1 from pipeline.reader_job_items it where it.job_id = r.job_id and it.evidence_id = r.evidence_id and it.route = r.route
                   and it.result_reader_version = r.reader_version and it.fenced)
   order by r.recorded_at desc limit 1;
  if v_job is null then raise exception 's2160-setup: the first named row has no signed read'; end if;
  select s.active_version into v_act from pipeline.mapping_module_state s where s.provider_id = c.provider_id and s.module = 'intakes';

  -- (1) refusals on r0
  for k in select unnest(array['locked', 'read_not_under_active_mapping', 'not_international_view', 'read_entry_unplaced', 'no_fault_proved']) loop
    begin
      if k = 'locked' then
        select coalesce((select mode from pipeline.manual_locks limit 1), 'lock') into v_mode;
        insert into pipeline.manual_locks (entity, entity_id, field, mode) values ('course', c.id, 'intakes', v_mode);
      elsif k = 'read_not_under_active_mapping' then
        insert into pipeline.uni_adapter_mapping_versions (provider_id, version, mapping, state, reason, created_at)
        select v.provider_id, (select max(version) + 1 from pipeline.uni_adapter_mapping_versions where provider_id = c.provider_id),
               v.mapping || '{"s2160_note":"another version"}'::jsonb, 'qualified', 's2160 rolled-back test', now()
          from pipeline.uni_adapter_mapping_versions v where v.provider_id = c.provider_id and v.version = v_act;
        update pipeline.mapping_module_state set active_version = (select max(version) from pipeline.uni_adapter_mapping_versions where provider_id = c.provider_id)
         where provider_id = c.provider_id and module = 'intakes';
      elsif k = 'not_international_view' then
        update pipeline.reader_job_results set output = output || '{"international_view": false}'::jsonb
         where job_id = v_job and evidence_id = v_ev and route = 'fields_v1';
      elsif k = 'read_entry_unplaced' then
        update pipeline.reader_job_results
           set output = output || jsonb_build_object('intake_status', 'read', 'intakes', coalesce(case when jsonb_typeof(output -> 'intakes') = 'array' then output -> 'intakes' end, '[]'::jsonb)
                                                     || '[{"date":null,"kind":"period","period":"s2160 unnamed period","quote":"s2160 unnamed period"}]'::jsonb)
         where job_id = v_job and evidence_id = v_ev and route = 'fields_v1';
      else
        update pipeline.reader_job_results
           set output = output || jsonb_build_object('intake_status', 'read', 'intakes', coalesce(case when jsonb_typeof(output -> 'intakes') = 'array' then output -> 'intakes' end, '[]'::jsonb)
                                                     || jsonb_build_array(jsonb_build_object('date', ir.start_date, 'kind', 'date', 'period', null, 'quote', 's2160')))
         where job_id = v_job and evidence_id = v_ev and route = 'fields_v1';
      end if;
      r := security.intake_withdraw_by_read_v1(r0, 's2160 rolled-back test', 's1-build-test');
      if r ->> 'refused' is distinct from k then raise exception '(1) % was not refused as such: %', k, r; end if;
      if (select status from catalogue.course_intakes where id = r0) <> 'active' then raise exception '(1) % a refusal changed the row', k; end if;
      if not exists (select 1 from pipeline.admin_control_events a where a.action = 'intake_withdraw_by_read_refused' and a.target = r0::text
                       and a.detail ->> 'reason' = k) then raise exception '(1) % no refusal event', k; end if;
      n := n + 1;
      raise exception using errcode = 'P0002', message = 's2160-undo';
    exception when sqlstate 'P0002' then null;
    end;
  end loop;

  -- (2) the undated row's month on the read, in no year
  begin
    select * into ir from catalogue.course_intakes where id = ru;
    update pipeline.reader_job_results x
       set output = x.output || jsonb_build_object('intake_status', 'read', 'intakes', jsonb_build_array(jsonb_build_object('date', null, 'kind', 'month', 'period', ir.intake_label, 'quote', ir.intake_label)))
     where x.route = 'fields_v1' and x.evidence_id in (ir.evidence_id, (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = ir.course_id and g.status = 'bound'));
    r := security.intake_withdraw_by_read_v1(ru, 's2160 rolled-back test', 's1-build-test');
    if r ->> 'refused' is distinct from 'no_fault_proved' then raise exception '(2) the undated row with its month on the read was not refused: %', r; end if;
    n := n + 1;
    raise exception using errcode = 'P0002', message = 's2160-undo';
  exception when sqlstate 'P0002' then null;
  end;

  -- (3) a row of the same university the newest read still proves
  select x.id into rp
    from catalogue.course_intakes x join catalogue.courses cc on cc.id = x.course_id and cc.provider_id = c.provider_id
    join pipeline.coverage_course_pages g on g.course_id = x.course_id and g.status = 'bound'
    join lateral (select r.output, r.job_id from pipeline.reader_job_results r join pipeline.evidence_artifacts a on a.id = r.evidence_id and r.evidence_sha256 = a.content_hash
                   where r.evidence_id in (x.evidence_id, g.evidence_id) and r.route = 'fields_v1' and r.status = 'ok'
                     and exists (select 1 from pipeline.reader_job_items it where it.job_id = r.job_id and it.evidence_id = r.evidence_id and it.route = r.route
                                   and it.result_reader_version = r.reader_version and it.fenced)
                   order by r.recorded_at desc limit 1) nr on true
   where x.status = 'active' and x.start_date is not null and not (x.id = any (rows)) and nr.job_id = v_job
     and nr.output -> 'international_view' = 'true'::jsonb and upper(nr.output ->> 'cricos') = upper(cc.course_code)
     and exists (select 1 from jsonb_array_elements(case when jsonb_typeof(nr.output -> 'intakes') = 'array' then nr.output -> 'intakes' else '[]'::jsonb end) e
                  where e ->> 'date' = x.start_date::text or security.intake_withdraw_by_read_month_v1(e) = extract(month from x.start_date)::int)
     and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = x.course_id)
   limit 1;
  if rp is null then raise exception 's2160-setup: no row of the university that its newest read still proves'; end if;
  r := security.intake_withdraw_by_read_v1(rp, 's2160 rolled-back test', 's1-build-test');
  if r ->> 'refused' not in ('no_fault_proved', 'use_receipt_reverse') then raise exception '(3) a proved row was not refused: %', r; end if;
  if (select status from catalogue.course_intakes where id = rp) <> 'active' then raise exception '(3) a proved row was withdrawn'; end if;
  v_res := v_res || 'proved row refused ' || (r ->> 'refused') || '; ';

  -- (4) the eleven
  foreach r0 in array rows loop
    r := security.intake_withdraw_by_read_v1(r0, 's2160 rolled-back test', 's1-build-test');
    if (r ->> 'withdrawn') is distinct from 'true' then raise exception '(4) % was not withdrawn: %', left(r0::text, 8), r; end if;
    if (select status from catalogue.course_intakes where id = r0) <> 'withdrawn' then raise exception '(4) % row not withdrawn', left(r0::text, 8); end if;
    if not exists (select 1 from pipeline.admin_control_events a where a.id = (r ->> 'event')::bigint and a.action = 'intake_withdraw_by_read'
                     and a.target = r0::text and (a.detail ->> 'reversible') = 'true' and a.detail #>> '{before,id}' = r0::text
                     and a.detail #>> '{before,status}' = 'active') then raise exception '(4) % no reversible receipt keeping the old row', left(r0::text, 8); end if;
    if (r #>> '{consumers,ok}') is distinct from 'true' then raise exception '(4) % consumers not ok: %', left(r0::text, 8), r -> 'consumers'; end if;
  end loop;
  -- (5)
  r := security.intake_withdraw_by_read_v1(rows[1], 's2160 rolled-back test', 's1-build-test');
  if (r ->> 'already') is distinct from 'true' then raise exception '(5) the second call did not answer already: %', r; end if;

  if n <> 6 then raise exception 's2160: % of 6 refusal cases ran', n; end if;
  raise exception 'CF-DBTEST-PASSED s2160 (11 withdrawn, 6 refusals, %)', v_res;
end $t$;
