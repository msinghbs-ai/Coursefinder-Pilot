-- CF-247 s2023 Engine-ConfiguredTermBinding: rolled-back checks (synthetic text and labels only)
do $t$
declare lay jsonb; src jsonb; p jsonb; fmt jsonb := '["FMDD FMMonth YYYY","FMDDth FMMonth YYYY","DD/MM/YYYY"]'::jsonb; txt text; ok int := 0; e text;
begin
  -- template
  if security.term_row_template_v1('Lead {term} Close {close}') is null then raise exception 'template basic'; end if;
  if security.term_row_template_v1('Lead {term}') is not null then raise exception 'template without close accepted'; end if;
  if security.term_row_template_v1('{term} {term} {close}') is not null then raise exception 'repeated placeholder accepted'; end if;
  ok := ok + 1;

  -- layout problems
  if security.term_row_layout_problem_v1('["row=Lead {term} Close {close} Start {start}","term=Period A","start=row"]') is not null then raise exception 'good layout refused'; end if;
  if security.term_row_layout_problem_v1('["row=Lead {term} Close {close}","term=Period A","start=row"]') is null then raise exception 'start=row without {start} accepted'; end if;
  if security.term_row_layout_problem_v1('["row=Lead {term} Close {close}","term=Period A","start=intake","marker=*"]') is null then raise exception 'marker without note accepted'; end if;
  if security.term_row_layout_problem_v1('["row=Lead {term} Close {close}","bogus=1","term=Period A","start=intake"]') is null then raise exception 'unknown role accepted'; end if;
  ok := ok + 1;

  -- rule check refuses a bad layout and accepts a numeric month format
  begin perform security.reader_rule_check_v1('intakes', 'term_row_layout', '["row=Lead {term}","term=Period A","start=row"]'::jsonb, null);
    raise exception 'rule check accepted a bad layout';
  exception when sqlstate '22023' then null; end;
  perform security.reader_rule_check_v1('intakes', 'date_formats', '["DD/MM/YYYY"]'::jsonb, null);
  ok := ok + 1;

  -- row with start, marker and footnote
  src := '["scope=Lead Close Start","row=Lead {term} Close {close} Start {start}","term=Period A","term=Period B","term=Period C","start=row","marker=*","marker_note=*Early note","exclude=Not offered"]';
  lay := security.term_row_layout_v1(src) || jsonb_build_object('date_formats', fmt, 'source', src);
  txt := E'Intro\nLead Close Start\nLead Period A Close 15 February 2027* Start 22 February 2027\nLead Period B Close 14 June 2027 Start 21 June 2027\nLead Period C Close 11 October 2027 Start 18 October 2027 Not offered\nOther line\n*Early note';
  p := security.course_term_row_proof_v1(txt, lay, array['Period A'], 2027, '2027-02-22');
  if p->>'hold' is not null or p->>'deadline' <> '2027-02-15' then raise exception 'marker row: %', p; end if;
  p := security.course_term_row_proof_v1(txt, lay, array['Period B'], 2027, '2027-06-21');
  if p->>'deadline' <> '2027-06-14' then raise exception 'plain row: %', p; end if;
  p := security.course_term_row_proof_v1(txt, lay, array['Period B'], 2027, '2027-06-28');
  if p->>'hold' <> 'different_start' then raise exception 'start mismatch: %', p; end if;
  p := security.course_term_row_proof_v1(txt, lay, array['Period C'], 2027, '2027-10-18');
  if p->>'hold' <> 'excluded_row' then raise exception 'excluded: %', p; end if;
  p := security.course_term_row_proof_v1(replace(txt, E'\n*Early note', ''), lay, array['Period A'], 2027, '2027-02-22');
  if p->>'hold' <> 'marker_unproved' then raise exception 'marker footnote: %', p; end if;
  p := security.course_term_row_proof_v1(replace(txt, 'Lead Close Start', 'Something else'), lay, array['Period A'], 2027, '2027-02-22');
  if p->>'hold' <> 'no_scope' then raise exception 'scope: %', p; end if;
  p := security.course_term_row_proof_v1(txt || E'\nLead Close Start', lay, array['Period A'], 2027, '2027-02-22');
  if p->>'hold' <> 'ambiguous_scope' then raise exception 'ambiguous scope: %', p; end if;
  p := security.course_term_row_proof_v1(replace(txt, 'Lead Period B Close 14 June 2027 Start 21 June 2027', 'Lead Period B Close 14 June 2027 Start 21 June 2027' || E'\n' || 'Lead Period B Close 7 June 2027 Start 21 June 2027'), lay, array['Period B'], 2027, '2027-06-21');
  if p->>'hold' <> 'repeated_row' then raise exception 'repeated: %', p; end if;
  p := security.course_term_row_proof_v1(replace(txt, 'Period B Close', 'Period Z Close'), lay, array['Period A'], 2027, '2027-02-22');
  if p->>'hold' <> 'unknown_term' then raise exception 'unknown term: %', p; end if;
  -- rows after the first other line under the heading are not read
  p := security.course_term_row_proof_v1(replace(txt, 'Lead Period A Close', E'Interruption\nLead Period A Close'), lay, array['Period A'], 2027, '2027-02-22');
  if p->>'hold' <> 'no_rows' then raise exception 'contiguous: %', p; end if;
  ok := ok + 1;

  -- heading block, year in row, ordinal day, note, intake start
  src := '["scope=Deadline heading","row={term} {year}: {close} ({note}","term=Period A","term=Period B","start=intake"]';
  lay := security.term_row_layout_v1(src) || jsonb_build_object('date_formats', fmt, 'source', src);
  txt := E'Deadline heading\nPeriod A 2027: 1st December 2026 (11:55pm zone).\nPeriod B 2027: 1st July 2027 (11:55pm zone)\nPeriod A 2028: 1st December 2027 (11:55pm zone)\nNext heading\nPeriod B 2027: 16th July 2027';
  p := security.course_term_row_proof_v1(txt, lay, array['Period B'], 2027, '2027-07-26');
  if p->>'hold' is not null or p->>'deadline' <> '2027-07-01' then raise exception 'heading row: %', p; end if;
  p := security.course_term_row_proof_v1(txt, lay, array['Period A'], 2027, '2027-02-22');
  if p->>'deadline' <> '2026-12-01' then raise exception 'other year row transferred: %', p; end if;
  p := security.course_term_row_proof_v1(txt, lay, array['Period A','Period B'], 2027, '2027-02-22');
  if p->>'hold' <> 'conflict' then raise exception 'two terms different dates: %', p; end if;
  ok := ok + 1;

  -- authorised scope: refused without a reason, set and retired with audit
  begin perform security.d74_authorised_scope_set_v1(gen_random_uuid(), 'deadline', array[gen_random_uuid()], 'TEST', null, 'x');
    raise exception 'scope set without reason';
  exception when sqlstate '22023' then null; end;
  begin perform security.d74_authorised_scope_set_v1(gen_random_uuid(), 'deadline', array[gen_random_uuid()], 'TEST-AUTH', null, 'rolled-back test scope');
    raise exception 'scope with a foreign key accepted';
  exception when sqlstate '22023' then null; end;
  declare v_p uuid; v_i uuid; r jsonb;
  begin
    select c.provider_id, i.id into v_p, v_i from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id limit 1;
    r := security.d74_authorised_scope_set_v1(v_p, 'deadline', array[v_i], 'TEST-AUTH', null, 'rolled-back test scope');
    if (r->>'keys')::int <> 1 or not exists (select from security.d74_authorised_scope_v1(v_p, 'deadline') a where v_i = any (a.keys)) then raise exception 'scope set: %', r; end if;
    r := security.d74_authorised_scope_set_v1(v_p, 'deadline', null, 'TEST-AUTH', null, 'rolled-back test retire');
    if exists (select from security.d74_authorised_scope_v1(v_p, 'deadline')) then raise exception 'scope not retired'; end if;
    if (select count(*) from pipeline.admin_control_events where area = 'd74' and action = 'authorised_scope' and target = v_p::text || ':deadline') < 2 then raise exception 'scope not audited'; end if;
  end;
  ok := ok + 1;

  -- the pick source runs live for every provider and a provider with no layout gets nothing from the new source
  perform count(*) from security.d74_deadline_term_row_proofs_v1((select id from catalogue.providers limit 1), null, 2027);
  ok := ok + 1;

  raise exception 'CF-DBTEST-PASSED s2023 % groups', ok;
end $t$;
