-- Disposable transactional rehearsal companion to the moved-page migration.
do $case$
declare t record;
begin
 for t in select * from (values
 ('https://example.edu/2026/course',true),
 ('https://example.edu/handbook?year=2026',true),
 ('https://example.edu/handbook?year=2027',false),
 ('https://example.edu/courses/2026018',false),
 ('https://example.edu/2026/course?year=2027',false),
 ('https://example.edu/courses/arts#2025',false)) v(url,expected)
 loop
  if security.page_moved_stale_edition_v1(t.url,2027) is distinct from t.expected then raise exception 'edition case %',t.url; end if;
 end loop;
end $case$;

-- No URL identity means no capture, no search and no canonical write, even with a real queued D68 gap.
do $held$
declare example bigint; observation jsonb; before_captures bigint; after_captures bigint;
begin
 select a.gap_id into example from pipeline.brain_gap_progress a
 join pipeline.gap_register g on g.id=a.gap_id join pipeline.ondemand_crawls c on c.provider_id=g.provider_id and c.id=(g.evidence->>'crawl_id')::uuid
 where a.class_key='page_moved' and a.state='queued' and c.page_url is not null
  and not exists(select from security.page_moved_courses_v1(c.provider_id,c.page_url)) order by a.gap_id limit 1;
 if example is null then raise exception 'No unbound original crawl in the rollback cohort'; end if;
 select count(*) into before_captures from pipeline.ondemand_crawls;
 observation:=security.page_moved_step_v1(example,'map');
 select count(*) into after_captures from pipeline.ondemand_crawls;
 if observation->>'reason' is distinct from 'OLD_ADDRESS_COURSE_UNBOUND_OR_AMBIGUOUS' or before_captures<>after_captures
    or exists(select from pipeline.page_moved_jobs j where j.gap_id=example and (j.candidate_url is not null or j.capture_id is not null)) then
  raise exception 'Unbound crawl opened a capture or bound a course %',observation; end if;
end $held$;

-- The catalogue row is the D74 consumer contract. Replaying an existing exact link creates no canonical row or receipt.
do $official$
declare sample record; gp bigint; seen jsonb; before_events bigint;
begin
 select cp.course_id,cp.provider_id,cp.url,e.id evidence_id,e.content_hash,l.id link_id into strict sample
 from pipeline.coverage_course_pages cp join catalogue.courses c on c.id=cp.course_id and c.lifecycle_status='active' and c.open_to_international
 join catalogue.course_links l on l.course_id=c.id and l.url=cp.url and l.link_type in ('official','official_course') and l.status='active'
 join pipeline.evidence_artifacts e on e.id=cp.evidence_id and e.source_url=cp.url and e.content_hash~'^[0-9a-f]{64}$'
 where cp.status='bound' and cp.read_status='read' and cp.identity_basis='cricos_code' and e.storage_path is not null and (e.valid_to is null or e.valid_to>now())
 and security.provider_page_host_v1(cp.provider_id,cp.url)='own' and not security.layer4_entity_or_parent_blocked('course',c.id,'operational')
 and not exists(select from pipeline.manual_locks m where m.entity='course' and m.entity_id=c.id and m.field in ('all','official_url','course_url'))
 limit 1;
 select p.gap_id into strict gp from pipeline.brain_gap_progress p where p.class_key='page_moved' and not exists(select from pipeline.page_moved_jobs j where j.gap_id=p.gap_id) limit 1;
 insert into pipeline.page_moved_jobs(gap_id,provider_id,old_url,edition,course_id,candidate_url,evidence_id,sha256)
 values(gp,sample.provider_id,sample.url,2027,sample.course_id,sample.url,sample.evidence_id,sample.content_hash);
 select count(*) into before_events from pipeline.admin_control_events where target=sample.link_id::text;
 seen:=security.page_moved_official_v1(gp);
 if seen->>'status' is distinct from 'solved' or seen->>'unchanged' is distinct from 'true' or not exists(
   select from catalogue.course_links where id=(seen->>'course_link_id')::uuid and course_id=sample.course_id and url=sample.url and status='active')
 or before_events<>(select count(*) from pipeline.admin_control_events where target=sample.link_id::text)
 then raise exception 'existing-link read-back or replay failed %',seen; end if;
 update pipeline.page_moved_jobs set sha256=repeat('0',64) where gap_id=gp;
 if security.page_moved_official_v1(gp)->>'reason' is distinct from 'NATIVE_OFFICIAL_BINDING_REQUIRED' then raise exception 'wrong retained bytes accepted'; end if;
end $official$;

-- Provider isolation, the exact retained URL and the international view are independent checks.
do $held_view$
declare observation record; sample record;
begin
 select b.provider_id,d.evidence_id,b.reporting_year into strict sample from pipeline.d74_field_batches b
 join pipeline.d74_row_dispositions d on d.batch_id=b.id join pipeline.evidence_artifacts e on e.id=d.evidence_id
 where d.reason='OFFICIAL_COURSE_BINDING_MISSING' and e.source_url ilike '%studentType=dom&%' limit 1;
 select * into strict observation from security.page_moved_held_identity_v1(sample.provider_id,sample.evidence_id,sample.reporting_year);
 if observation.reason is distinct from 'DOMESTIC_COURSE_VIEW' then raise exception 'Domestic retained page escaped: %',observation.reason; end if;
 if exists(select from security.page_moved_held_identity_v1(gen_random_uuid(),sample.evidence_id,sample.reporting_year)) then
   raise exception 'Held evidence crossed providers'; end if;
end $held_view$;
