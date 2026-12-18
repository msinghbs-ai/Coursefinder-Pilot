-- CF-247 s2024 Engine-AuthorisedKeyScope: rolled-back checks (no catalogue value; uses whatever rows exist)
do $t$
declare v_p uuid; v_i uuid; v_c uuid; v_c2 uuid; r jsonb; reg pipeline.fee_schedule_registrations; ev pipeline.evidence_artifacts; ok int := 0; prov uuid;
begin
  -- D74 entry points use the shared table; scope check includes the configuration digest
  select c.provider_id, i.id into v_p, v_i from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id limit 1;
  r := security.d74_authorised_scope_set_v1(v_p, 'deadline', array[v_i], 'TEST-AUTH', now() + interval '1 hour', 'rolled-back test scope');
  if not exists (select from pipeline.authorised_key_scopes s where s.id = (r->>'id')::bigint and s.operation = 'd74' and s.key_kind = 'intake') then raise exception 'shared table: %', r; end if;
  if not exists (select from security.d74_authorised_scope_v1(v_p, 'deadline') a where v_i = any (a.keys)) then raise exception 'd74 scope not read'; end if;
  -- a configuration change invalidates the scope (no fallback)
  update pipeline.authorised_key_scopes set config_digest = 'x' where id = (r->>'id')::bigint;
  if exists (select from security.d74_authorised_scope_v1(v_p, 'deadline')) then raise exception 'changed configuration still scoped'; end if;
  if security.authorised_key_scope_check_v1(v_p, 'deadline', 'd74', null, null)->>'problem' <> 'AUTHORISED_SCOPE_CONFIG_CHANGED' then raise exception 'config change reason'; end if;
  update pipeline.authorised_key_scopes set expires_at = now() - interval '1 second', config_digest = security.field_rules_digest_v1(v_p, 'deadline') where id = (r->>'id')::bigint;
  if security.authorised_key_scope_check_v1(v_p, 'deadline', 'd74', null, null)->>'problem' <> 'AUTHORISED_SCOPE_EXPIRED' then raise exception 'expiry reason'; end if;
  ok := ok + 1;

  -- fee scope: needs a registration of the university and its own stored document; binds the registration for good
  select r2.* into reg from pipeline.fee_schedule_registrations r2 where r2.state = 'active' and not r2.capture_only
    and exists (select from pipeline.evidence_artifacts e where e.source_url = r2.url and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$') limit 1;
  select pr.provider_id into prov from catalogue.provider_registrations pr where pr.status = 'active' and lower(pr.registration_scheme) = 'cricos' and upper(btrim(pr.registration_code)) = upper(reg.provider_cricos) limit 1;
  select e.* into ev from pipeline.evidence_artifacts e where e.source_url = reg.url and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$' limit 1;
  select c.id into v_c from catalogue.courses c where c.provider_id = prov limit 1;
  begin perform security.authorised_key_scope_set_v1(prov, 'fees', 'fee_schedule:' || reg.schedule_key, array[v_c], 'TEST-AUTH', null, null, 'rolled-back test scope');
    raise exception 'fee scope without a source accepted';
  exception when sqlstate '22023' then null; end;
  begin perform security.authorised_key_scope_set_v1(prov, 'fees', 'fee_schedule:' || reg.schedule_key, array[v_i], 'TEST-AUTH', null,
      jsonb_build_object('evidence_id', ev.id, 'sha256', ev.content_hash), 'rolled-back test scope');
    if not exists (select from catalogue.courses c where c.id = v_i) then raise exception 'an intake id accepted as a course'; end if;
  exception when sqlstate '22023' then null; end;
  if (security.fee_schedule_scope_status_v1(reg.schedule_key)->>'restricted')::boolean then raise exception 'restricted before binding'; end if;
  r := security.authorised_key_scope_set_v1(prov, 'fees', 'fee_schedule:' || reg.schedule_key, array[v_c], 'TEST-AUTH', null,
         jsonb_build_object('evidence_id', ev.id, 'sha256', ev.content_hash), 'rolled-back test scope');
  if not (select authorised_scope_required from pipeline.fee_schedule_registrations where schedule_key = reg.schedule_key) then raise exception 'not bound'; end if;
  if security.authorised_key_scope_check_v1(prov, 'fees', 'fee_schedule:' || reg.schedule_key, ev.id, ev.content_hash)->>'problem' is not null then raise exception 'scope check: %', r; end if;
  if security.authorised_key_scope_check_v1(prov, 'fees', 'fee_schedule:' || reg.schedule_key, gen_random_uuid(), ev.content_hash)->>'problem' <> 'AUTHORISED_SCOPE_SOURCE_CHANGED' then raise exception 'source change'; end if;
  -- retiring the scope leaves the registration restricted: the commit refuses (never unrestricted)
  perform security.authorised_key_scope_set_v1(prov, 'fees', 'fee_schedule:' || reg.schedule_key, null, 'TEST-AUTH', null, null, 'rolled-back test retire');
  if not (select authorised_scope_required from pipeline.fee_schedule_registrations where schedule_key = reg.schedule_key) then raise exception 'unbound by retire'; end if;
  if security.fee_schedule_scope_status_v1(reg.schedule_key)->>'problem' <> 'AUTHORISED_SCOPE_MISSING' then raise exception 'status after retire'; end if;
  ok := ok + 1;

  -- the commit and the dispatch carry the check
  if position('authorised_key_scope_check_v1' in pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure)) = 0
     or position('authorised_key_scope_check_v1' in pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure)) = 0 then raise exception 'checks not installed'; end if;
  ok := ok + 1;
  raise exception 'CF-DBTEST-PASSED s2024 % groups', ok;
end $t$;
