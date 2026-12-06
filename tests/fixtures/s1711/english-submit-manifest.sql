-- COORD-279. Reproduce normal single-mapping submission using retained Divinity evidence.
-- Run through the rolled-back migration harness only. Queued pg_net requests roll back with it.
do $english_manifest$
declare provider constant uuid:='f4ed3151-b81e-46d9-8a6c-d7e302ab63ae'; ref_job constant uuid:='a9ca9390-55ac-47a9-b21b-495ef7d241bf';
 mapping jsonb; sample uuid[]; submission jsonb; manifest pipeline.reader_job_manifests; submitted_job uuid; seen uuid[]:='{}';
begin
 select v.mapping into strict mapping from pipeline.uni_adapter_mapping_versions v where v.provider_id=provider and v.version=5 and v.mapping ? 'english';
 select array_agg((item->>'evidence_id')::uuid order by item->>'evidence_id') into sample from pipeline.reader_job_manifests m
 cross join lateral jsonb_array_elements(m.items) item where m.job_id=ref_job;
 if cardinality(sample) is distinct from 16 then raise exception 'Expected the 16-item retained English qualification sample'; end if;
 submission:=public.svc_ondemand_submit_v1(provider,'page_text_v1',sample,'module-qualification',mapping,null,'COORD-279 rolled-back manifest regression','page-text-v1');
 for submitted_job in select value::uuid from jsonb_array_elements_text(submission->'jobs') loop
   select m.* into strict manifest from pipeline.reader_job_manifests m where m.job_id=submitted_job;
   if manifest.route<>'page_text_v1' or not(manifest.mappings @> jsonb_build_array(jsonb_build_object('provider_id',provider,
       'mapping_version',5,'mapping_sha256',encode(sha256(convert_to(mapping::text,'UTF8')),'hex')))) then
     raise exception 'Single explicit English mapping lost its persisted version or checksum'; end if;
   seen:=seen||array(select (item->>'evidence_id')::uuid from jsonb_array_elements(manifest.items) item);
 end loop;
 if cardinality(seen)<>cardinality(sample) or not(seen @> sample) then raise exception 'Manifested English sample differs from the submitted cohort'; end if;
end $english_manifest$;
