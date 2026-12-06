-- CF-247 s1764 integration fixture (COORD-20261207-342, P0). Run by scripts/ci/db-test.sh inside one transaction that always ends in an exception, so
-- nothing is kept. It passes only when the last block raises CF-DBTEST-PASSED.
-- T1: after the migration, no active fee of an earlier year sits beside an active reporting-year fee of the same course, type and audience,
--     except rows a manual lock or the write fence holds; the same for intakes.
-- T2: superseded rows are kept (never deleted), each with its active successor.
-- T3: the trigger: re-activating a reporting-year fee supersedes the course's earlier-year fee again.
-- T4: v3 items carry tuition.year_status, year_label and reporting_year; earlier-year intakes are marked; a reporting-year fee is "current".
-- T5: the Admin fee summary carries the reporting year and each fee's year status and label; Website v2 is unchanged (no year_status).

do $t1$
declare v_ry int := security.d74_reporting_year_v1(); n_fee int; n_int int;
begin
  if v_ry is distinct from extract(year from (now() at time zone 'Australia/Melbourne'))::int + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int then
    raise exception 'T1.0 reporting year %', v_ry; end if;
  select count(*) into n_fee from catalogue.course_fees f
   where f.status = 'active' and f.fee_year < v_ry
     and exists (select from catalogue.course_fees n where n.course_id = f.course_id and n.fee_type = f.fee_type and n.audience is not distinct from f.audience and n.status = 'active' and n.fee_year = v_ry)
     and not exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = f.course_id and l.field in ('tuition', 'fees', 'all'))
     and not exists (select from pipeline.work_resource_claims w where w.resource_key = security.mdg_fence_key_v1(f.course_id, 'fees') and w.state = 'active' and w.lease_until > clock_timestamp());
  if n_fee > 0 then raise exception 'T1.1 % earlier-year fees still active beside a % fee', n_fee, v_ry; end if;
  select count(*) into n_int from catalogue.course_intakes i
   where i.status = 'active' and i.intake_year < v_ry
     and exists (select from catalogue.course_intakes n where n.course_id = i.course_id and n.status = 'active' and n.intake_year = v_ry)
     and not exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = i.course_id and l.field in ('intakes', 'all'))
     and not exists (select from pipeline.work_resource_claims w where w.resource_key = security.mdg_fence_key_v1(i.course_id, 'intakes') and w.state = 'active' and w.lease_until > clock_timestamp());
  if n_int > 0 then raise exception 'T1.2 % earlier-year intakes still active beside a % intake', n_int, v_ry; end if;
end $t1$;

do $t2$
declare n int; n_orphan int;
begin
  select count(*), count(*) filter (where not exists (select from catalogue.course_fees n where n.course_id = f.course_id and n.fee_type = f.fee_type
                                                        and n.audience is not distinct from f.audience and n.status = 'active' and n.fee_year > f.fee_year))
    into n, n_orphan from catalogue.course_fees f where f.status = 'superseded' and f.notes like '%(s1764)%';
  if n < 100 then raise exception 'T2.1 only % fees superseded by s1764', n; end if;
  if n_orphan > 0 then raise exception 'T2.2 % superseded fees have no active successor', n_orphan; end if;
end $t2$;

do $t3$
declare v_ry int := security.d74_reporting_year_v1(); o record; s text;
begin
  select f.id old_id, n.id new_id into o from catalogue.course_fees f
    join catalogue.course_fees n on n.course_id = f.course_id and n.fee_type = f.fee_type and n.audience is not distinct from f.audience and n.status = 'active' and n.fee_year = v_ry
   where f.status = 'superseded' and f.notes like '%(s1764)%' and f.amount <> n.amount
     and not exists (select from pipeline.work_resource_claims w where w.resource_key = security.mdg_fence_key_v1(f.course_id, 'fees') and w.state = 'active' and w.lease_until > clock_timestamp())
   order by f.id limit 1;
  if o.old_id is null then raise exception 'T3.0 no superseded fee to test'; end if;
  perform set_config('cf.manual_edit', 'on', true);
  update catalogue.course_fees set status = 'inactive' where id = o.new_id;
  update catalogue.course_fees set status = 'active' where id = o.old_id;
  select status into s from catalogue.course_fees where id = o.old_id;
  if s <> 'active' then raise exception 'T3.1 the earlier-year fee did not re-activate without a % fee (%)', v_ry, s; end if;
  update catalogue.course_fees set status = 'active' where id = o.new_id;
  select status into s from catalogue.course_fees where id = o.old_id;
  if s <> 'superseded' then raise exception 'T3.2 the trigger did not supersede the earlier-year fee (%)', s; end if;
  perform set_config('cf.manual_edit', '', true);
end $t3$;

do $t4$
declare v_ry int := security.d74_reporting_year_v1(); r jsonb;
begin
  r := security.course_v3_year_status_v1(jsonb_build_object('tuition', jsonb_build_object('year', v_ry - 1, 'amount', 1),
                                                           'intakes', jsonb_build_array(jsonb_build_object('year', v_ry - 1), jsonb_build_object('year', v_ry), jsonb_build_object('year', null))));
  if r #>> '{tuition,year_status}' is distinct from 'previous_year' or r #>> '{tuition,year_label}' is distinct from (v_ry - 1) || ' fee, ' || v_ry || ' not yet published'
     or (r #>> '{tuition,reporting_year}')::int <> v_ry or (r #>> '{tuition,amount}')::int <> 1 then raise exception 'T4.1 tuition %', r->'tuition'; end if;
  if r #>> '{intakes,0,year_status}' is distinct from 'previous_year' or r #>> '{intakes,1,year_status}' is distinct from 'current' or r #> '{intakes,2}' ? 'year_status' then
    raise exception 'T4.2 intakes %', r->'intakes'; end if;
  r := security.course_v3_year_status_v1(jsonb_build_object('tuition', jsonb_build_object('year', v_ry)));
  if r #>> '{tuition,year_status}' is distinct from 'current' or r #> '{tuition,year_label}' <> 'null'::jsonb then raise exception 'T4.3 %', r->'tuition'; end if;
  if strpos(pg_get_functiondef('public.website_v3_course_item_r28(jsonb)'::regprocedure), 'security.course_v3_year_status_v1(security.course_v3_fields_v1(') = 0 then
    raise exception 'T4.4 the v3 item does not carry the year status'; end if;
end $t4$;

do $t5$
declare d text := pg_get_functiondef('security.admin_course_fee_summary(uuid)'::regprocedure); v jsonb; v_code text;
begin
  if strpos(d, '''reporting_year'',security.d74_reporting_year_v1()') = 0 then raise exception 'T5.1 the admin summary has no reporting year'; end if;
  if (length(d) - length(replace(d, '''year_label'',security.course_year_status_v1(cf.fee_year)', ''))) / length('''year_label'',security.course_year_status_v1(cf.fee_year)') <> 2 then
    raise exception 'T5.2 the admin fee rows do not carry the label'; end if;
  select d2.course_code into v_code from search.course_documents d2 where d2.course_code is not null and d2.provider_annual_tuition_amount is not null order by d2.course_code limit 1;
  v := public.website_v2_course(v_code);
  if v::text like '%year_status%' or v::text like '%not yet published%' then raise exception 'T5.3 Website v2 changed shape'; end if;
end $t5$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1764 (T1 no two fee years current, T2 kept with successors, T3 trigger, T4 v3 labels, T5 Admin and v2 unchanged)'; end $done$;
