-- Rehearsal only. Exercises the real plan-gate selector on the current mapping and stored bound evidence.
do $cases$
declare gate jsonb:='{"passed":false,"linked_courses":92,"planned_courses":70,"unplanned_by_reason":{"bound_link_outside_url_pattern":22,"bound_link_off_host":0,"on_host_in_pattern_not_planned":0,"active_courses_without_bound_link":12}}';
        sample record; gap bigint; same bigint; trial jsonb; mark text:='rollback-'||txid_current()::text;
begin
  if not security.engine_pattern_gap_v1(gate) or security.engine_pattern_gap_v1(jsonb_set(gate,'{unplanned_by_reason,bound_link_off_host}','1'))
    or security.engine_pattern_gap_v1(jsonb_set(gate,'{planned_courses}','69')) or security.engine_pattern_gap_v1(gate-'linked_courses')
    then raise exception 'Reported reason did not reconcile to the linked denominator'; end if;
  gap:=security.engine_gap_open_v1('coverage','country','ZZ',null,'fees','{"count":1}','rollback',mark);
  same:=security.engine_gap_open_v1('coverage','country','ZZ',null,'fees','{"count":2}','rollback',mark);
  if gap is distinct from same or not exists(select from pipeline.gap_register where id=gap and evidence='{"count":2}') then raise exception 'Duplicates were not coalesced'; end if;
  update pipeline.gap_register set state='rejected' where id=gap;
  perform security.engine_gap_open_v1('coverage','country','ZZ',null,'fees','{"count":3}','rollback',mark);
  if not exists(select from pipeline.gap_register where id=gap and state='rejected' and evidence='{"count":2}') then raise exception 'A repeated observation reopened or modified a reviewed gap'; end if;
  select * into strict sample from pipeline.engine_gap_inputs where kind='bound_link_outside_url_pattern' order by observed_at desc limit 1;
  gap:=security.engine_gap_open_v1(sample.kind,sample.scope,sample.key,sample.provider,sample.module,sample.evidence,sample.source,sample.source_key);
  trial:=security.engine_url_pattern_candidate_v1(gap);
  if trial->>'pattern' is null or (trial->>'evidence_count')::integer <1 or trial->'ai_usd'<>'0' or trial->'firecrawl_usd'<>'0' then raise exception 'No deterministic candidate: %',trial; end if;
  if not exists(select from pipeline.mapping_module_state where provider_id=sample.provider and module=sample.module and active_version=(trial->>'base_version')::integer) then raise exception 'A trial changed the active mapping'; end if;
end $cases$;
