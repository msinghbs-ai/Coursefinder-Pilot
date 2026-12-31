-- Guards: CF-247 s2371 AdmitNow-WholeUniversity (S2-BUILD-FINISH-V743 §8c item 5). Run after its own migration, then rolled back.
-- No university, course or value is written here: an Australian university and one of New Zealand or Canada with a switched-on module are picked at
-- run time; counts on the units are set inside the rolled-back transaction to prove the report.
--   (A) preview asks nothing and names what it would ask; a field whose module is off for the university is skipped by name;
--   (B) the same for a university of New Zealand or Canada;
--   (C) one real call (rolled back) makes one bundle of the Admit now requests, one per scope, through the lane's own key; nothing is written yet;
--   (D) the report: per field read, filled, unchanged, held by reason and not_on_this_page; settled only when every request is;
--   (E) an unchanged run reports 0 filled; (F) callers: the call is service only, the report is not open to anon.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare v_au uuid; v_other uuid; p jsonb; r jsonb; s jsonb; v_bundle uuid; v_unit uuid; v_req uuid; v_n int; v_course uuid; v_fields text[];
begin
  -- an Australian university with at least one switched-on module and one switched off, and one of New Zealand or Canada with a switched-on module
  select pr.id into v_au from catalogue.providers pr join ref.countries rc on rc.id = pr.country_id
   where pr.lifecycle_status = 'active' and rc.iso_alpha2 = 'AU'
     and exists (select 1 from pipeline.mapping_module_state s where s.provider_id = pr.id and s.active_version is not null)
     and exists (select 1 from catalogue.courses c where c.provider_id = pr.id and c.lifecycle_status = 'active')
   order by (select count(*) from pipeline.mapping_module_state s where s.provider_id = pr.id and s.active_version is not null), pr.id limit 1;
  select pr.id into v_other from catalogue.providers pr join ref.countries rc on rc.id = pr.country_id
   where pr.lifecycle_status = 'active' and rc.iso_alpha2 in ('NZ', 'CA')
     and exists (select 1 from pipeline.mapping_module_state s where s.provider_id = pr.id and s.active_version is not null)
     and exists (select 1 from catalogue.courses c where c.provider_id = pr.id and c.lifecycle_status = 'active')
   order by pr.id limit 1;
  if v_au is null or v_other is null then raise exception 's2371 setup: no university of each kind (% / %)', v_au, v_other; end if;
  v_fields := security.pipeline_list_v1('admit_now.university_fields', '[]'::jsonb) || security.pipeline_list_v1('admit_now.named_course_fields', '[]'::jsonb);

  -- (A) and (B)
  foreach v_unit in array array[v_au, v_other] loop
    select count(*) into v_n from pipeline.admit_now_requests;
    p := public.svc_admit_now_university_v1('uniadmit', v_unit, true);
    if (p ->> 'preview')::boolean is not true then raise exception 's2371 (A): preview answered %', p; end if;
    if (select count(*) from pipeline.admit_now_requests) <> v_n then raise exception 's2371 (A): preview asked something'; end if;
    -- every field is either asked or skipped by name, never both, never lost
    if (select count(*) from unnest(v_fields) f
         where (p -> 'university_fields') ? f or (p -> 'named_course_fields') ? f
            or exists (select 1 from jsonb_array_elements(p -> 'skipped') k where k ->> 'field' = f)) <> cardinality(v_fields) then
      raise exception 's2371 (A/B): a field is lost: %', p; end if;
    if exists (select 1 from jsonb_array_elements(p -> 'skipped') k
                where k ->> 'why' = 'module_not_switched_on'
                  and exists (select 1 from pipeline.mapping_module_state s where s.provider_id = v_unit and s.module = k ->> 'field' and s.active_version is not null)) then
      raise exception 's2371 (A/B): a switched-on module was skipped: %', p; end if;
    if exists (select 1 from pipeline.mapping_module_state s where s.provider_id = v_unit and s.active_version is not null
                 and s.module = any (v_fields) and not ((p -> 'university_fields') ? s.module or (p -> 'named_course_fields') ? s.module)) then
      raise exception 's2371 (A/B): a switched-on field is not asked: %', p; end if;
  end loop;

  -- (C)
  r := public.svc_admit_now_university_v1('uniadmit', v_au, false);
  v_bundle := (r ->> 'bundle')::uuid;
  if v_bundle is null then raise exception 's2371 (C): no bundle: %', r; end if;
  if (select cardinality(request_ids) from pipeline.admit_now_bundles where id = v_bundle)
     <> (case when jsonb_array_length(r -> 'university_fields') > 0 then 1 else 0 end) + (case when jsonb_array_length(r -> 'named_course_fields') > 0 then 1 else 0 end) then
    raise exception 's2371 (C): one request per scope expected: %', r; end if;
  if exists (select 1 from pipeline.admit_now_requests q join pipeline.admit_now_bundles b on q.id = any (b.request_ids) where b.id = v_bundle and q.lane <> 'uniadmit') then
    raise exception 's2371 (C): a request is not under the lane key'; end if;

  -- (D) and (E): set counts on the bundle's units as a run would, then read the one report
  s := public.admit_now_university_status_v1(v_bundle);
  if (s ->> 'settled')::boolean then raise exception 's2371 (D): settled before the run: %', s; end if;
  select ru.unit_id, ru.request_id into v_unit, v_req from pipeline.admit_now_request_units ru join pipeline.admit_now_bundles b on ru.request_id = any (b.request_ids)
   where b.id = v_bundle limit 1;
  update pipeline.admit_now_units set counts = jsonb_build_object((select fields[1] from pipeline.admit_now_units where id = v_unit),
           jsonb_build_object('read', 5, 'filled', 0, 'replaced', 0, 'unchanged', 4, 'failed', 0, 'held', jsonb_build_object('s2371 test reason', 1)))
   where id = v_unit;
  select c.id into v_course from catalogue.courses c where c.provider_id = v_au and c.lifecycle_status = 'active' limit 1;
  insert into pipeline.course_field_absence (course_id, field, absence_class, reason, classified_at, reeval_trigger)
  values (v_course, (select fields[1] from pipeline.admit_now_units where id = v_unit), 'not_on_this_page', 's2371 test', now(), 'page_change')
  on conflict (course_id, field) do update set absence_class = 'not_on_this_page', resolved_at = null, classified_at = now();
  update pipeline.admit_now_requests set state = 'done' where id in (select unnest(request_ids) from pipeline.admit_now_bundles where id = v_bundle);
  s := public.admit_now_university_status_v1(v_bundle);
  if (s ->> 'settled')::boolean is not true then raise exception 's2371 (D): not settled after the run: %', s; end if;
  if (s #>> array['fields', (select fields[1] from pipeline.admit_now_units where id = v_unit), 'unchanged'])::int <> 4
     or (s #>> array['fields', (select fields[1] from pipeline.admit_now_units where id = v_unit), 'held', 's2371 test reason'])::int <> 1
     or (s #>> array['fields', (select fields[1] from pipeline.admit_now_units where id = v_unit), 'filled'])::int <> 0
     or (s #>> array['fields', (select fields[1] from pipeline.admit_now_units where id = v_unit), 'not_on_this_page'])::int < 1 then
    raise exception 's2371 (D/E): the report is wrong: %', s; end if;

  -- (F)
  if has_function_privilege('authenticated', 'public.svc_admit_now_university_v1(text,uuid,boolean)', 'execute') then raise exception 's2371 (F): the call is open'; end if;
  if has_function_privilege('anon', 'public.admit_now_university_status_v1(uuid)', 'execute') then raise exception 's2371 (F): the report is open to anon'; end if;
  begin
    perform public.svc_admit_now_university_v1('not-a-lane', v_au, true);
    raise exception 's2371 (F): an unknown lane was accepted';
  exception when insufficient_privilege then null; end;

  raise exception 'CF-DBTEST-PASSED s2371: AU % · other % · bundle % · %', v_au, v_other, v_bundle, s -> 'fields';
end $t$;
