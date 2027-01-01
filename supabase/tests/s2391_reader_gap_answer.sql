-- CF-247 s2391 ReaderGap-Answer on the live tables, rolled back.
--   (1) each answer without its proof is refused, and nothing is written; (2) not_published closes the line in the list, leaves a receipt, and no pilot may take the row; (3) a second answer keeps what stood before; (4) withdrawn, the line is as it was;
--   (5) a working reader, the claimant himself, a foreign page and an unknown line are refused; (6) blocked and engine_gap; (7) a day to look again that has come ends the answer; (8) permissions; no catalogue row moved.
-- Ends with CF-DBTEST-PASSED. All rolled back.
set local statement_timeout = '98s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_id uuid; v_ev uuid; v_far uuid; v_w record; v_o uuid; r jsonb; ok jsonb; x jsonb; v_before text; v_n int; v_rows bigint; k text; v_day text := to_char(current_date + 90, 'YYYY-MM-DD');
begin
  create temp table g on commit drop as select * from security.reader_gap_cells_v1();
  select g.provider_id, p.evidence_id into v_id, v_ev from g join pipeline.coverage_course_pages p on p.provider_id = g.provider_id and p.evidence_id is not null join pipeline.evidence_artifacts e on e.id = p.evidence_id and e.content_hash is not null
   where g.field = 'awards' and g.state = 'no_setting' and g.owner is null order by g.waiting desc limit 1;
  select p.evidence_id into v_far from pipeline.coverage_course_pages p where p.evidence_id is not null and p.provider_id <> v_id and not exists (select 1 from pipeline.coverage_course_pages q where q.evidence_id = p.evidence_id and q.provider_id = v_id) limit 1;
  select provider_id into v_o from g where provider_id <> v_id limit 1;
  select provider_id, field into v_w from g where state = 'works' limit 1;
  if v_id is null or v_far is null or v_w.field is null then raise exception 'test setup'; end if;
  select (state, cause, queue)::text into v_before from g where provider_id = v_id and field = 'awards';
  select count(*) into v_rows from pipeline.gap_register;
  ok := jsonb_build_object('provider_id', v_id, 'field', 'awards', 'answer', 'not_published', 'cause', 'looked through the page', 'evidence_id', v_ev, 'look_again_on', v_day, 'reviewed_by', 's2391-reviewer');
  -- (1) and (5)
  for k, x in select * from (values ('no proof', ok - 'evidence_id'), ('no day', ok - 'look_again_on'), ('a day gone', ok || '{"look_again_on": "2000-01-01"}'), ('no cause', ok - 'cause'), ('no reviewer', ok - 'reviewed_by'), ('no answer', ok - 'answer'),
      ('another word', ok || '{"answer": "works"}'), ('too far', ok || jsonb_build_object('look_again_on', to_char(current_date + 4000, 'YYYY-MM-DD'))), ('a foreign page', ok || jsonb_build_object('evidence_id', v_far)), ('no such field', ok || '{"field": "s2391"}'),
      ('a wrong id', ok || '{"provider_id": "x"}'), ('no such action', ok || '{"action": "delete"}'), ('works', ok || jsonb_build_object('provider_id', v_w.provider_id, 'field', v_w.field)), ('nothing to withdraw', ok || '{"action": "withdraw"}'),
      ('blocked by nothing', ok || '{"answer": "blocked"}'), ('engine gap without a name', ok || jsonb_build_object('answer', 'engine_gap', 'also_seen_at', jsonb_build_array(v_o))), ('engine gap of one', ok || jsonb_build_object('answer', 'engine_gap', 'change_name', 'S2391', 'also_seen_at', jsonb_build_array(v_id)))) z(a, b) loop
    begin perform public.svc_reader_gap_answer_v1(x); exception when sqlstate '22023' then continue; end;
    raise exception '(1) accepted: %', k;
  end loop;
  if (select count(*) from pipeline.gap_register) <> v_rows then raise exception '(1) a refused answer was written'; end if;
  -- (2)
  r := public.svc_reader_gap_answer_v1(ok);
  if (select (state, queue, cause)::text from security.reader_gap_cells_v1() where provider_id = v_id and field = 'awards') <> '(not_published,closed,"looked through the page")' then raise exception '(2) the list does not show it'; end if;
  if not exists (select 1 from pipeline.admin_control_events e where e.id = (r->>'receipt_id')::bigint and e.detail->>'by' = 's2391-reviewer' and e.detail->'before' = 'null'::jsonb) then raise exception '(2) receipt'; end if;
  if exists (select 1 from pipeline.gap_register where gap_kind = 'reader_cell' and state = 'open') then raise exception '(2) a pilot could take it'; end if;
  -- (3) and (6)
  r := public.svc_reader_gap_answer_v1(ok || '{"answer": "blocked", "blocked_by": "robots"}');
  if (select e.detail->'before'->'evidence'->>'answer' from pipeline.admin_control_events e where e.id = (r->>'receipt_id')::bigint) is distinct from 'not_published' then raise exception '(3) what stood before is lost'; end if;
  r := public.svc_reader_gap_answer_v1(ok || jsonb_build_object('answer', 'engine_gap', 'change_name', 'S2391-Name', 'also_seen_at', jsonb_build_array(v_o)));
  if (select (state, queue)::text from security.reader_gap_cells_v1() where provider_id = v_id and field = 'awards') <> '(engine_gap,build)' then raise exception '(6) engine gap'; end if;
  if (select count(*) from pipeline.gap_register) <> v_rows + 1 then raise exception '(3) more than one row for one line'; end if;
  -- (4)
  perform public.svc_reader_gap_answer_v1(jsonb_build_object('action', 'withdraw', 'provider_id', v_id, 'field', 'awards', 'cause', 'wrong', 'reviewed_by', 's2391-reviewer'));
  if (select (state, cause, queue)::text from security.reader_gap_cells_v1() where provider_id = v_id and field = 'awards') <> v_before then raise exception '(4) the line is not as it was'; end if;
  -- (5) the claimant
  perform security.university_claim_open_v1(v_id, 'S2391-Author', 'awards');
  begin perform public.svc_reader_gap_answer_v1(ok || '{"reviewed_by": "s2391-author"}'); raise exception '(5) the author reviewed himself'; exception when sqlstate '22023' then null; end;
  -- (7)
  r := public.svc_reader_gap_answer_v1(ok);
  update pipeline.gap_register set evidence = evidence || jsonb_build_object('look_again_on', to_char(current_date - 1, 'YYYY-MM-DD')) where id = (r->>'gap_id')::bigint;
  if (select state from security.reader_gap_cells_v1() where provider_id = v_id and field = 'awards') <> 'no_setting' then raise exception '(7) an answer past its day still stands'; end if;
  -- (8)
  foreach k in array array['anon', 'authenticated'] loop
    if has_function_privilege(k, 'public.svc_reader_gap_answer_v1(jsonb)', 'execute') or has_function_privilege(k, 'security.reader_gap_answer_v1(jsonb, text)', 'execute') then raise exception '(8) % may write', k; end if; end loop;
  if has_function_privilege('anon', 'public.admin_reader_gap_answer_v1(jsonb)', 'execute') then raise exception '(8) anon'; end if;
  begin perform public.admin_reader_gap_answer_v1(ok); raise exception '(8) without a sign-in'; exception when insufficient_privilege then null; end;
  raise exception 'CF-DBTEST-PASSED s2391';
end $t$;
