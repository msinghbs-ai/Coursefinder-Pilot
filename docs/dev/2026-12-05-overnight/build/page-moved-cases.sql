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
