-- Rollback fixtures exercise a calendar reader observation against its exact retained text.
do $cases$
declare q text:='Semester 1 starts on 22 February 2027'; p jsonb; r jsonb;
begin
 p:=jsonb_build_array(jsonb_build_object('period','Semester 1','date','2027-02-22','quote',q));
 r:=security.calendar_gap_periods_v1(q,p,2027);
 if r#>>'{periods,0,starts,0,date}' is distinct from '2027-02-22' then raise exception 'verbatim start refused %',r; end if;
 if security.calendar_gap_periods_v1(q,jsonb_set(p,'{0,date}','"2027-02-23"'),2027)->>'reason' is distinct from 'QUOTE_DATE_MISMATCH' then raise exception 'changed day accepted'; end if;
 if security.calendar_gap_periods_v1(replace(q,'starts','ends'),p,2027) ? 'periods' then raise exception 'invented start accepted'; end if;
 if security.calendar_gap_periods_v1(q,p||p,2027) ? 'periods' then raise exception 'conflicting period accepted'; end if;
 if security.calendar_gap_periods_v1(q,jsonb_set(p,'{0,campus}','"Overseas"'),2027) ? 'periods' then raise exception 'campus scope lost'; end if;
 if security.calendar_gap_periods_v1(q,p,2028) ? 'periods' then raise exception 'wrong edition accepted'; end if;
end $cases$;
