-- Synthetic crawl and setting changes are inside the integration transaction.
do $test$
declare
  provider uuid;
  crawl uuid:=gen_random_uuid();
  gap_count integer;
begin
  if security.brain_crawl_class_v1('failed','DIRECT_HTTP_403; FIRECRAWL_CHALLENGE:marker:challenge-platform')
      is distinct from 'challenge_page'
    or security.brain_crawl_class_v1('failed','DIRECT_CHALLENGE:title:just a moment; FIRECRAWL_NOT_ACCEPTED_403')
      is distinct from 'challenge_page'
    or security.brain_crawl_class_v1('failed','REDIRECTED: https://outside.invalid/; FIRECRAWL_CHALLENGE:marker:captcha')
      is distinct from 'page_moved'
    or security.brain_crawl_class_v1('failed','DIRECT_HTTP_404; FIRECRAWL_NOT_ACCEPTED_NO_ANSWER')
      is distinct from 'page_moved'
    or security.brain_crawl_class_v1('refused','spend ondemand_allowance') is distinct from 'spend_cap_reached'
    or security.brain_crawl_class_v1('failed','DIRECT_HTTP_403; FIRECRAWL_NOT_ACCEPTED_404') is not null
    or security.brain_crawl_class_v1('failed','ROBOTS_DISALLOWED') is not null
    or security.brain_crawl_class_v1('done','DIRECT_CHALLENGE:title:access denied') is not null then
    raise exception 's1696: crawler evidence was misclassified';
  end if;

  select id into strict provider from catalogue.providers order by id limit 1;
  update pipeline.platform_toolset_settings set value='1' where toolset_key='pipeline' and key='brain.crawl_lookback_hours';
  insert into pipeline.ondemand_crawls(id,provider_id,mapping_version,reservation_key,include_paths,page_limit,
    state,refused,reason,requested_via,created_at,finished_at,page_url)
  values(crawl,provider,1,'s1696-'||crawl,'{}',1,'failed','DIRECT_CHALLENGE:marker:captcha',
    's1696 fixture','s1696',now()-interval '61 minutes',now()-interval '1 hour',
    'https://example.invalid/private?fixture=value');

  if security.brain_crawl_ingest_v1(1)<>1 then
    raise exception 's1696: the oldest eligible crawl was not opened';
  end if;
  perform security.brain_crawl_ingest_v1(1);
  select count(*) into gap_count from pipeline.gap_register g join pipeline.brain_gap_progress p on p.gap_id=g.id
  join pipeline.enrichment_flags f on f.id=p.flag_id
  where g.gap_kind='d68_roadblock' and g.scope_key=provider::text and g.module='crawl' and g.source_key='crawl:'||crawl
    and g.evidence= jsonb_build_object('class_key','challenge_page','crawl_id',crawl,'finished_at',now()-interval '1 hour')
    and (f.source,f.kind,f.entity,f.entity_key)=('brain-detector','soft','ondemand_crawl',crawl::text)
    and (p.class_key,p.state)=('challenge_page','queued');
  if gap_count<>1 then raise exception 's1696: wrong scope, evidence exposure or duplicate progress'; end if;

  begin
    perform public.svc_engine_gap_record_v1('d68_roadblock','university',provider::text,provider,
      'crawl','forged-'||crawl,'{"class_key":"challenge_page"}');
    raise exception 's1696: public gap intake accepted a D68 detector identity';
  exception when raise_exception then
    if sqlerrm<>'Invalid typed gap or missing scoped evidence' then raise; end if;
  end;
end $test$;
do $done$ begin raise exception 'CF-DBTEST-PASSED s1696 (typed, private, idempotent crawler intake)'; end $done$;
