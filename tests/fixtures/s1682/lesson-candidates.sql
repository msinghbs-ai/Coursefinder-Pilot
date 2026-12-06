-- CF-247 s1682. Append only in a rolled-back rehearsal. Exercises the hourly entry point twice.
do $cases$
declare
  provider uuid := (select id from catalogue.providers order by id limit 1);
  marker text := 's1682-rehearsal-' || txid_current()::text;
  hold_ids bigint[] := '{}';
  fact bigint;
  payload jsonb;
  n integer;
begin
  update pipeline.platform_toolset_settings set value = '2'
    where toolset_key = 'pipeline' and key in ('lessons.hold_min_count','rules.promote_after');
  for i in 1..2 loop
    insert into pipeline.admin_control_events(area, action, target, detail)
    values (marker, 'reader_hold', marker, jsonb_build_object('provider_id',provider,'reason','site drift',
      'action_code','reader_hold','reason_code','source_changed','evidence','stored example','before','original','after','held'))
    returning id into fact;
    hold_ids := array_append(hold_ids, fact);
  end loop;
  perform security.lessons_hold_tick_v1();
  perform security.lessons_hold_tick_v1();
  select count(*) into n from pipeline.rule_candidates where area=marker and reason_code='source_changed'
    and cohort_holds=2 and cohort_events=2 and evidence='"stored example"';
  if n <> 2 then raise exception 'candidate capture and deduplication: %',n; end if;
  payload := jsonb_build_object('provider_id',provider,'field','fees','method','source_match',
    'before','old','after','corrected','evidence','stored correction','follow_up_of',hold_ids[1]);
  insert into pipeline.admin_control_events(area,action,target,detail)
    values (marker,'reader_correct',marker,payload),(marker,'reader_correct',marker,payload),
           (marker,'reader_correct',marker,payload || jsonb_build_object('follow_up_of',hold_ids[2],'after','old'));
  if exists (select from pipeline.lesson_rule_proposals where area=marker) then
    raise exception 'duplicate or no-op counted as separate fixes';
  end if;
  insert into pipeline.admin_control_events(area,action,target,detail)
    values (marker,'reader_correct',marker,payload || jsonb_build_object('follow_up_of',hold_ids[2]));
  if not exists (select from pipeline.lesson_rule_proposals where area=marker and resolved_holds=2 and hold_events=hold_ids) then
    raise exception 'second distinct fix did not reach the configured threshold';
  end if;
end $cases$;
