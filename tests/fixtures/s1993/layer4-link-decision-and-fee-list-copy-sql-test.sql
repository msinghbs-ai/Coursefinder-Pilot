-- Guards: CF-247 s1993 (Platform Admin, approved by name 17 Dec 2026 18:59, item 4): official_course_link items are decided by the course page route;
-- an untagged stored copy of the registered fee list on the university's own host counts; a copy tagged for another university never does; the fee
-- list route prefers the registration's own form. One rolled-back transaction after the migration. Prints PASS/FAIL lines.
begin;
do $t$
declare d text;
begin
  d := pg_get_functiondef('security.layer4_review_decide_impl(uuid,text,text,jsonb)'::regprocedure);
  if d ~ 'elsif v_item\.field_code in \(''official_course_url'',''official_course_link''\) then[^\n]*\n\s+v_scalar:=security\.layer4_course_link_apply_impl'
    then raise notice 'PASS 1 official_course_link items go to the course page route'; else raise notice 'FAIL 1'; end if;
  d := pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure);
  if d ~ 'or \(e\.entity_id is null and coalesce\(e\.metadata->>''provider_id'',''''\)='''' and security\.provider_page_host_v1\(gap\.provider_id,e\.source_url\)=''own''\)\)'
     and d ~ 'e\.entity_id=gap\.provider_id or e\.metadata->>''provider_id''=gap\.provider_id::text'
    then raise notice 'PASS 2 an untagged own-host copy counts; a copy tagged for another university still does not'; else raise notice 'FAIL 2'; end if;
  if d ~ 'order by \(case when coalesce\(reg\.format,''pdf''\)=''html'' then coalesce\(e\.mime_type,''''\) like ''text/html%''\s+else coalesce\(e\.mime_type,''''\)=''application/pdf'' end\) desc'
    then raise notice 'PASS 3 the registration''s own form is preferred, then the newest'; else raise notice 'FAIL 3'; end if;
  if pg_get_functiondef('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure) ~ 'e\.entity_id is null and coalesce\(e\.metadata->>''provider_id'',''''\)='''''
     and pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure) ~ 'e\.entity_id is null and coalesce\(e\.metadata->>''provider_id'',''''\)='''''
    then raise notice 'PASS 4 source registration and the verified writer accept the same copy'; else raise notice 'FAIL 4'; end if;
end $t$;
rollback;
