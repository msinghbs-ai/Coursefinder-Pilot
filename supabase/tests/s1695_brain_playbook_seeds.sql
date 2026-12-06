-- Rolled-back proof that all D68 classes have one seed version and sensitive steps keep their prerequisites.
do $test$
declare
  actual text[];
begin
  if (select count(*) from pipeline.brain_playbooks where version=1 and not active)<>12
    or (select count(*) from pipeline.brain_playbook_steps where class_key<>'stall' and version=1 and not enabled)<>25
    or exists(select from pipeline.brain_playbooks where active and class_key<>'stall') then
    raise exception 'D68 seed catalog is incomplete or a draft was enabled';
  end if;

  select array_agg(action_kind order by position) into actual from pipeline.brain_playbook_steps
  where class_key='fee_schedule_source_missing' and version=1;
  if actual is distinct from array['schedule_preview','schedule_basis_check','registration_row','schedule_apply']
    or not exists(select from pipeline.brain_playbook_steps where class_key='fee_schedule_source_missing'
      and version=1 and position=2 and success_test='basis_aware_agreement_at_least_095') then
    raise exception 'C77 proof must precede registration and application';
  end if;

  select array_agg(action_kind order by position) into actual from pipeline.brain_playbook_steps
  where class_key='challenge_page' and version=1;
  if actual is distinct from array['stored_read','official_source_lookup','official_structured_read'] then
    raise exception 'D68 challenge responses require stored or alternative official evidence';
  end if;

  select array_agg(action_kind order by position) into actual from pipeline.brain_playbook_steps
  where class_key='qualification_dispatch_blocked' and version=1;
  if actual is distinct from array['requalify','mapping_activation_handoff'] then
    raise exception 'D56 handoff must follow the matching module qualification';
  end if;
end $test$;
do $done$ begin raise exception 'CF-DBTEST-PASSED s1695 (complete disabled catalog and gated order)'; end $done$;
