-- A deliberately held sandbox checks the production stage without impersonating an approver, scheduling a reader or switching the intended build.
do $cases$
declare s record; t uuid; job uuid; prior jsonb; answer jsonb; actor_ok boolean:=false;
begin
  prior:=security.reader_build_intended_v1();
  select m.*,v.mapping into strict s from pipeline.mapping_module_state m join pipeline.uni_adapter_mapping_versions v
    on (v.provider_id,v.version)=(m.provider_id,m.active_version) where m.active_version is not null order by m.provider_id,m.module limit 1;
  begin
    perform public.svc_reader_build_trial_v1('0123456789ab','Refuse an unsigned nomination');
  exception when insufficient_privilege then actor_ok:=true; end;
  if not actor_ok then raise exception 'Unsigned nomination accepted'; end if;
  insert into pipeline.reader_build_trials(candidate,prior_build,year,reason,requested_by) values('0123456789ab',prior->>'build',2027,'Rolled back evidence case','test fixture') returning id into t;
  insert into pipeline.university_runs(provider_id,trigger,reason,template_key,template_version,scope_kind,scope_id,sandbox,build,stage_seq,next_at)
    values(s.provider_id,'on_demand','Rolled back D60 fixture','reader.build',1,'source',t,true,'0123456789ab',1,now()) returning id into job;
  update pipeline.reader_build_trials set run_id=job where id=t;
  insert into pipeline.reader_build_trial_modules(trial_id,provider_id,module,version,mapping_sha256,baseline_year,baseline)
    values(t,s.provider_id,s.module,s.active_version,encode(sha256(convert_to(s.mapping::text,'UTF8')),'hex'),2027,'{"ids":[],"rows":0,"missing":1}');
  answer:=security.reader_requalify_stage_v1(job,'requalify','{}');
  if answer->>'status' is distinct from 'held' or (select state from pipeline.reader_build_trials where id=t) is distinct from 'held'
    or security.reader_build_intended_v1() is distinct from prior then raise exception 'Failed candidate moved intended build: %',answer; end if;
  if not exists(select from pipeline.mapping_module_state m where (m.provider_id,m.module,m.active_version)=(s.provider_id,s.module,s.active_version)) then raise exception 'Prior activation was lost'; end if;
end $cases$;

-- A green result on an incomplete roster must never switch the build.
do $roster$
declare s record; t uuid; job uuid; prior jsonb; answer jsonb;
begin
  prior:=security.reader_build_intended_v1();
  select m.*,v.mapping into strict s from pipeline.mapping_module_state m join pipeline.uni_adapter_mapping_versions v
    on (v.provider_id,v.version)=(m.provider_id,m.active_version) where m.active_version is not null order by m.provider_id,m.module limit 1;
  insert into pipeline.reader_build_trials(candidate,prior_build,year,reason,requested_by) values('0123456789ab',prior->>'build',2027,'Rolled back roster case','test fixture') returning id into t;
  insert into pipeline.university_runs(provider_id,trigger,reason,template_key,template_version,scope_kind,scope_id,sandbox,build,stage_seq,next_at)
    values(s.provider_id,'on_demand','Rolled back D60 roster','reader.build',1,'source',t,true,'0123456789ab',1,now()) returning id into job;
  update pipeline.reader_build_trials set run_id=job where id=t;
  insert into pipeline.reader_build_trial_modules(trial_id,provider_id,module,version,mapping_sha256,baseline_year,baseline,result)
    values(t,s.provider_id,s.module,s.active_version,encode(sha256(convert_to(s.mapping::text,'UTF8')),'hex'),2027,
      security.reader_build_baseline_v1(s.provider_id,s.module,2027),'{"passed":true,"agreement":1,"coverage":1}');
  answer:=security.reader_requalify_stage_v1(job,'requalify','{}');
  if answer->>'status' is distinct from 'held' or answer->'detail' is distinct from '["Roster, evidence, thresholds or intended build changed"]'::jsonb
    or security.reader_build_intended_v1() is distinct from prior then raise exception 'Stale roster switch: %',answer; end if;
end $roster$;

-- English trials include current admitted receipts even before a service requests its first comparison.
do $english_baseline$
declare provider uuid; n int; baseline jsonb;
begin
  select b.provider_id,count(*) into strict provider,n from pipeline.english_comparison_baselines b group by b.provider_id order by count(*) desc limit 1;
  baseline:=security.reader_build_baseline_v1(provider,'english',2027);
  if (baseline->>'rows')::int is distinct from n or n=0 or baseline->>'sha256' !~ '^[0-9a-f]{64}$' then
    raise exception 'D60 English denominator differs from the admitted cohort'; end if;
end $english_baseline$;
