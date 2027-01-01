set local statement_timeout = '98s';
do $t$ declare m text := ''; n text; v uuid; e uuid; f text; r jsonb; begin
 create temp table g on commit drop as select * from security.reader_gap_cells_v1();
 foreach n in array array['Federation University Australia','University of Otago','University of British Columbia%','Federation University Australia!'] loop
  select g.provider_id, g.field into v, f from g where g.institution like rtrim(n,'!') and ((right(n,1)<>'!' and g.field='campus' and g.state<>'works') or (right(n,1)='!' and g.field='fee')) limit 1;
  select p.evidence_id into e from pipeline.coverage_course_pages p join pipeline.evidence_artifacts a on a.id=p.evidence_id and a.content_hash is not null where p.provider_id=v limit 1;
  begin r := public.svc_reader_gap_answer_v1(jsonb_build_object('provider_id',v,'field',f,'answer','not_published','cause','probe','evidence_id',e,'look_again_on',to_char(current_date+90,'YYYY-MM-DD'),'reviewed_by','probe'));
   m := m||n||' '||f||': '||(select state||'/'||queue from security.reader_gap_cells_v1() k where k.provider_id=v and k.field=f)||'; ';
  exception when sqlstate '22023' then m := m||n||' '||coalesce(f,'-')||': refused '||sqlerrm||'; '; end;
 end loop;
 if clock_timestamp() > timestamptz '2000-01-01' then raise exception 'SIM %', m; end if; raise exception 'CF-DBTEST-PASSED %', m; end $t$;
