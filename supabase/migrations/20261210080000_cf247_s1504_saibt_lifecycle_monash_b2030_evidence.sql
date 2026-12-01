-- CF-247 s1504 (1 Dec 2026, S1-Build single engineering channel; Platform Admin 12:06 and 12:33 AEDT, Priority 2 items 1 and 2). Two record corrections.
-- 1. BL-5, SAIBT 081518K (course 7f8eeb89, Diploma of Health Science). TEQSA cancelled the provider's ESOS registration on 28 Jun 2026. The Layer 1
--    register already shows the provider registration 02193C ended (valid_to 1 Oct 2026, checked 3 Nov), but the course registration 081518K stayed
--    "active" with valid_to 1 Oct 2026, and the course stayed active and open to international students. Now: the course registration is ended, the
--    course is inactive and not open to international students. Nothing is deleted: the registration row, the register observations and the evidence
--    stay as history. No manual lock is set (the change is the register's own, made once here). The other 8 SAIBT courses and the 701 course
--    registrations platform-wide still "active" past their valid_to are not changed here (a bulk withdrawal is held for the Platform Admin).
-- 2. Monash B2030. Both stored copies of the B2030 pages print "CRICOS code: 097258E" only (read 1 Dec 2026): 08fc35d3 (monash.edu/study/course/B2030,
--    bound to 097258E by CRICOS code) and 3d945a94 (the B2030 handbook page). Their evidence metadata still named 086380E (4236e286). The metadata now
--    names 097258E (c541d44f) and keeps the earlier course as reattributed_from. The capture is immutable: source URL, storage path, content hash and
--    capture time are unchanged (post-check). 086380E stays held; no row is moved or copied to it or from it; 0101584, 085445A, 085528J and 085537G are
--    not touched (post-check).
-- G1: no job. G2: no value. G3: no consumer object's shape changes (checked); the consumer reads the course's new state. Locks and cron unchanged. No spend.
-- Replaces: nothing
-- Retires: nothing

do $g$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'guard: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if not exists (select 1 from catalogue.provider_registrations r where r.provider_id = 'c001e5eb-bb39-4bf9-8284-ad13b7dd912f' and r.registration_code = '02193C' and r.status = 'ended' and r.valid_to = '2026-10-01') then
    raise exception 'pre-check: the SAIBT provider registration is not ended on 1 Oct 2026 as read';
  end if;
  if not exists (select 1 from catalogue.course_registrations r where r.id = 'a8fe3b90-6282-4d47-bee3-4249ecb9fcc9' and r.course_id = '7f8eeb89-7817-4843-b082-fe6a1d2c6cb3' and r.registration_code = '081518K' and r.status = 'active' and r.valid_to = '2026-10-01') then
    raise exception 'pre-check: the 081518K course registration is not as read';
  end if;
  if exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = '7f8eeb89-7817-4843-b082-fe6a1d2c6cb3') then
    raise exception 'pre-check: 081518K has a manual lock; a person decides';
  end if;
  if (select count(*) from pipeline.evidence_artifacts e where e.id in ('08fc35d3-3f97-4edf-a382-20389acf538e', '3d945a94-dac2-4d49-826c-6e9f1dac1c4e')
        and e.metadata->>'course_id' = '4236e286-05cc-471f-9c98-b8c3a50dfc70') <> 2 then
    raise exception 'pre-check: the two B2030 copies do not name 086380E as read';
  end if;
end $g$;

create temp table s1504_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job where active) cron,
       (select jsonb_agg(jsonb_build_object('id', e.id, 'u', e.source_url, 'p', e.storage_path, 'h', e.content_hash, 'c', e.captured_at) order by e.id) from pipeline.evidence_artifacts e
         where e.id in ('08fc35d3-3f97-4edf-a382-20389acf538e', '3d945a94-dac2-4d49-826c-6e9f1dac1c4e')) caps,
       (select md5(string_agg(to_jsonb(k)::text, '|' order by k.id)) from catalogue.courses k where k.course_code in ('086380E', '0101584', '085445A', '085528J', '085537G')) held_courses;

