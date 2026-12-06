do $test$
declare
  existing constant bigint:=112047;
  source_row pipeline.d74_row_dispositions;
  source_batch pipeline.d74_field_batches;
  source_artifact pipeline.evidence_artifacts;
  official_link catalogue.course_links;
  held_batch uuid;
  signed_text text;
  printed_course uuid;
  published_before integer;
  result jsonb;
begin
  select * into strict source_row from pipeline.d74_row_dispositions d where d.receipt_id=existing;
  select * into strict source_batch from pipeline.d74_field_batches b where b.id=source_row.batch_id;
  select * into strict source_artifact from pipeline.evidence_artifacts e where e.id=source_row.evidence_id;
  select l.* into strict official_link from catalogue.course_links l
    where l.course_id=source_row.course_id and l.url=source_artifact.source_url and l.evidence_id=source_artifact.id
      and l.status='active' and l.link_type in ('official_course','official') order by l.id limit 1;
  select text_read.output->>'text' into strict signed_text
    from pipeline.reader_job_item_results text_read join pipeline.reader_job_items item using(job_id,evidence_id,route)
    where text_read.evidence_id=source_artifact.id and text_read.evidence_sha256=source_artifact.content_hash
      and text_read.route='page_text_v1' and text_read.status='ok' and item.fenced
    order by text_read.recorded_at desc limit 1;
  select count(*) into published_before from catalogue.course_intakes i
    where i.course_id=source_row.course_id and i.status='active';

  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state)
    values(source_batch.provider_id,source_batch.job_id,source_batch.field,source_batch.reporting_year,'done')
    returning id into held_batch;
  insert into pipeline.d74_row_dispositions(batch_id,evidence_id,row_number,course_id,reason,sha256,quote,proof_ok)
    values(held_batch,source_row.evidence_id,source_row.row_number,null,'OFFICIAL_COURSE_BINDING_MISSING',
      source_row.sha256,source_row.quote,false);

  update catalogue.course_links set url=official_link.url||'?recheck_fixture_wrong_view=1' where id=official_link.id;
  if exists(select from pipeline.d74_official_link_rechecks q where q.source_batch_id=held_batch) then
    raise exception 'COORD-321: a different exact URL queued the held row';
  end if;
  update catalogue.course_links set url=official_link.url where id=official_link.id;
  if (select count(*) from pipeline.d74_official_link_rechecks q where q.source_batch_id=held_batch)<>1
    or not security.d74_official_link_recheck_ready_v1(source_batch.provider_id,source_batch.job_id,
      source_batch.reporting_year,source_batch.field,source_row.evidence_id,source_row.row_number) then
    raise exception 'COORD-321: exact native official-link binding did not queue the held row';
  end if;
  if security.d74_enqueue_official_link_recheck_v1(official_link.id)<>0 then
    raise exception 'COORD-321: the same official-link revision queued the hold twice';
  end if;
  select proved.course_id into strict printed_course from security.d74_official_link_recheck_identity_v1(
    source_batch.provider_id,source_batch.job_id,source_artifact.id,source_artifact.content_hash,source_artifact.source_url,signed_text) proved;
  if printed_course is distinct from source_row.course_id
    or exists(select from security.d74_official_link_recheck_identity_v1(source_batch.provider_id,source_batch.job_id,
      source_artifact.id,repeat('0',64),source_artifact.source_url,signed_text))
    or exists(select from security.d74_official_link_recheck_identity_v1(source_batch.provider_id,source_batch.job_id,
      source_artifact.id,source_artifact.content_hash,source_artifact.source_url,'Title without exact course CRICOS')) then
    raise exception 'COORD-321: link fallback lost exact CRICOS or same-artifact restrictions';
  end if;

  result:=security.d74_intake_batch_v1(source_batch.provider_id,source_batch.job_id,source_batch.reporting_year,40);
  if not exists(select from pipeline.d74_official_link_rechecks q
    where q.source_batch_id=held_batch and q.course_id=source_row.course_id and q.rechecked_batch_id is not null
      and q.reason='FIELD_ALREADY_FILLED')
    or (select count(*) from catalogue.course_intakes i where i.course_id=source_row.course_id and i.status='active')<>published_before then
    raise exception 'COORD-321: native recheck did not clear the binding hold without a duplicate write %',result;
  end if;
  if security.d74_official_link_recheck_ready_v1(source_batch.provider_id,source_batch.job_id,source_batch.reporting_year,
    source_batch.field,source_row.evidence_id,source_row.row_number) then
    raise exception 'COORD-321: settled link work remained queued';
  end if;
  raise exception 'CF-DBTEST-PASSED s1737 COORD-321 exact native official-link trigger, signed CRICOS, scoped D74 replay and durable disposition';
end $test$;
