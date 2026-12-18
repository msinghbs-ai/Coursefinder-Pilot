-- CF-247 s2026: rolled-back changed-case proof (native refusal, unlisted course, expiry required, scope replaced after binding)
do $t$
declare w pipeline.brain_fee_schedule_work; reg pipeline.fee_schedule_registrations; ev pipeline.evidence_artifacts; v_c uuid; v_c2 uuid; r jsonb; s1 jsonb; s2 jsonb; ok int := 0; e text;
begin
  select bw.* into w from pipeline.brain_fee_schedule_work bw join pipeline.gap_register g on g.id = bw.gap_id and g.state = 'open'
    join pipeline.fee_schedule_registrations fr on fr.schedule_key = bw.schedule_key and fr.state = 'active' and not fr.capture_only
   where bw.evidence_id is not null order by bw.gap_id limit 1;
  if w.gap_id is null then raise exception 'no open fee work to test with'; end if;
  select * into reg from pipeline.fee_schedule_registrations where schedule_key = w.schedule_key;
  select * into ev from pipeline.evidence_artifacts where id = w.evidence_id;
  select c.id into v_c from catalogue.courses c where c.provider_id = w.provider_id order by c.id limit 1;
  select c.id into v_c2 from catalogue.courses c where c.provider_id = w.provider_id and c.id <> v_c order by c.id limit 1;

  -- expiry required
  begin perform security.authorised_key_scope_set_v1(w.provider_id, 'fees', 'fee_schedule:' || reg.schedule_key, array[v_c], 'TEST-AUTH', null,
      jsonb_build_object('evidence_id', ev.id, 'sha256', ev.content_hash), 'rolled-back test scope');
    raise exception 'scope without expiry accepted';
  exception when sqlstate '22023' then null; end;
  ok := ok + 1;

  s1 := security.authorised_key_scope_set_v1(w.provider_id, 'fees', 'fee_schedule:' || reg.schedule_key, array[v_c], 'TEST-AUTH', now() + interval '1 hour',
          jsonb_build_object('evidence_id', ev.id, 'sha256', ev.content_hash), 'rolled-back test scope');
  -- native writer: no commit context -> refused
  begin
    perform public.svc_fee_schedule_apply(reg.provider_cricos, reg.fee_year, ev.storage_path, reg.url, ev.content_hash, reg.schedule_key,
      jsonb_build_array(jsonb_build_object('course_id', v_c, 'course_cricos', '000000A', 'amount', 1, 'quote', 'x')));
    raise exception 'native writer accepted a restricted list without the verified apply';
  exception when sqlstate '42501' then get stacked diagnostics e = message_text; if e not like 'AUTHORISED_SCOPE_REQUIRED%' then raise exception 'wrong refusal: %', e; end if; end;
  -- native writer: commit context but an unlisted course -> refused
  perform set_config('cf.authorised_scope_commit', (s1->>'id') || ':' || (s1->>'digest'), true);
  begin
    perform public.svc_fee_schedule_apply(reg.provider_cricos, reg.fee_year, ev.storage_path, reg.url, ev.content_hash, reg.schedule_key,
      jsonb_build_array(jsonb_build_object('course_id', v_c2, 'course_cricos', '000000A', 'amount', 1, 'quote', 'x')));
    raise exception 'native writer accepted an unlisted course';
  exception when sqlstate '42501' then get stacked diagnostics e = message_text; if e not like 'OUT_OF_AUTHORISED_SCOPE%' then raise exception 'wrong refusal: %', e; end if; end;
  perform set_config('cf.authorised_scope_commit', '', true);
  ok := ok + 1;

  -- dispatch binds the scope at the first step, then a replacement scope holds the work
  perform security.brain_fee_schedule_step_v1(w.gap_id, 'year_context_read');
  if (select authorised_scope->>'digest' from pipeline.brain_fee_schedule_work where gap_id = w.gap_id) is distinct from s1->>'digest' then
    raise exception 'scope not bound at the first step: %', (select authorised_scope from pipeline.brain_fee_schedule_work where gap_id = w.gap_id); end if;
  s2 := security.authorised_key_scope_set_v1(w.provider_id, 'fees', 'fee_schedule:' || reg.schedule_key, array[v_c, v_c2], 'TEST-AUTH-2', now() + interval '1 hour',
          jsonb_build_object('evidence_id', ev.id, 'sha256', ev.content_hash), 'rolled-back replacement scope');
  r := security.brain_fee_schedule_step_v1(w.gap_id, 'year_context_read');
  if r->>'reason' is distinct from 'AUTHORISED_SCOPE_CHANGED_SINCE_PREVIEW' then raise exception 'replacement not held: %', r; end if;
  ok := ok + 1;

  -- the registration's own parameters are part of the fee digest
  update pipeline.fee_schedule_registrations set amount_header_quote = coalesce(amount_header_quote, '') || ' changed' where schedule_key = reg.schedule_key;
  if security.authorised_key_scope_check_v1(w.provider_id, 'fees', 'fee_schedule:' || reg.schedule_key, ev.id, ev.content_hash)->>'problem' is distinct from 'AUTHORISED_SCOPE_CONFIG_CHANGED' then
    raise exception 'registration change not detected'; end if;
  ok := ok + 1;
  raise exception 'CF-DBTEST-PASSED s2026 % groups', ok;
end $t$;