-- 1. SAIBT 081518K
update catalogue.course_registrations set status = 'ended'
 where id = 'a8fe3b90-6282-4d47-bee3-4249ecb9fcc9' and status = 'active' and valid_to = '2026-10-01';
update catalogue.courses set lifecycle_status = 'inactive', open_to_international = false, updated_at = now()
 where id = '7f8eeb89-7817-4843-b082-fe6a1d2c6cb3' and lifecycle_status = 'active';
insert into pipeline.manual_edit_log (entity, entity_id, field, action, before, after, reason, actor)
values ('course', '7f8eeb89-7817-4843-b082-fe6a1d2c6cb3', 'lifecycle_status', 'register_reconcile',
        jsonb_build_object('lifecycle_status', 'active', 'open_to_international', true, 'registration_status', 'active'),
        jsonb_build_object('lifecycle_status', 'inactive', 'open_to_international', false, 'registration_status', 'ended'),
        'CF-247 s1504 (BL-5): TEQSA ESOS cancellation 28 Jun 2026; CRICOS provider 02193C ended and course registration 081518K valid to 1 Oct 2026 (Platform Admin 1 Dec 2026)', null);
insert into search.refresh_requests(requested_by) values ('course 7f8eeb89 register reconcile (s1504)');

-- 2. Monash B2030 evidence names 097258E
update pipeline.evidence_artifacts
   set metadata = metadata || jsonb_build_object('course_id', 'c541d44f-1991-4165-8706-79567c6768ec',
                                                 'reattributed', jsonb_build_object('from_course_id', '4236e286-05cc-471f-9c98-b8c3a50dfc70', 'from_code', '086380E', 'to_code', '097258E',
                                                                                    'basis', 'the stored copy prints CRICOS code: 097258E only', 'change', 's1504', 'at', now()))
 where id in ('08fc35d3-3f97-4edf-a382-20389acf538e', '3d945a94-dac2-4d49-826c-6e9f1dac1c4e')
   and metadata->>'course_id' = '4236e286-05cc-471f-9c98-b8c3a50dfc70';

do $p$
declare b record;
begin
  select * into b from s1504_before;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job where active) <> b.cron then raise exception 'post-check: locks or cron changed'; end if;
  if (select jsonb_agg(jsonb_build_object('id', e.id, 'u', e.source_url, 'p', e.storage_path, 'h', e.content_hash, 'c', e.captured_at) order by e.id) from pipeline.evidence_artifacts e
        where e.id in ('08fc35d3-3f97-4edf-a382-20389acf538e', '3d945a94-dac2-4d49-826c-6e9f1dac1c4e')) is distinct from b.caps then
    raise exception 'post-check: a capture changed';
  end if;
  if (select md5(string_agg(to_jsonb(k)::text, '|' order by k.id)) from catalogue.courses k where k.course_code in ('086380E', '0101584', '085445A', '085528J', '085537G')) is distinct from b.held_courses then
    raise exception 'post-check: a held or protected course changed';
  end if;
  if (select count(*) from pipeline.evidence_artifacts e where e.id in ('08fc35d3-3f97-4edf-a382-20389acf538e', '3d945a94-dac2-4d49-826c-6e9f1dac1c4e')
        and e.metadata->>'course_id' = 'c541d44f-1991-4165-8706-79567c6768ec') <> 2 then raise exception 'post-check: B2030 copies not re-attributed'; end if;
  if not exists (select 1 from catalogue.courses k where k.id = '7f8eeb89-7817-4843-b082-fe6a1d2c6cb3' and k.lifecycle_status = 'inactive' and k.open_to_international = false) then
    raise exception 'post-check: 081518K not reconciled';
  end if;
  if (security.consumer_api_check_v1()->>'functions')::int <> 75 then raise exception 'post-check: consumer API changed'; end if;
end $p$;
